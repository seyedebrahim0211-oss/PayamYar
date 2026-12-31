import 'dart:io';
import 'package:flutter/services.dart';
import 'message_logic.dart';

class SmsPermissionState {
  final bool isDefault;
  final bool canRead;
  final bool canSend;
  final bool contacts;
  final bool phone;
  const SmsPermissionState({required this.canRead, required this.canSend, this.isDefault = false, this.phone = true, this.contacts = false});
  static SmsPermissionState fromMap(Map<String, bool> raw) => SmsPermissionState(
    canRead: raw['read'] ?? false, canSend: raw['send'] ?? false,
    phone: raw['phone'] ?? raw['send'] ?? false, isDefault: raw['default'] ?? false, contacts: raw['contacts'] ?? false);
}

/// Android "special access" switches that keep background SMS delivery and timing reliable.
class SpecialAccess {
  final bool battery;
  final bool exactAlarm;
  final bool notifications;
  const SpecialAccess({this.battery = true, this.exactAlarm = true, this.notifications = true});
  bool get complete => battery && exactAlarm && notifications;
}

class SmsBridge {
  static const MethodChannel _channel = MethodChannel('ir.honarmardomi.payamyar/sms');
  static bool get supported => Platform.isAndroid;

  static Future<void> copyOtp(String code) async {
    if (supported) {
      await _channel.invokeMethod<void>('copyOtp', {'code': code});
    } else {
      await Clipboard.setData(ClipboardData(text: code));
    }
  }

  static Future<bool> available() async {
    if (!supported) return false;
    return await _channel.invokeMethod<bool>('isAvailable') ?? false;
  }

  static Future<SmsPermissionState> status() async {
    if (!supported) return const SmsPermissionState(canRead: false, canSend: false);
    final raw = await _channel.invokeMapMethod<String, bool>('permissionStatus') ?? {};
    return SmsPermissionState.fromMap(raw);
  }

  /// Shows the Android permission dialog and completes with the state after the user answers.
  static Future<SmsPermissionState> request({bool optional = false, bool contacts = false}) async {
    if (!supported) return const SmsPermissionState(canRead: false, canSend: false);
    final raw = await _channel.invokeMapMethod<String, bool>('requestPermissions', {'optional': optional, 'contacts': contacts}) ?? {};
    return SmsPermissionState.fromMap(raw);
  }

  /// Decodes one page sent by the native side as typed columns.
  static List<MessageRecord> fromColumns(Object? raw) {
    if (raw is! Map) return const [];
    final lists = <String, List>{};
    for (final key in ['ids', 'dates', 'types', 'reads', 'status', 'senders', 'bodies']) {
      final value = raw[key];
      if (value is! List) return const [];
      lists[key] = value;
    }
    final count = (raw['n'] as num?)?.toInt() ?? 0;
    // Native IPC payloads are untrusted: never allocate from a claimed count
    // unless all column lengths agree and the page has a reasonable bound.
    if (count < 0 || count > 5000 ||
        lists.values.any((values) => values.length < count)) { return const []; }
    final slots = raw['slots'];
    final out = <MessageRecord>[];
    for (var i = 0; i < count; i++) {
      final id = lists['ids']![i];
      final date = lists['dates']![i];
      final type = lists['types']![i];
      final read = lists['reads']![i];
      final status = lists['status']![i];
      if (id is! num || date is! num || type is! num ||
          read is! num || status is! num) { continue; }
      try {
        out.add(MessageRecord(
          id: id.toInt(),
          simSlot: slots is List && i < slots.length && slots[i] is int ? slots[i] as int : 0,
          sender: lists['senders']![i]?.toString() ?? '',
          body: lists['bodies']![i]?.toString() ?? '',
          date: DateTime.fromMillisecondsSinceEpoch(date.toInt()),
          outgoing: type.toInt() != 1,
          read: read != 0,
          type: type.toInt(),
          delivery: status.toInt(),
        ));
      } catch (_) {
        // Skip only this malformed record, not the entire inbox.
      }
    }
    return out;
  }

  /// Newest [limit] messages (quick refresh after a change).
  static Future<List<MessageRecord>> read({int limit = 300}) async {
    if (!supported) return [];
    return fromColumns(await _channel.invokeMethod<Object?>('readMessages', {'limit': limit}));
  }

  /// Starts one native pass over the whole inbox. Pages arrive as 'messagesPage' events
  /// (see [listen]) tagged with [generation]; completes with the total count.
  static Future<int> loadAll(int generation) async =>
    await _channel.invokeMethod<int>('loadAllMessages', {'generation': generation}) ?? 0;

