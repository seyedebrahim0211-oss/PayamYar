import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'conversation_logic.dart';
import 'security/vault.dart';

/// A local broadcast list, NOT a real shared MMS/RCS conversation.
class SmsGroup {
  final String id;
  final String name;
  final List<String> recipients;
  final DateTime createdAt;
  const SmsGroup(this.id, this.name, this.recipients, this.createdAt);
  factory SmsGroup.fromJson(Map<String, dynamic> data) => SmsGroup(
    data['id'] as String,
    data['name'] as String,
    (data['recipients'] as List).whereType<String>().toList(growable: false),
    DateTime.fromMillisecondsSinceEpoch(data['createdAt'] as int),
  );
  Map<String, dynamic> toJson() => {
    'id': id, 'name': name, 'recipients': recipients,
    'createdAt': createdAt.millisecondsSinceEpoch,
  };
}

/// One locally logged SMS broadcast: no SMS text is stored in preferences.
/// The body is encrypted separately in Android Keystore-backed Vault.
class SmsGroupBatch {
  final String id;
  final String groupId;
  final Map<String, int> acceptedAt;
  final DateTime createdAt;
  final bool exactTime;
  const SmsGroupBatch(this.id, this.groupId, this.acceptedAt, this.createdAt, {this.exactTime = false});

  factory SmsGroupBatch.fromJson(Map<String, dynamic> json) => SmsGroupBatch(
    json['id'] as String,
    json['groupId'] as String,
    (json['acceptedAt'] as Map).map((k, v) =>
      MapEntry(k.toString(), (v as num).toInt())),
    DateTime.fromMillisecondsSinceEpoch((json['createdAt'] as num).toInt()), exactTime: json['exactTime'] == true,
  );

  Map<String, Object> toJson() => {
    'id': id,
    'groupId': groupId, 'exactTime': exactTime,
    'acceptedAt': acceptedAt,
    'createdAt': createdAt.millisecondsSinceEpoch,
  };

  String get vaultKey => 'groupmsg_$id';
}

