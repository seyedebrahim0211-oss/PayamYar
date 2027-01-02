import 'dart:async';
import 'chat_personalization.dart';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'app_channel.dart';
import 'city_report.dart';
import 'conversation_logic.dart';
import 'conversation_folders.dart';
import 'finance_alerts.dart';
import 'finance_logic.dart';
import 'group_sim_choice.dart';
import 'message_logic.dart';
import 'notify_banner.dart';
import 'report_logic.dart';
import 'sms_bridge.dart';
import 'sms_groups.dart';
import 'update_service.dart';
import 'app_settings.dart';

class PendingSend {
  bool waitForReceipt(String? state, DateTime now) {
    if (state == 'queued') return true;
    final age = now.difference(deadline);
    if (state == null || state == 'unknown' || state == 'pending') {
      return age < const Duration(minutes: 2);
    }
    // A vendor can send a zero result before a definitive receipt arrives.
    return state == 'send_unconfirmed' && !bulk && age < const Duration(seconds: 15);
  }

  final String id;
  final String to;
  final String body;
  final DateTime deadline;
  final bool scheduled;
  /// Length of the undo window, used to draw the countdown ring.
  final Duration window;
  /// Part of a broadcast: progress is shown once for the whole queue, not per recipient.
  final bool bulk;
  PendingSend(this.id, this.to, this.body, this.deadline,
      {this.scheduled = false, this.bulk = false, this.window = const Duration(seconds: 5)});
}

/// Per-conversation values computed once while messages are grouped, so list rows are cheap to draw.
class ConvInfo {
  int unread = 0;
  final MessageCategory category;
  final bool suspicious;
  ConvInfo(this.category, this.suspicious);
}

/// Reports computed in a background isolate for one [AppStore.revision].
class ReportData {
  final int revision;
  final ReportResult data;
  final List<Conversation> top;
  const ReportData(this.revision, this.data, this.top);
  int get deposits => data.deposits;
  int get withdrawals => data.withdrawals;
  List<FinanceEntry> get recent => data.recent;
  List<AccountBalance> get balances => data.balances;
  Map<MessageCategory, int> get counts => data.counts;
}

/// Single source of truth for messages, permissions and local preferences.
class AppStore extends ChangeNotifier {
  AppStore({this.android = false});

  /// True on a real Android phone; elsewhere (tests, Windows) the app shows sample messages.
  final bool android;

  /// User preferences (send delay, signature). Set by the app shell.
  AppSettings? settings;

  bool initialized = false;
  bool onboarded = false;
  bool available = false;
  SmsPermissionState permissions = const SmsPermissionState(canRead: false, canSend: false);
  SpecialAccess access = const SpecialAccess();
  bool loading = false;
  bool loadingAll = false;
  int loadedCount = 0;
  String? error;

  /// Newest first.
  List<MessageRecord> messages = [];
  List<Conversation> conversations = [];
  final Map<String, List<MessageRecord>> _groups = {};
  final Map<String, ConvInfo> _info = {};
  final Map<String, String> _keyCache = {};
  /// Bumped whenever messages change; lets screens cache derived data.
  int revision = 0;
  int directoryRevision = 0;
  /// Kept in sync while pages ingest, avoiding a full SMS scan on every UI rebuild.
  int failedMessagesCount = 0;

  final Map<String, String> names = {};
  final Set<String> archived = {};
  final Set<String> pinned = {};
  final Set<int> starredIds = {};
  Future<void> toggleStar(int id) async {
    if (!starredIds.remove(id)) starredIds.add(id);
    notifyListeners();
    await _saveStars();
  }