  /// Invisible direction marks and joiners that phone books and web pages put around
  /// numbers; they made a correct-looking number "invalid".
  static final _invisible = RegExp(r'[\u200B-\u200F\u202A-\u202E\u2060-\u2069\uFEFF]');

  static String normalizeNumber(String value) {
    const persian = '۰۱۲۳۴۵۶۷۸۹';
    const arabic = '٠١٢٣٤٥٦٧٨٩';
    return value.replaceAll(_invisible, '').split('').map((c) {
      final p = persian.indexOf(c);
      if (p >= 0) return p.toString();
      final a = arabic.indexOf(c);
      return a >= 0 ? a.toString() : c;
    }).join();
  }

  static Future<Map<String, String>> sendStates(List<String> ids) async =>
    await _channel.invokeMapMethod<String, String>('sendStates', {'ids': ids}) ?? {};

  static void listen(Future<void> Function(String method, Object? arguments) callback) {
    _channel.setMethodCallHandler((call) => callback(call.method, call.arguments));
  }
  static void stopListening() => _channel.setMethodCallHandler(null);

  /// Public SHA-256 of the installed app's signing certificate; not a user/device ID.
  static Future<String> signingFingerprint() async {
    if (!supported) return '';
    return await _channel.invokeMethod<String>('signingFingerprint') ?? '';
  }

  /// Whether Android granted PayamYar permission to open the system package installer.
  static Future<bool> canInstallUpdate() async {
    if (!supported) return false;
    return await _channel.invokeMethod<bool>('canInstallUpdate') ?? false;
  }

  /// Downloads the release from honarmardomi.ir and opens Android's installer.
  /// Returns 'installing' or 'needs_permission' (the "install unknown apps" screen was opened).
  static Future<String> installUpdate(String url, {String sha256 = '', int size = 0}) async =>
    await _channel.invokeMethod<String>('installUpdate',
      {'url': url, 'sha256': sha256, 'size': size}) ?? 'installing';
  /// Phone-book entries for the in-app multi-select UI. Permission is requested by the caller.
  static Future<List<Map<String, String>>> listContacts() async {
    if (!supported) return [];
    final raw = await _channel.invokeListMethod<dynamic>('listContacts') ?? [];
    return raw.map((entry) {
      final map = Map<dynamic, dynamic>.from(entry as Map);
      return <String, String>{
        'name': map['name']?.toString() ?? '',
        'number': map['number']?.toString() ?? '',
        if (map['starred'] == '1') 'starred': '1',
      };
    }).toList(growable: false);
  }

  static Future<Uint8List?> contactPhoto(String address) async {
    if (!supported || address.trim().isEmpty) return null;
    try {
      return await _channel.invokeMethod<Uint8List>('contactPhoto', {'address': normalizeNumber(address)});
    } catch (_) { return null; }
  }
  static Future<String?> pickContact() => _channel.invokeMethod<String>('pickContact');
  /// Opens Android's "default SMS app" dialog; true when PayamYar was chosen.
  static Future<bool> requestDefault() async => await _channel.invokeMethod<bool>('requestDefault') ?? false;
  static Future<bool> openDefaultSmsSettings() async =>
      await _channel.invokeMethod<bool>('openDefaultSmsSettings') ?? false;
  static Future<void> openAppSettings() => _channel.invokeMethod<bool>('openAppSettings');
  static Future<void> calendarDraft(String title, DateTime? start) =>
      _channel.invokeMethod<void>('calendarDraft', {'title': title, 'start': start?.millisecondsSinceEpoch});

  static Future<void> muteConversation(String address, int hours) =>
      _channel.invokeMethod<bool>('muteConversation', {'address': address, 'hours': hours});

  static Future<void> manageBlocked() => _channel.invokeMethod<bool>('manageBlocked');
  static Future<void> block(String address) => _channel.invokeMethod<bool>('blockNumber', {'address': address});