class SmsGroupStore extends ChangeNotifier {
  static const storageKey = 'payamyar_sms_groups_v1';
  static const batchKey = 'payamyar_group_batch_v1';
  static const maxMembers = 500;
  /// Group id of a broadcast to hand-picked numbers that were not saved as a group.
  static const adhocId = 'adhoc';
  final List<SmsGroup> _groups = [];
  final List<SmsGroupBatch> _batches = [];
  List<SmsGroupBatch> batchesFor(String groupId) => List.unmodifiable(
    _batches.where((batch) => batch.groupId == groupId));
  List<SmsGroupBatch> get batches => List.unmodifiable(_batches);
  List<SmsGroup> get groups => List.unmodifiable(_groups);
  static String normalize(String address) => ConversationLogic.normalize(address);
  static List<String> uniqueRecipients(Iterable<String> values) =>
      values.map(normalize).where((v) => RegExp(r'^0\d{10}$|^\+?\d{7,15}$').hasMatch(v)).toSet().toList();

  Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    _groups.clear();
    for (final row in p.getStringList(storageKey) ?? const <String>[]) {
      try {
        final parsed = SmsGroup.fromJson(jsonDecode(row) as Map<String, dynamic>);
        if (parsed.name.trim().isNotEmpty && parsed.recipients.isNotEmpty &&
            parsed.recipients.length <= maxMembers) {
          _groups.add(parsed);
        }
      } catch (_) { /* Skip malformed local groups without affecting SMS. */ }
    }
    _batches.clear();
    for (final encoded in p.getStringList(batchKey) ?? const <String>[]) {
      try {
        final batch = SmsGroupBatch.fromJson(jsonDecode(encoded) as Map<String, dynamic>);
        if (batch.acceptedAt.isNotEmpty) _batches.add(batch);
      } catch (_) { /* Skip malformed metadata; original phone SMS is untouched. */ }
    }
    notifyListeners();
  }

  /// Record only numbers accepted into Android's queue, not all selected recipients.
  /// Message body is encrypted and never written to SharedPreferences or group JSON.
  /// Returns the id of the logged batch, or null when there was nothing to log.
  Future<String?> recordBatch(String groupId, String body, Map<String, DateTime> accepted, {bool exactTime = false}) async {
    if (accepted.isEmpty || body.trim().isEmpty) return null;
    final id = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
    final batch = SmsGroupBatch(id, groupId, {
      for (final entry in accepted.entries)
        normalize(entry.key): entry.value.millisecondsSinceEpoch,
    }, DateTime.now(), exactTime: exactTime);
    await Vault.put(batch.vaultKey, body); // Throws if secure storage is unavailable.
    _batches.insert(0, batch);
    final old = _batches.length > 80 ? _batches.sublist(80) : <SmsGroupBatch>[];
    if (old.isNotEmpty) _batches.removeRange(80, _batches.length);
    final p = await SharedPreferences.getInstance();
    await p.setStringList(batchKey, _batches.map((e) => jsonEncode(e.toJson())).toList());
    for (final expired in old) { await Vault.remove(expired.vaultKey); }
    notifyListeners();
    return id;
  }

  Future<void> removeRecipientFromBatch(String id, String recipient) =>
      removeRecipientsFromBatch(id, [recipient]);

  Future<void> removeRecipientsFromBatch(String id, Iterable<String> recipients) async {
    final index = _batches.indexWhere((batch) => batch.id == id);
    if (index < 0) return;
    final batch = _batches[index];
    final gone = recipients.map(normalize).toSet();
    final remaining = Map.of(batch.acceptedAt)..removeWhere((number, _) => gone.contains(number));
    if (remaining.isEmpty) {
      _batches.removeAt(index);
    } else {
      _batches[index] = SmsGroupBatch(id, batch.groupId, remaining, batch.createdAt, exactTime: batch.exactTime);
    }
    final p = await SharedPreferences.getInstance();
    await p.setStringList(batchKey, _batches.map((e) => jsonEncode(e.toJson())).toList());
    if (remaining.isEmpty) await Vault.remove(batch.vaultKey);
    notifyListeners();
  }

  /// Forgets recipients of planned broadcasts that were cancelled before their time.
  Future<void> dropCancelled(Map<String, DateTime> planned) async {
    final due = {for (final e in planned.entries) normalize(e.key): e.value.millisecondsSinceEpoch};
    for (final batch in _batches.toList()) {
      final gone = [for (final e in batch.acceptedAt.entries)
        if (due[e.key] case final int at) if ((e.value - at).abs() <= 5000) e.key];
      if (gone.isNotEmpty) await removeRecipientsFromBatch(batch.id, gone);
    }
  }

  Future<String?> batchBody(SmsGroupBatch batch) => Vault.get(batch.vaultKey);

  /// Match only an explicitly recorded group broadcast, never infer a group
  /// from a contact who happens to be a member of several groups.
  Future<SmsGroupBatch?> matchingFailedBatch({
    required String recipient,
    required String body,
    required DateTime messageDate,
  }) async {
    final phone = normalize(recipient);
    final candidates = _batches.where((batch) {
      final at = batch.acceptedAt[phone];
      return at != null &&
          (messageDate.millisecondsSinceEpoch - at).abs() <
              const Duration(minutes: 11).inMilliseconds;
    }).toList()
      ..sort((a, b) {
        final da = (messageDate.millisecondsSinceEpoch - a.acceptedAt[phone]!).abs();
        final db = (messageDate.millisecondsSinceEpoch - b.acceptedAt[phone]!).abs();
        return da.compareTo(db);
      });
    for (final batch in candidates) {
      try {
        final text = await batchBody(batch);
        if (text?.trim() == body.trim()) return batch;
      } catch (_) {
        // History is still usable even if one encrypted batch is unreadable.
      }
    }
    return null;
  }

  /// Keep retries from the global failed inbox attached to their true group.
  Future<void> recordRetryForFailed({
    required String recipient,
    required String originalBody,
    required DateTime originalDate,
    required String newBody,
    required DateTime queuedAt,
  }) async {
    final original = await matchingFailedBatch(
      recipient: recipient, body: originalBody, messageDate: originalDate);
    if (original == null) return;
    await recordBatch(original.groupId, newBody, {recipient: queuedAt}, exactTime: true);
  }

  /// Logs a bulk retry as ONE batch per group. A batch per recipient pushed the real history
  /// out, because only the newest 80 batches are kept.
  Future<void> recordRetries({
    required String body,
    required Map<String, DateTime> originals,
    required DateTime queuedAt,
  }) async {
    final byGroup = <String, Map<String, DateTime>>{};
    final texts = <String, String?>{};
    for (final entry in originals.entries) {
      final phone = normalize(entry.key);
      SmsGroupBatch? best;
      var bestGap = const Duration(minutes: 11).inMilliseconds;
      for (final batch in _batches.toList()) { // A copy: the list may change while waiting.
        final at = batch.acceptedAt[phone];
        if (at == null) continue;
        final gap = (entry.value.millisecondsSinceEpoch - at).abs();
        if (gap >= bestGap) continue;
        if (!texts.containsKey(batch.id)) {
          try { texts[batch.id] = await batchBody(batch); } catch (_) { texts[batch.id] = null; }
        }
        if (texts[batch.id]?.trim() != body.trim()) continue;
        best = batch;
        bestGap = gap;
      }
      if (best != null) (byGroup[best.groupId] ??= {})[entry.key] = queuedAt;
    }
    for (final entry in byGroup.entries) {
      await recordBatch(entry.key, body, entry.value, exactTime: true);
    }
  }

  /// After deleting the real failed provider row, remove its group-history
  /// membership; do not remove any unrelated personal or sent SMS.
  Future<void> removeFailedFromHistory({
    required String recipient,
    required String body,
    required DateTime messageDate,
  }) async {
    final matched = await matchingFailedBatch(
      recipient: recipient, body: body, messageDate: messageDate);
    if (matched == null) return;
    await removeRecipientFromBatch(matched.id, recipient);
  }


  Future<SmsGroup> save(String name, Iterable<String> numbers, {String? id}) async {
    final title = name.trim();
    final members = uniqueRecipients(numbers);
    if (title.isEmpty || title.length > 60) {
      throw ArgumentError('نام گروه باید بین ۱ تا ۶۰ حرف باشد.');
    }
    if (members.length < 2 || members.length > maxMembers) {
      throw ArgumentError('هر گروه باید بین ۲ تا ۵۰۰ شماره معتبر داشته باشد.');
    }
    final existing = id == null ? -1 : _groups.indexWhere((g) => g.id == id);
    final previous = existing >= 0 ? _groups[existing] : null;
    final item = SmsGroup(previous?.id ?? DateTime.now().microsecondsSinceEpoch.toString(),
        title, members, previous?.createdAt ?? DateTime.now());
    if (existing >= 0) {
      _groups[existing] = item;
    } else {
      _groups.insert(0, item);
    }
    await _persist();
    notifyListeners();
    return item;
  }

  Future<void> remove(String id) async {
    _groups.removeWhere((g) => g.id == id);
    final deleted = _batches.where((batch) => batch.groupId == id).toList();
    _batches.removeWhere((batch) => batch.groupId == id);
    await _persist();
    final p = await SharedPreferences.getInstance();
    await p.setStringList(batchKey, _batches.map((e) => jsonEncode(e.toJson())).toList());
    for (final batch in deleted) { await Vault.remove(batch.vaultKey); }
    notifyListeners();
  }
  Future<void> _persist() async {
    final p = await SharedPreferences.getInstance();
    await p.setStringList(storageKey, _groups.map((g) => jsonEncode(g.toJson())).toList());
  }
}