  Future<void> _saveStars() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList('starred_sms_ids', starredIds.map((id) => id.toString()).toList());
  }
  /// Conversation key -> id of the message pinned at the top of that conversation.
  final Map<String, int> pinnedMessages = {};
  List<String> templates = [];
  List<Map<dynamic, dynamic>> sims = [];
  int selectedSim = -1;
  Future<void>? _simLookup;
  bool get findingSims => _simLookup != null;
  String? simError;
  bool _disposed = false;

  Future<void> refreshSims() => _simLookup ??= _readSims().whenComplete(() {
    _simLookup = null;
    if (!_disposed) notifyListeners();
  });

  Future<void> _readSims() async {
    try {
      final found = await SmsBridge.subscriptions();
      sims = found.where((sim) => sim['id'] is int && (sim['id'] as int) >= 0).toList();
      simError = null;
      if (sims.isNotEmpty) selectedSim = GroupSimChoice.privateSend(selectedSim, sims) ?? -1;
    } catch (_) {
      sims = [];
      simError = 'خواندن سیم‌کارت‌ها ممکن نشد. دوباره تلاش کنید.';
    }
  }

  String? get sendPermissionError {
    if (!permissions.isDefault) return 'پیام‌یار را پیام‌رسان پیش‌فرض کنید.';
    if (!permissions.phone) return 'برای شناسایی سیم‌کارت، مجوز تلفن را در تنظیمات برنامه فعال کنید.';
    if (!permissions.canSend) return 'مجوز ارسال پیامک را در تنظیمات برنامه فعال کنید.';
    return null;
  }
  final List<PendingSend> pendingSends = [];
  final SmsGroupStore smsGroups = SmsGroupStore();
  final ConversationFolders folders = ConversationFolders();
  ReleaseInfo? update;
  bool updateDismissed = false;
  bool updateCheckFailed = false;
  /// null when not downloading; 0..1 while the new version downloads.
  double? updateProgress;
  /// Bytes received / expected during an in-app update download.
  int updateReceived = 0;
  int updateTotal = 0;
  /// Last update failure shown on the update card with a retry button; null when none.
  String? updateError;
  bool updatePermissionPending = false;
  void Function(String message)? onNotice;
  VoidCallback? onComposeIntent;
  /// Opens a chat from the in-app glass banner; set by the home screen.
  void Function(String address)? onOpenConversation;
  Timer? _debounce;
  int _generation = 0;
  List<MessageRecord> _buffer = [];
  bool _progressive = false;
  int _reportRevision = 0;
  ReportData? _report;
  bool _reportRunning = false;
  Timer? _reportTimer;

  bool get isDefault => permissions.isDefault;
  bool get needsOnboarding => android && (!permissions.isDefault || !permissions.canRead || !onboarded);

  static List<MessageRecord> _sample() {
    final now = DateTime.now();
    return [
      MessageRecord(sender: 'هنر مردمی', body: 'به پیام‌یار خوش آمدید. پیام‌های گوشی شما اینجا نمایش داده می‌شوند.', date: now.subtract(const Duration(minutes: 5)), read: false, id: 1),
      MessageRecord(sender: 'بانک', body: 'واریز ۲۵۰,۰۰۰ تومان به حساب شما. موجودی: ۱,۲۰۰,۰۰۰ تومان', date: now.subtract(const Duration(hours: 3)), id: 2),
      MessageRecord(sender: 'سامانه', body: 'کد تأیید شما: 48213', date: now.subtract(const Duration(days: 1)), id: 3),
      MessageRecord(sender: '09121234567', body: 'سلام، فردا ساعت ۱۰ جلسه داریم.', date: now.subtract(const Duration(days: 2)), id: 4),
      MessageRecord(sender: 'فروشگاه', body: 'تخفیف ویژه امروز تا ۵۰٪', date: now.subtract(const Duration(days: 9)), id: 5),
    ];
  }

  Timer? cityTimer;
  Future<void> init() async {
    if(android){
      unawaited(CityReportService.retryQueue());
      cityTimer?.cancel();
      cityTimer=Timer.periodic(const Duration(minutes:3),(_)=>unawaited(CityReportService.retryQueue()));
    }
    unawaited(ChatPersonalizations.instance.load());
    final p = await SharedPreferences.getInstance();
    // Groups and folders appear when ready; the inbox never waits for them.
    final localLists = Future.wait([smsGroups.load(), folders.load()])
        .then((_) { if (!_disposed) notifyListeners(); }, onError: (_) {});
    onboarded = p.getBool('onboarded') ?? false;
    selectedSim = p.getInt('selected_send_sim') ?? -1;
    archived.addAll(p.getStringList('archived') ?? []);
    starredIds.addAll((p.getStringList('starred_sms_ids') ?? []).map(int.tryParse).whereType<int>());
    pinned.addAll(p.getStringList('pinned') ?? []);
    for (final row in p.getStringList('pinned_messages') ?? const <String>[]) {
      final i = row.lastIndexOf('|');
      final id = i < 0 ? null : int.tryParse(row.substring(i + 1));
      if (id != null) pinnedMessages[row.substring(0, i)] = id;
    }
    templates = p.getStringList('templates_user') ?? [];
    if (android) {
      SmsBridge.listen(_onNativeEvent);
      SmsBridge.onBulkCancelled = _forgetCancelled;
      await checkPermissions(special: false);
      if (permissions.isDefault && permissions.canRead) unawaited(loadAll());
      initialized = true;
      notifyListeners();
      unawaited(_loadSpecialAccess());
      try {
        final queued = await SmsBridge.pending();
        final known = {for (final p in pendingSends) p.id};
        for (final item in queued) {
          if (known.contains(item['id'])) continue; // Sent while this list was being read.
          final due = DateTime.fromMillisecondsSinceEpoch((item['due'] as num).toInt());
          final pending = PendingSend(item['id'] as String, item['to'] as String,
              item['body'] as String, due, scheduled: item['scheduled'] == true,
              bulk: item['bulk'] == true);
          pendingSends.add(pending);
        }
        _scheduleSendPoll();
      } catch (_) { /* A queue read failure must not block the inbox. */ }
      unawaited(checkForUpdate().then((found) async {
        if (found) await _resumeInstallAfterRestart();
      }));
    } else {
      await localLists;
      messages = _sample();
      _rebuild();
    }
    initialized = true;
    notifyListeners();
  }

  Future<void> _onNativeEvent(String event, Object? args) async {
    switch (event) {
      case 'messagesPage':
        _onPage(args);
      case 'updateProgress':
        if (args is Map) {
          final percent = (args['percent'] as num?)?.toInt() ?? -1;
          updateReceived = (args['done'] as num?)?.toInt() ?? 0;
          updateTotal = (args['total'] as num?)?.toInt() ?? 0;
          updateProgress = percent < 0 ? 0 : percent / 100;
        } else {
          updateProgress = ((args as num?)?.toDouble() ?? 0) / 100;
        }
        notifyListeners();
      case 'incomingBanner':
        final banner = IncomingBanner.fromMap(args);
        if (banner != null) currentBanner.value = banner;
        _debounce?.cancel();
        _debounce = Timer(const Duration(milliseconds: 350), refresh);
      case 'composeIntent':
        onComposeIntent?.call();
      default:
        _refreshSoon();
    }
  }

  /// Every recipient of a broadcast changes the SMS database several times. Re-reading the
  /// inbox for each change made the whole app lag, so it is refreshed at most every 3 seconds.
  void _refreshSoon() {
    // A broadcast planned for tomorrow does not slow the inbox down today.
    final soon = DateTime.now().add(const Duration(minutes: 1));
    if (pendingSends.where((p) => p.bulk && p.deadline.isBefore(soon)).length > 3) {
      if (_debounce?.isActive ?? false) return;
      _debounce = Timer(const Duration(seconds: 3), refresh);
      return;
    }
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), refresh);
  }

  // ───────────── permissions ─────────────

  Future<void> _loadSpecialAccess() async {
    try {
      access = await SmsBridge.specialAccess();
      if (!_disposed) notifyListeners();
    } catch (_) { /* Optional switches; checked again on resume. */ }
  }

  Future<void> checkPermissions({bool special = true}) async {
    if (!android) return;
    try {
      final (canSms, state) = await (SmsBridge.available(), SmsBridge.status()).wait;
      available = canSms;
      final hadContacts = permissions.contacts;
      permissions = state;
      if (permissions.phone && permissions.isDefault) unawaited(refreshSims());
      if (!permissions.contacts) {
        if (hadContacts) _contactEpoch++;
        if (names.isNotEmpty) directoryRevision++;
        names.clear();
        _lastNamesLoad = null;
      } else if (!hadContacts) {
        unawaited(_loadNames(force: true));
      }
      if (!permissions.isDefault || !permissions.canRead) {
        // Stop any in-flight SMS page aggregation after default-role revocation.
        _generation++;
        _buffer = [];
        loadingAll = false;
        messages = [];
        revision++;
    _reportRevision++;
        _report = null;
        _reset();
      }
      if (special) access = await SmsBridge.specialAccess();
    } catch (_) {
      error = 'وضعیت دسترسی‌ها خوانده نشد.';
    }
    notifyListeners();
  }

  Future<SmsPermissionState> requestPermissions({bool optional = false, bool contacts = false}) async {
    // Restricted SMS permissions are only appropriate when the app is the default handler.
    if (!permissions.isDefault) {
      await checkPermissions();
      if (!permissions.isDefault) return permissions;
    }
    await SmsBridge.request(optional: optional, contacts: contacts);
    await checkPermissions();
    if (permissions.isDefault && permissions.canRead && messages.isEmpty) unawaited(loadAll());
    notifyListeners();
    return permissions;
  }

  Future<bool> requestDefault() async {
    final ok = await SmsBridge.requestDefault();
    await checkPermissions();
    if (ok) unawaited(refresh());
    return ok;
  }

  Future<void> finishOnboarding() async {
    onboarded = true;
    final p = await SharedPreferences.getInstance();
    await p.setBool('onboarded', true);
    notifyListeners();
  }

  // ───────────── updates ─────────────

  Future<ReleaseInfo>? _checkingRelease;

  /// Reads the release info published on honarmardomi.ir; quiet unless a newer version exists.
  Future<bool> checkForUpdate({bool manual = false}) async {
    updateCheckFailed = false;
    // Bazaar/Myket editions are updated only by their store (store policy).
    if (!AppChannel.inAppUpdates) return false;
    try {
      final info = await (_checkingRelease ??= UpdateService.check());
      if (_closed) return false;
      final previousVersion = update?.version;
      if (previousVersion != info.version) updateError = null;
      update = info.available && UpdateService.trusted(info.url) ? info : null;
      if (manual || (update != null && update!.version != previousVersion)) {
        updateDismissed = false;
      }
      if (!manual && update != null && update!.version != previousVersion) {
        onNotice?.call('نسخه جدید پیام‌یار ${update!.version} آماده است؛ از همین برنامه به‌روزرسانی کنید.');
      }
      notifyListeners();
      return update != null;
    } on FormatException {
      updateCheckFailed = true;
      if (manual) onNotice?.call('اطلاعات نسخه معتبر نیست. بعداً دوباره بررسی کنید.');
      return false;
    } catch (_) {
      updateCheckFailed = true;
      if (manual) onNotice?.call('بررسی به‌روزرسانی ممکن نشد؛ اینترنت را بررسی کنید.');
      return false;
    } finally {
      _checkingRelease = null;
    }
  }

  /// Downloads the new version inside the app and opens Android's install screen.
  Future<void> installUpdate({ReleaseInfo? confirmed}) async {
    if (!AppChannel.inAppUpdates) return;
    if (confirmed != null && (confirmed.sha256 != update?.sha256 || confirmed.url != update?.url)) {
      onNotice?.call('نسخهٔ پیشنهادی تغییر کرد. دوباره نسخه را بررسی کنید.');
      return;
    }
    final info = update;
    if (info == null || updateProgress != null) return;
    if (!android) {
      await UpdateService.openDownload(info.url);
      return;
    }
    updateProgress = 0;
    updateReceived = 0;
    updateTotal = info.sizeBytes;
    updateError = null;
    updateDismissed = false;
    notifyListeners();
    try {
      final state = await SmsBridge.installUpdate(info.url, sha256: info.sha256, size: info.sizeBytes);
      if (state == 'needs_permission') {
        updatePermissionPending = true;
        await _rememberPendingInstall(true);
        onNotice?.call('مجوز نصب را برای پیام‌یار فعال کنید؛ پس از بازگشت، دریافت و نصب خودکار ادامه می‌یابد.');
      } else if (state == 'installing') {
        updatePermissionPending = false;
        onNotice?.call('فایل با موفقیت بررسی شد. نصب نسخه جدید را در پنجره اندروید تأیید کنید.');
      }
    } on PlatformException catch (e) {
      updateError = e.message ?? 'به‌روزرسانی انجام نشد.';
    } catch (_) {
      updateError = 'به‌روزرسانی انجام نشد؛ اتصال اینترنت را بررسی و دوباره تلاش کنید.';
    } finally {
      updateProgress = null;
      notifyListeners();
    }
  }

  /// Continue exactly once after Android's "allow installing apps" settings screen.
  /// The package installer still requires the user's explicit confirmation.
  Future<void> resumePendingUpdate() async {
    if (!android || !updatePermissionPending || update == null ||
        updateProgress != null) {
      return;
    }
    updatePermissionPending = false;
    await _rememberPendingInstall(false);
    try {
      if (await SmsBridge.canInstallUpdate()) {
        onNotice?.call('مجوز نصب فعال شد. دریافت امن به‌روزرسانی ادامه پیدا می‌کند.');
        await installUpdate();
      } else {
        onNotice?.call('مجوز نصب پیام‌یار فعال نشده؛ از تنظیمات برنامه آن را روشن کنید.');
      }
    } catch (_) {
      onNotice?.call('بررسی مجوز نصب انجام نشد؛ دوباره به‌روزرسانی را امتحان کنید.');
    }
  }

  static const _pendingInstallKey = 'update_install_requested_at';

  /// Android may kill the app while the user is in the "install unknown apps" screen, so
  /// the request to continue must survive a restart.
  Future<void> _rememberPendingInstall(bool value) async {
    final p = await SharedPreferences.getInstance();
    if (value) {
      await p.setInt(_pendingInstallKey, DateTime.now().millisecondsSinceEpoch);
    } else {
      await p.remove(_pendingInstallKey);
    }
  }

  Future<void> _resumeInstallAfterRestart() async {
    final p = await SharedPreferences.getInstance();
    final at = p.getInt(_pendingInstallKey);
    if (at == null) return;
    final age = DateTime.now().millisecondsSinceEpoch - at;
    if (age < 0 || age > const Duration(minutes: 10).inMilliseconds) {
      return _rememberPendingInstall(false);
    }
    updatePermissionPending = true;
    await resumePendingUpdate();
  }

  void dismissUpdate() {
    updateDismissed = true;
    notifyListeners();
  }

  // ───────────── loading ─────────────

  /// Reads every SMS in one native pass. The first 150 messages appear at once; the rest follow in large pages.
  Future<void> loadAll() async {
    if (!android || !permissions.isDefault || !permissions.canRead || loadingAll) return;
    loadingAll = true;
    error = null;
    loadedCount = 0;
    final generation = ++_generation;
    _buffer = [];
    // First load fills the screen page by page; a reload swaps in the result at the end.
    _progressive = messages.isEmpty;
    if (_progressive) _reset();
    notifyListeners();
    try {
      await SmsBridge.loadAll(generation);
      if (generation != _generation) return;
      messages = _buffer;
      if (!_progressive) _rebuild();
      _buffer = [];
      unawaited(_loadNames());
    } catch (_) {
      error = 'خواندن پیامک‌های گوشی ممکن نشد.';
    } finally {
      if (generation == _generation) {
        loadingAll = false;
        // Copying the whole inbox to the report isolate would stutter the first scrolls.
        if (error == null && messages.isNotEmpty) _scheduleReport(const Duration(seconds: 4));
        notifyListeners();
      }
    }
  }

  void _onPage(Object? args) {
    if (args is! Map || args['generation'] != _generation || !loadingAll ||
        !permissions.isDefault || !permissions.canRead) { return; }
    final page = SmsBridge.fromColumns(args);
    _buffer.addAll(page);
    loadedCount = _buffer.length;
    if (_progressive) {
      final firstPage = loadedCount == page.length;
      messages = _buffer;
      _ingest(page);
      revision++;
    _reportRevision++;
      if (firstPage) {
        unawaited(_loadNames());
        notifyListeners();
      }
    }
  }

  /// Re-reads only the newest messages and merges them, so a change never reloads the whole inbox.
  Future<void> refresh() async {
    if (!android) return;
    if (loadingAll || loading) {
      _debounce?.cancel();
      _debounce = Timer(const Duration(milliseconds: 800), refresh);
      return;
    }
    loading = true;
    try {
      permissions = await SmsBridge.status();
      if (!permissions.isDefault || !permissions.canRead) return;
      if (messages.isEmpty) {
        loading = false;
        await loadAll();
        return;
      }
      const window = 300;
      final page = await SmsBridge.read(limit: window);
      if (!permissions.isDefault || !permissions.canRead) return;
      if ((page.length == window || page.length == messages.length) &&
          page.length <= messages.length && _samePage(page, messages)) {
        unawaited(_loadNames());
        return;
      }
      if (page.length < window) {
        messages = page;
      } else {
        final last = page.last;
        final older = messages.where((m) => m.date.isBefore(last.date) ||
            (m.date == last.date && (m.id ?? 0) < (last.id ?? 0)));
        messages = [...page, ...older];
      }
      _rebuild();
      unawaited(_loadNames());
    } catch (_) {
      error = 'به‌روزرسانی پیام‌ها انجام نشد.';
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  static bool _samePage(List<MessageRecord> rows, List<MessageRecord> previous) {
    for (var i = 0; i < rows.length; i++) {
      final a = rows[i], b = previous[i];
      if (a.id != b.id || a.date != b.date || a.body != b.body || a.sender != b.sender ||
          a.read != b.read || a.type != b.type || a.simSlot != b.simSlot ||
          a.outgoing != b.outgoing || a.delivery != b.delivery) {
        return false;
      }
    }
    return true;
  }

  Future<void>? _namesRequest;
  int _contactEpoch = 0;
  DateTime? _lastNamesLoad;

  /// Refreshes saved contact names after returning from the phonebook.
  /// Empty/missing results are not cached permanently.
  Future<void> refreshContactNames({bool force = false}) => _loadNames(force: force);

  Future<void> _loadNames({bool force = false}) async {
    final previous = _namesRequest;
    if (previous != null) await previous;
    if (!permissions.contacts || !permissions.isDefault || !permissions.canRead) return;
    if (_namesRequest != null) return;
    final epoch = _contactEpoch;
    final all = conversations.map((c) => c.address)
        .where((a) => RegExp(r'\d{5}').hasMatch(a)).toSet().toList();
    if (all.isEmpty) return;
    final now = DateTime.now();
    final refreshAll = force || _lastNamesLoad == null ||
        now.difference(_lastNamesLoad!) >= const Duration(minutes: 2);
    final requested = refreshAll ? all : all.where((a) => !names.containsKey(a)).toList();
    if (requested.isEmpty) return;
    final request = _applyNames(requested, epoch, now, force);
    _namesRequest = request;
    try {
      await request;
    } finally {
      _namesRequest = null;
    }
  }

  Future<void> _applyNames(List<String> requested, int epoch, DateTime now, bool force) async {
    try {
      final found = await SmsBridge.contactNames(requested, force: force);
      if (!permissions.contacts || !permissions.isDefault || !permissions.canRead || epoch != _contactEpoch) return;
      var changed = false;
      for (final address in requested) {
        final updated = found[address] ?? '';
        final canonical = key(address);
        if (names[address] != updated || names[canonical] != updated) changed = true;
        names[address] = updated;
        names[canonical] = updated; // +98 / 0098 / 09 share the same name
      }
      _lastNamesLoad = now;
      if (changed) { directoryRevision++; notifyListeners(); }
    } catch (_) {
      // Keep existing names if the contacts provider is temporarily unavailable.
    }
  }

  // ───────────── grouping ─────────────

  void _reset() {
    failedMessagesCount = 0;
    _groups.clear();
    _info.clear();
    conversations = [];
  }

  /// Adds messages (already newest-first) to their conversations. Conversations stay ordered by latest message.
  void _ingest(List<MessageRecord> page) {
    for (final m in page) {
      if (m.sender.isEmpty) continue;
      if (m.id != null && m.failedSendOrDelivery) failedMessagesCount++;
      final k = key(m.sender);
      var list = _groups[k];
      if (list == null) {
        list = _groups[k] = [];
        conversations.add(Conversation(m.sender, list));
        _info[k] = ConvInfo(MessageLogic.category(m), !m.outgoing && MessageLogic.suspicious(m.body));
      }
      list.add(m);
      if (!m.read && !m.outgoing) _info[k]!.unread++;
    }
  }

  void _rebuild() {
    _reset();
    _ingest(messages);
    revision++;
    _reportRevision++;
  }

  /// Exercises the production ingestion path without native Android channels.
  /// This is the grouping logic used by the inbox; legacy ConversationLogic
  /// grouping tests alone do not cover it.
  @visibleForTesting
  void ingestForTesting(List<MessageRecord> rows) {
    messages = List.of(rows);
    _rebuild();
    notifyListeners();
  }

  String displayName(String address) {
    final direct = names[address];
    if (direct != null && direct.isNotEmpty) return direct;
    final canonical = names[key(address)];
    return canonical == null || canonical.isEmpty ? address : canonical;
  }

  String key(String address) => _keyCache[address] ??= ConversationLogic.normalize(address);
  bool isArchived(String address) => archived.contains(key(address));
  bool isPinned(String address) => pinned.contains(key(address));

  Conversation? conversationFor(String address) {
    final list = _groups[key(address)];
    if (list == null || list.isEmpty) return null;
    return Conversation(list.first.sender, list);
  }

  ConvInfo? infoFor(String address) => _info[key(address)];
  int unreadCount(Conversation c) => _info[key(c.address)]?.unread ?? 0;
  MessageCategory categoryOf(Conversation c) => _info[key(c.address)]?.category ?? MessageCategory.personal;
  int get unreadConversations => _info.values.where((i) => i.unread > 0).length;

  final _visibleCache = <bool, List<Conversation>>{};
  int _visibleRevision = -1, _visibleDirectory = -1;

  /// Pinned conversations first, then by latest message.
  List<Conversation> visible({required bool archive}) {
    if (_visibleRevision != revision || _visibleDirectory != directoryRevision) {
      _visibleCache.clear();
      _visibleRevision = revision;
      _visibleDirectory = directoryRevision;
    }
    final cached = _visibleCache[archive];
    if (cached != null) return cached;
    final top = <Conversation>[], rest = <Conversation>[];
    for (final c in conversations) {
      final k = key(c.address);
      if (archived.contains(k) != archive) continue;
      (pinned.contains(k) ? top : rest).add(c);
    }
    return _visibleCache[archive] = List.unmodifiable([...top, ...rest]);
  }

  /// Latest reports; recomputed off the UI thread whenever messages change.
  /// Returns the previous result (or an empty one) while a new one is being built.
  ReportData get report {
    final cached = _report;
    if (!reportFailed && (cached == null || cached.revision != _reportRevision)) _scheduleReport();
    return cached ?? ReportData(-1, ReportResult.empty, const []);
  }

  /// True until the first report for the current messages is ready.
  bool get reportPending => _report == null || _report!.revision != _reportRevision;

  DateTime? _reportDue;

  void _scheduleReport([Duration? delay]) {
    if (_reportRunning || _disposed) return;
    final wait = delay ?? Duration(milliseconds: loadingAll ? 250 : 0);
    final due = DateTime.now().add(wait);
    // An opened report page overrides a relaxed background schedule.
    if ((_reportTimer?.isActive ?? false) && !due.isBefore(_reportDue!)) return;
    _reportTimer?.cancel();
    _reportDue = due;
    _reportTimer = Timer(wait, _runReport);
  }

  /// Set when the last calculation failed, so the page offers a retry instead of a spinner.
  bool reportFailed = false;

  void retryReport() {
    reportFailed = false;
    _scheduleReport();
    notifyListeners();
  }

  Future<void> _runReport() async {
    _reportRunning = true;
    final rev = _reportRevision;
    final snapshot = messages;
    try {
      final result = await compute(buildReport, snapshot);
      reportFailed = false;
      final top = conversations.toList()..sort((a, b) => b.count.compareTo(a.count));
      if (_reportRevision == rev) _report = ReportData(rev, result, top.take(5).toList());
      if (android && !loadingAll && _reportRevision == rev) unawaited(_financeAlerts(result));
    } catch (_) {
      // A failed report must never break the inbox; the next change retries.
      reportFailed = _reportRevision == rev;
    } finally {
      _reportRunning = false;
      // A newer SMS page may arrive while the isolate is computing. Never
      // leave reports stuck with a stale snapshot until the user opens them.
      if (_reportRevision != rev) _scheduleReport();
    }
    if (!_disposed) notifyListeners();
  }

  Future<void> _financeAlerts(ReportResult result) async {
    try {
      await FinanceAlerts.syncBills(result.bills);
      final notice = await FinanceAlerts.check(result, DateTime.now());
      if (notice != null && !_disposed) onNotice?.call(notice);
    } catch (_) {/* A reminder problem must never affect the inbox. */}
  }

  // ───────────── backup ─────────────

  void selectSim(int id) {
    if (!sims.any((sim) => sim['id'] == id && id >= 0)) return;
    selectedSim = id;
    notifyListeners();
    unawaited(_rememberSelectedSim(id));
  }

  Future<void> _rememberSelectedSim(int id) async {
    try {
      final preferences = await SharedPreferences.getInstance();
      await preferences.setInt('selected_send_sim', id);
    } catch (_) {
      // A persistence failure must not break a user-initiated send.
    }
  }

  /// Settings, templates and broadcast groups as portable JSON text (never SMS or contacts).
  String exportBackup(AppSettings s) => jsonEncode({
    'payamyar_backup': 1,
    'settings': s.toJson(),
    'templates': templates,
    'groups': [for (final g in smsGroups.groups) g.toJson()],
  });

  /// Restores [exportBackup] output. Returns false for text that is not a PayamYar backup.
  Future<bool> importBackup(String text, AppSettings s) async {
    try {
      final start = text.indexOf('{');
      if (start < 0) return false;
      final data = jsonDecode(text.substring(start)) as Map<String, dynamic>;
      if (data['payamyar_backup'] != 1) return false;
      if (data['settings'] is Map) await s.restore(Map<String, dynamic>.from(data['settings'] as Map));
      final t = (data['templates'] as List?)?.whereType<String>().where((x) => x.trim().isNotEmpty) ?? const <String>[];
      for (final x in t) {
        if (!templates.contains(x) && templates.length < 300) templates.add(x);
      }
      for (final row in (data['groups'] as List?) ?? const []) {
        try {
          final g = SmsGroup.fromJson(Map<String, dynamic>.from(row as Map));
          if (!smsGroups.groups.any((e) => e.name == g.name)) await smsGroups.save(g.name, g.recipients);
        } catch (_) {/* skip invalid group */}
      }
      await _savePrefs();
      notifyListeners();
      return true;
    } catch (_) {
      return false;
    }
  }

  // ───────────── local organisation ─────────────

  Future<void> _savePrefs() async {
    final p = await SharedPreferences.getInstance();
    await p.setStringList('archived', archived.toList());
    await p.setStringList('pinned', pinned.toList());
    await p.setStringList('templates_user', templates);
    await p.setStringList('pinned_messages', [for (final e in pinnedMessages.entries) '${e.key}|${e.value}']);
  }

  void toggleArchive(String address) {
    final k = key(address);
    directoryRevision++;
    if (!archived.remove(k)) archived.add(k);
    notifyListeners();
    _savePrefs();
  }

  void togglePin(String address) {
    final k = key(address);
    directoryRevision++;
    final nowPinned = !pinned.remove(k);
    if (nowPinned) pinned.add(k);
    notifyListeners();
    _savePrefs();
    onNotice?.call(nowPinned ? 'گفتگو بالای فهرست سنجاق شد.' : 'سنجاق برداشته شد.');
  }

  int? pinnedMessageId(String address) => pinnedMessages[key(address)];

  void togglePinMessage(String address, int id) {
    final k = key(address);
    if (pinnedMessages[k] == id) {
      pinnedMessages.remove(k);
    } else {
      pinnedMessages[k] = id;
    }
    notifyListeners();
    _savePrefs();
  }

  void addTemplate(String text) {
    final t = text.trim();
    if (t.isEmpty || templates.contains(t)) return;
    templates = [t, ...templates];
    notifyListeners();
    _savePrefs();
  }

  void removeTemplate(String text) {
    templates = templates.where((t) => t != text).toList();
    notifyListeners();
    _savePrefs();
  }

  // ───────────── message actions ─────────────

  /// Marks a conversation read at once on screen, then writes it to the phone in the background.
  Future<void> markRead(Conversation c) async {
    final k = key(c.address);
    if (android) unawaited(SmsBridge.clearNotifications(c.address));
    final ids = <int>{for (final m in c.messages) if (!m.read && !m.outgoing && m.id != null) m.id!};
    if (ids.isEmpty) return;
    // Clearing the badge is a UI concern and must work even when PayamYar is not the default
    // SMS app; only the write back to the phone's database needs that role. Returning early
    // here left the unread badge stuck forever on non-default devices.
    void patch(List<MessageRecord> list) {
      for (var i = 0; i < list.length; i++) {
        if (ids.contains(list[i].id)) list[i] = _copy(list[i], read: true);
      }
    }
    patch(_groups[k] ?? const []);
    if (!identical(_groups[k], messages)) patch(messages);
    _info[k]?.unread = 0;
    revision++;
    notifyListeners();
    if (!android || !isDefault) return;
    try {
      await SmsBridge.markRead(ids.toList());
    } catch (_) {
      onNotice?.call('خوانده‌شدن پیام‌ها ثبت نشد.');
    }
  }

  Future<void> markAllRead() async {
    if (android && !isDefault) {
      onNotice?.call('برای این کار، پیام‌یار باید پیام‌رسان پیش‌فرض باشد.');
      return;
    }
    for (final c in conversations.where((c) => unreadCount(c) > 0).toList()) {
      await markRead(c);
    }
  }

  Future<bool> deleteMessages(List<int> ids) async {
    if (ids.isEmpty) return true;
    if (android) {
      if (!isDefault) {
        onNotice?.call('برای حذف پیام، پیام‌یار باید پیام‌رسان پیش‌فرض باشد.');
        return false;
      }
      try {
        await SmsBridge.delete(ids);
      } catch (_) {
        onNotice?.call('حذف پیام انجام نشد.');
        return false;
      }
    }
    final set = ids.toSet();
    messages = messages.where((m) => !set.contains(m.id)).toList();
    if (starredIds.intersection(set).isNotEmpty) {
      starredIds.removeAll(set);
      await _saveStars();
    }
    pinnedMessages.removeWhere((_, id) => set.contains(id));
    _rebuild();
    notifyListeners();
    return true;
  }

  Future<bool> block(String address) async {
    if (!android) return false;
    try {
      await SmsBridge.block(address);
      onNotice?.call('${displayName(address)} مسدود شد.');
      return true;
    } on PlatformException catch (e) {
      onNotice?.call(e.message ?? 'مسدود کردن انجام نشد.');
      return false;
    }
  }

  /// Queues an SMS with a 5-second undo window. Returns null if sending failed to start.
  Future<PendingSend?> send(String to, String body, {DateTime? scheduledAt, bool exactBody = false, int? privateSim, int? groupSim, DateTime? groupTime, bool silent = false}) async {
    final text = exactBody ? body : settings?.withSignature(body) ?? body.trim();
    final target = to.trim();
    if (text.isEmpty || target.isEmpty) return null;
    if (!android) {
      messages = [MessageRecord(sender: target, body: text, date: DateTime.now(), outgoing: true, type: 2, id: DateTime.now().millisecondsSinceEpoch), ...messages];
      _rebuild();
      notifyListeners();
      return null;
    }
    // A non-default SMS app cannot reliably write its sent row to Android's SMS provider.
    // Refuse the send and preserve the user's draft instead of showing a ghost message.
    final permissionError = sendPermissionError;
    if (permissionError != null) {
      onNotice?.call(permissionError);
      return null;
    }
    if (sims.isEmpty || findingSims) await refreshSims();
    final sendSim = groupSim ?? privateSim ?? GroupSimChoice.privateSend(selectedSim, sims) ?? -1;
    if (sendSim < 0 || !sims.any((sim) => sim['id'] == sendSim)) {
      onNotice?.call(simError ?? 'سیم‌کارت ارسال مشخص نیست. ابتدا سیم‌کارت ۱ یا ۲ را انتخاب کنید؛ متن پیام حفظ شد.');
      return null;
    }
    try {
      final now = DateTime.now();
      final delay = scheduledAt == null
          ? (settings?.sendDelay ?? const Duration(seconds: 5))
          : scheduledAt.difference(now);
      if (scheduledAt != null && (delay.inMilliseconds < 5000 || delay > const Duration(days: 30))) {
        onNotice?.call('زمان ارسال را بین ۵ ثانیه تا ۳۰ روز آینده تنظیم کنید.');
        return null;
      }
      final id = await SmsBridge.queue(target, text, sendSim, scheduled: scheduledAt!=null, delay: delay, group: groupSim != null, groupTime: groupTime);
      final pending = PendingSend(id, target, text, now.add(delay),
          scheduled: scheduledAt != null, window: delay);
      if(!pendingSends.any((p)=>p.id==id))pendingSends.add(pending);
      if (!silent) notifyListeners();
      _scheduleSendPoll();
      return pending;
    } on PlatformException catch (e) {
      onNotice?.call(e.message ?? 'ارسال ممکن نشد.');
      return null;
    } catch (_) {
      // Any other failure must also release the caller's "sending" state.
      onNotice?.call('ارسال ممکن نشد؛ متن پیام حفظ شد.');
      return null;
    }
  }

  /// Queues one text for many recipients in a single native call, so 200 numbers are stored
  /// in about a second. Returns the accepted sends by number; on failure the reason is shown.
  /// [at] is the moment written on every row: now, or [scheduledAt] for a planned broadcast.
  Future<Map<String, PendingSend>> sendBulk(List<String> targets, String body,
      {required int? sim, required DateTime at, bool exactBody = false, DateTime? scheduledAt}) async {
    final text = exactBody ? body : settings?.withSignature(body) ?? body.trim();
    if (text.isEmpty || targets.isEmpty) return const {};
    if (!android) {
      messages = [
        for (final (i, to) in targets.indexed)
          MessageRecord(sender: to, body: text, date: at, outgoing: true, type: 2,
            id: at.millisecondsSinceEpoch + i),
        ...messages,
      ];
      _rebuild();
      notifyListeners();
      return const {};
    }
    final problem = sendPermissionError;
    if (problem != null || sim == null || sim < 0) {
      onNotice?.call(problem ?? 'برای ارسال گروهی، سیم‌کارت فعال را انتخاب کنید.');
      return const {};
    }
    final accepted = <String, PendingSend>{};
    try {
      final delay = scheduledAt?.difference(DateTime.now()) ?? settings?.sendDelay ?? const Duration(seconds: 5);
      if (scheduledAt != null && (delay < const Duration(minutes: 1) || delay > const Duration(days: 30))) {
        onNotice?.call('زمان ارسال باید بین ۱ دقیقه تا ۳۰ روز آینده باشد.');
        return const {};
      }
      for (var i = 0; i < targets.length; i += 500) {
        final part = targets.skip(i).take(500).toList();
        final ids = await SmsBridge.queueBatch(part, text, sim, delay: delay, groupTime: at);
        final deadline = DateTime.now().add(delay);
        for (var n = 0; n < part.length && n < ids.length; n++) {
          if (ids[n].isEmpty) continue;
          accepted[part[n]] = PendingSend(ids[n], part[n], text, deadline, window: delay, bulk: true,
            scheduled: scheduledAt != null);
        }
      }
    } on PlatformException catch (e) {
      onNotice?.call(e.message ?? 'ارسال ممکن نشد؛ متن پیام حفظ شد.');
    } catch (_) {
      onNotice?.call('ارسال ممکن نشد؛ متن پیام حفظ شد.');
    }
    pendingSends.addAll(accepted.values);
    notifyListeners();
    _scheduleSendPoll();
    return accepted;
  }

  void _forgetCancelled(Set<String> ids) {
    if (_disposed) return;
    final gone = [for (final p in pendingSends) if (ids.contains(p.id)) p];
    if (gone.isEmpty) return;
    pendingSends.removeWhere((p) => ids.contains(p.id));
    notifyListeners();
    // A planned broadcast that never went out must not stay in the reports.
    unawaited(smsGroups.dropCancelled({for (final p in gone) if (p.scheduled) p.to: p.deadline})
        .catchError((_) {}));
  }

  /// Cancels every recipient of a broadcast that was not attempted yet, in one step.
  Future<List<PendingSend>> undoBulk(Iterable<PendingSend> list) async {
    final Set<String> ids;
    try {
      ids = await SmsBridge.cancelBulk(ids: [for (final p in list) p.id]);
    } catch (_) {
      onNotice?.call('لغو ارسال انجام نشد؛ دوباره تلاش کنید.');
      return const [];
    }
    final cancelled = [for (final p in list) if (ids.contains(p.id)) p];
    pendingSends.removeWhere((p) => ids.contains(p.id));
    notifyListeners();
    onNotice?.call(cancelled.isEmpty ? 'مهلت لغو تمام شده است.' : 'ارسال ${cancelled.length} پیام لغو شد.');
    return cancelled;
  }

  Future<bool> revise(PendingSend p,String body,DateTime? at,int sim)async{
    if(!p.scheduled||p.bulk||!pendingSends.contains(p))return false;
    try{
      if(!await SmsBridge.revise(p.id,body,at,sim))return false;
      final i=pendingSends.indexOf(p);
      if(i>=0)pendingSends[i]=PendingSend(p.id,p.to,body,at??DateTime.now(),scheduled:at!=null,window:Duration.zero);
      if(!_closed){notifyListeners();_scheduleSendPoll();}
      return true;
    }catch(_){return false;}
  }

  Future<bool> undo(PendingSend p) async {
    // A native error must not escape: callers would be left stuck in "sending".
    bool ok;
    try { ok = await SmsBridge.cancel(p.id); } catch (_) { ok = false; }
    if (ok) {
      pendingSends.remove(p);
      notifyListeners();
      onNotice?.call('ارسال لغو شد.');
    } else {
      onNotice?.call('مهلت لغو تمام شده است.');
    }
    return ok;
  }

  /// Coalesce UI updates while staging a bulk SMS queue.
  void notifyBulkQueueChanged() => notifyListeners();

  Timer? _sendPoll;
  DateTime? _nextPollAt;
  bool _polling = false;
  bool _closed = false;

  void _scheduleSendPoll() {
    if (_closed || _polling || pendingSends.isEmpty) return;
    final next = pendingSends.map((p) => p.deadline).reduce((a, b) => a.isBefore(b) ? a : b);
    final wait = next.difference(DateTime.now());
    // A newly queued short send can precede a previously scheduled send.
    final age=DateTime.now().difference(next);
    final minimumPoll = pendingSends.length > 20
        ? const Duration(seconds: 6) : age.inSeconds<3
          ? const Duration(milliseconds: 350) : const Duration(seconds: 2);
    final duration = wait > minimumPoll ? wait : minimumPoll;
    final requestedAt = DateTime.now().add(duration);
    // Hundreds of contacts should not cancel/recreate a status timer for each
    // queue insertion; keep an already-armed earlier wake.
    if (_sendPoll?.isActive == true &&
        _nextPollAt != null && !_nextPollAt!.isAfter(requestedAt)) {
      return;
    }
    _sendPoll?.cancel();
    _nextPollAt = requestedAt;
    _sendPoll = Timer(duration, _pollSends);
  }

  Future<void> _pollSends() async {
    if (_closed || _polling) return;
    _nextPollAt = null;
    _polling = true;
    final now = DateTime.now();
    final due = pendingSends.where((p) => !p.deadline.isAfter(now)).toList();
    final completed = <PendingSend>{};
    try {
      // One channel read for the whole group keeps inbox and SIM operations responsive.
      for (var i = 0; i < due.length && !_closed; i += 500) {
        final batch = due.skip(i).take(500).toList();
        final states = await SmsBridge.sendStates(batch.map((p) => p.id).toList());
        if (_closed) return;
        final active = pendingSends.toSet();
        for (final pending in batch) {
          if (!active.contains(pending)) continue;
          final state = states[pending.id];
          if (pending.waitForReceipt(state, now)) continue;
          completed.add(pending);
          if (pending.bulk) continue; // Shown by the queue card and one summary notification.
          if(state==null||['send_unconfirmed','unknown','pending'].contains(state)){
            onNotice?.call('وضعیت ارسال مشخص نیست. پیش از تلاش دوباره، گفتگو را بررسی کنید.');
          }else if(state=='queue_unreadable'||state=='cancelled_after_restart'){
            onNotice?.call('بازیابی پیام از صف ممکن نشد. وضعیت ارسال را بررسی کنید.');
          }else if (state.startsWith('send_failed')) {
            onNotice?.call('ارسال به ${pending.to} انجام نشد: ${state.split(':').skip(1).join(':')}');
          } else if (state == 'delivery_failed') {
            onNotice?.call('تحویل پیام به ${pending.to} ناموفق بود.');
          }
        }
      }
    } on PlatformException {
      // Keep durable queue entries visible while the channel reconnects.
    } finally {
      _polling = false;
      if (!_closed && completed.isNotEmpty) {
        pendingSends.removeWhere(completed.contains);
        notifyListeners();
        _refreshSoon();
      }
      _scheduleSendPoll();
    }
  }

  static MessageRecord _copy(MessageRecord m, {bool? read}) => MessageRecord(
    sender: m.sender, body: m.body, date: m.date, outgoing: m.outgoing, id: m.id,
    read: read ?? m.read, type: m.type, delivery: m.delivery, simSlot: m.simSlot);

  @override
  void dispose() {
    cityTimer?.cancel();
    _disposed = true;
    _closed = true;
    _sendPoll?.cancel();
    _debounce?.cancel();
    _reportTimer?.cancel();
    if (android) {
      SmsBridge.stopListening();
      SmsBridge.onBulkCancelled = null;
    }
    smsGroups.dispose();
    folders.dispose();
    super.dispose();
  }
}