  static Future<SpecialAccess> specialAccess() async {
    if (!supported) return const SpecialAccess();
    final raw = await _channel.invokeMapMethod<String, bool>('specialAccess') ?? {};
    return SpecialAccess(battery: raw['battery'] ?? true, exactAlarm: raw['exactAlarm'] ?? true,
      notifications: raw['notifications'] ?? true);
  }
  static Future<void> requestBatteryExemption() => _channel.invokeMethod<bool>('requestBatteryExemption');
  static Future<void> requestExactAlarm() => _channel.invokeMethod<bool>('requestExactAlarm');
  static Future<void> openNotificationSettings() => _channel.invokeMethod<bool>('openNotificationSettings');
  static Future<void> openNotificationChannel(String channel) async {
    if (supported) await _channel.invokeMethod<bool>('openNotificationChannel', {'channel': channel});
  }
  static Future<void> clearNotifications(String address) async {
    if (supported) await _channel.invokeMethod<void>('clearNotifications', {'address': address});
  }

  static Future<Map<String, String>> contactNames(List<String> addresses, {bool force = false}) async {
    if (!supported || addresses.isEmpty) return {};
    final raw = await _channel.invokeMapMethod<String, String>('contactNames', {'addresses': addresses, 'force': force});
    return raw ?? {};
  }
  static Future<List<Map<dynamic, dynamic>>> subscriptions() async =>
    (await _channel.invokeListMethod<dynamic>('subscriptions') ?? []).map((e) => Map<dynamic, dynamic>.from(e as Map)).toList();
  static Future<Map<String, dynamic>?> composeIntent() => _channel.invokeMapMethod<String, dynamic>('takeComposeIntent');
  static Future<int> resolveSendSim(int sim) async =>
    (await _channel.invokeMethod<int>('resolveSendSim', {'sim': sim}))!;

  static Future<bool> revise(String id,String body,DateTime? at,int sim)async=>
      await _channel.invokeMethod<bool>('reviseSms',{'id':id,'body':body,'due':at?.millisecondsSinceEpoch??0,'sim':sim})==true;

  static Future<String> queue(String to, String body, int sim, {bool scheduled=false, Duration delay = const Duration(seconds: 5), bool group = false, DateTime? groupTime}) async =>
    await _channel.invokeMethod<String>('queueSms', {
      'to': normalizeNumber(to), 'body': body, 'scheduled':scheduled,'group': group, 'groupTime': groupTime?.millisecondsSinceEpoch, 'subscriptionId': sim, 'delayMs': delay.inMilliseconds,
    }) ?? '';
  /// No attempt is considered successful until Android reports radio acceptance.
  static Future<Map<String, dynamic>> bulkState() async {
    if (!supported) return {'paused': false, 'queued': 0, 'waiting': false};
    return await _channel.invokeMapMethod<String, dynamic>('bulkSmsState') ?? {};
  }
  /// One id per recipient, in the same order; an empty id means the number was refused.
  static Future<List<String>> queueBatch(List<String> to, String body, int sim,
      {Duration delay = const Duration(seconds: 5), DateTime? groupTime}) async =>
    await _channel.invokeListMethod<String>('queueSmsBatch', {
      'to': to.map(normalizeNumber).toList(), 'body': body, 'subscriptionId': sim,
      'delayMs': delay.inMilliseconds, 'groupTime': groupTime?.millisecondsSinceEpoch,
    }) ?? const [];
  static Future<bool> pauseBulk() async =>
    supported && (await _channel.invokeMethod<bool>('pauseBulkSms') ?? false);
  /// Cancels recipients that were never attempted (all, or only [ids]); returns the cancelled ids.
  /// With [scheduled], every broadcast planned for later instead of the one being sent now.
  static Future<Set<String>> cancelBulk({List<String>? ids, bool scheduled = false}) async {
    if (!supported) return const {};
    final gone = (await _channel.invokeListMethod<String>('cancelBulkSms',
      {'ids': ids, 'scheduled': scheduled}) ?? const []).toSet();
    if (gone.isNotEmpty) onBulkCancelled?.call(gone);
    return gone;
  }
  /// Lets the store forget cancelled recipients, wherever the cancel button was.
  static void Function(Set<String> ids)? onBulkCancelled;

  /// Applies changed quiet hours to a queue that is already waiting.
  static Future<void> recheckBulk() async {
    if (supported) await _channel.invokeMethod<bool>('recheckBulkSms');
  }

  /// Why recent sends failed, by SMS id.
  static Future<Map<int, String>> failureReasons() async {
    if (!supported) return const {};
    final raw = await _channel.invokeMapMethod<String, String>('failureReasons') ?? const {};
    return {for (final e in raw.entries) if (int.tryParse(e.key) != null) int.parse(e.key): e.value};
  }

  /// Maker, model and Android version for the user's own error report.
  static Future<Map<String, dynamic>> deviceInfo() async =>
    supported ? await _channel.invokeMapMethod<String, dynamic>('deviceInfo') ?? {} : {};

  /// Opens the maker's own background settings: 'maker', 'app' (Android's app page) or ''.
  static Future<String> openBackgroundSettings() async =>
    supported ? await _channel.invokeMethod<String>('openBackgroundSettings') ?? '' : '';
  static Future<bool> resumeBulk() async =>
    supported && (await _channel.invokeMethod<bool>('resumeBulkSms') ?? false);

  /// Native queue survives the conversation screen and can be restored after restart.
  static Future<List<Map<dynamic, dynamic>>> pending() async {
    if (!supported) return [];
    final raw = await _channel.invokeListMethod<dynamic>('pendingSms') ?? [];
    return raw.map((item) => Map<dynamic, dynamic>.from(item as Map)).toList();
  }
  static Future<bool> cancel(String id) async =>
    await _channel.invokeMethod<bool>('cancelSms', {'requestId': id}) ?? false;
  static Future<bool> readBanner(String address, DateTime time) async =>
      await _channel.invokeMethod<bool>('readBanner', {
        'address': address, 'through': time.millisecondsSinceEpoch,
      }) ?? false;

  static Future<void> markRead(List<int> ids) async {
    for (var start = 0; start < ids.length; start += 500) {
      await _channel.invokeMethod<void>('markRead', {'ids': ids.sublist(start, (start + 500).clamp(0, ids.length))});
    }
  }
  static Future<void> delete(List<int> ids) async {
    for (var start = 0; start < ids.length; start += 500) {
      await _channel.invokeMethod<void>('deleteMessages', {'ids': ids.sublist(start, (start + 500).clamp(0, ids.length))});
    }
  }

  /// Opens Android's share sheet (Telegram, Eitaa, email…) with plain text.
  static Future<bool> shareText(String text, {String subject = '', String title = 'ارسال با'}) async {
    if (!supported) return false;
    return await _channel.invokeMethod<bool>('shareText', {'text': text, 'subject': subject, 'title': title}) ?? false;
  }

  /// Plays the short sent chime so the user can hear it in settings.
  static Future<void> previewSentSound() async {
    if (supported) await _channel.invokeMethod<void>('previewSentSound');
  }

  /// Posts a sample Android notification with the chosen look and quick replies.
  static Future<Map<String, dynamic>> floatingStatus() async {
    if (!supported) return {'permission': false, 'enabled': false, 'running': false};
    return await _channel.invokeMapMethod<String, dynamic>('floatingStatus') ?? {};
  }
  static Future<bool> requestFloatingPermission() async => supported &&
      (await _channel.invokeMethod<bool>('floatingPermission') ?? false);
  static Future<bool> enableFloating(bool enabled) async => supported &&
      (await _channel.invokeMethod<bool>('floatingEnable', {'enabled': enabled}) ?? false);
  static Future<void> configureFloating({
    int? bubbleSize,
    int? textSize,
    int? bubbleSeconds,
    double? bubbleOpacity,
    int? bubbleStyle,
    int? bubbleShape,
    int? bubbleColor,
  }) async {
    if (supported) {
      await _channel.invokeMethod<void>('floatingConfigure', {
        'bubbleSize': bubbleSize,
        'textSize': textSize,
        'bubbleSeconds': bubbleSeconds,
        'bubbleOpacity': bubbleOpacity,
        'bubbleStyle': bubbleStyle,
        'bubbleShape': bubbleShape,
        'bubbleColor': bubbleColor,
      });
    }
  }

  static Future<bool> previewNotification({String? source}) async {
    if (!supported) return false;
    return await _channel.invokeMethod<bool>('previewNotification', {'source': source}) ?? false;
  }

  /// Re-arms the native birthday alarm after the list changed (see Birthdays.kt).
  static Future<void> birthdaysChanged() async {
    if (supported) await _channel.invokeMethod<void>('birthdaysChanged');
  }

  /// Shows due bill reminders and arms the next one (see Bills.kt).
  static Future<void> billsChanged() async {
    if (supported) await _channel.invokeMethod<void>('billsChanged');
  }

  /// Sends one birthday greeting immediately; false when it could not be sent.
  static Future<bool> birthdaySendNow(String id) async {
    if (!supported) return false;
    return await _channel.invokeMethod<bool>('birthdaySendNow', {'id': id}) ?? false;
  }

  /// Android's per-app bubble setting (Android 10+).
  static Future<void> openBubbleSettings() async {
    if (supported) await _channel.invokeMethod<bool>('openBubbleSettings');
  }
}
