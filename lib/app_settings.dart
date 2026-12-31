import 'package:flutter/services.dart';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

const brand = Color(0xFF087F81);
const palettes = [brand, Color(0xFF305F91), Color(0xFF75539A), Color(0xFF9F5369), Color(0xFF47765F), Color(0xFFA17A37)];

/// How the user is told that an SMS left the phone.
/// Read natively as `flutter.sentFeedback` (FlutterSharedPreferences, stored as Long).
enum SentFeedback { sound, notification, silent }

/// Ready-made chat looks. Order is persisted; append new ones at the end.
enum ChatStyle { traditional, glass, minimal, classic }

const chatStyleNames = {
  ChatStyle.traditional: 'سنتی',
  ChatStyle.glass: 'شیشه‌ای',
  ChatStyle.minimal: 'مینیمال',
  ChatStyle.classic: 'کلاسیک',
};

/// Look of the glass banner shown inside the app when a message arrives.
enum BannerStyle { glass, vivid, minimal }

/// The order is shared with the Android floating card and the settings backup.
enum BannerActionSize {
  compact('جمع‌وجور', 26, 12, 14, 8),
  regular('معمولی', 32, 13, 16, 10),
  large('درشت', 38, 15, 18, 12);

  const BannerActionSize(this.title, this.height, this.font, this.icon, this.padding);
  final String title;
  final double height, font, icon, padding;

  static BannerActionSize fromIndex(int index) =>
      values[index.clamp(0, values.length - 1)];
}

const bannerStyleNames = {
  BannerStyle.glass: 'شیشه‌ای',
  BannerStyle.vivid: 'رنگی',
  BannerStyle.minimal: 'ساده',
};

/// Ready-made answers offered on the notification and the in-app banner.
const defaultQuickReplies = ['باشه 👍', 'ممنون', 'الان نمی‌تونم صحبت کنم', 'بعداً تماس می‌گیرم', 'رسیدم'];

/// Appearance, sending and privacy preferences.
class AppSettings extends ChangeNotifier {
  int palette = 0;
  ThemeMode mode = ThemeMode.system;
  bool autoNight = false;
  int nightStart = 20 * 60;
  int nightEnd = 7 * 60;
  double scale = 1;
  int fontChoice = 0; // 0 = Vazirmatn, 1 = Android default, 2 = Android serif / Naskh fallback
  bool hidePreview = true;
  bool notifyPreview = false;
  bool notifyIncoming = true;
  bool notifySent = true;

  // ── sending ──
  bool sendDelayEnabled = true;
  /// Undo window before the SMS really leaves, 1..10 seconds.
  int sendDelaySeconds = 5;
  SentFeedback sentFeedback = SentFeedback.sound;
  bool enterToSend = false;
  bool signatureEnabled = false;
  String signature = '';
  int replyTone = 0;
  bool smartReplies = true;
  /// App-side recipient selection capacity, not an operator sending allowance.
  /// For >500, the user must explicitly opt in; all SMS remain subject to carrier policy.
  int recipientCapacity = 500;
  // Off by default: a horizontal-swipe recogniser competes with vertical list
  // scrolling, so diagonal thumb flicks were often swallowed. Stored under a new
  // key so existing installs get the new default; users can still opt in.
  bool swipeTabs = false;
  bool swipeRows = false;
  bool useWallpaper = false;
  Color? wallpaperAccent;
  bool reduceEffects = false;

  // ── chat look ──
  ChatStyle chatStyle = ChatStyle.traditional;
  double bubbleText = 15.5;

  // ── notification look (the notify* keys are also read natively by Notifier.kt) ──
  bool notifyInApp = true;
  BannerStyle bannerStyle = BannerStyle.glass;
  int bannerTint = 0;
  double bannerHue = -1; // -1 = chosen brand palette, 0..360 = user-selected colour
  double bannerBlur = 18;
  double bannerEdge = .72;
  double bannerShine = .55;
  double bannerCorner = 26;
  double bannerOpacity = .9;
  bool swipeRightRead = true;
  bool swipeLeftRead = true;
  bool bannerTop = true;
  int bannerSeconds = 6;
  bool bannerCompact = false;
  double bannerMaxWidth = 360;
  bool bannerBubbles = true;
  bool bannerSourceColors = true;
  Map<String, int> bannerSenderTints = {};

  static Map<String, int> _senderTints(Object? raw) {
    if (raw is! String) return {};
    try {
      final data = jsonDecode(raw);
      if (data is Map) {
        return {
          for (final key in const ['EITAA', 'BALE', 'TELEGRAM', 'WHATSAPP'])
            if (data[key] is int) key: 0xff000000 | ((data[key] as int) & 0xffffff),
        };
      }
    } on FormatException {
      return {};
    }
    return {};
  }
  bool notifyGlassAvatar = true;
  int notifyAvatarShape = 0; // 0 = circle, 1 = soft square
  bool notifyBubbles = false;
  bool notifyQuickReply = true;
  bool notifyOtpCopy = true;
  BannerActionSize bannerActionSize = BannerActionSize.compact;
  bool bannerActionIcons = true;
  bool bannerActionCode = false;
  bool notifyOpen = true, notifyDismiss = true, notifyMarkRead = true, notifyCall = true;
  List<String> quickReplies = List.of(defaultQuickReplies);

  Color get bannerColor => bannerHue < 0 ? palettes[bannerTint] :
      HSVColor.fromAHSV(1, bannerHue, .75, .57).toColor();

  // ── quiet hours (minutes after midnight), read natively ──
  bool quietHours = false;
  int quietStart = 23 * 60;
  int quietEnd = 7 * 60;

  // ── group sending ──
  /// No broadcast SMS leaves the phone in this window; read natively by SmsCore.kt.
  bool sendQuiet = false;
  int sendQuietStart = 22 * 60;
  int sendQuietEnd = 8 * 60;
  /// Price of one SMS part in toman, entered by the user; 0 = not set.
  double smsPrice = 0;

  /// Large text and only a few main buttons on the first screen.
  bool simpleMode = false;
  /// Text scale before the phone's own setting; simple mode never goes below 1.3.
  double get textScale => simpleMode && scale < 1.3 ? 1.3 : scale;

  /// Scheduled dark mode is local to the device and never depends on location.
  ThemeMode effectiveMode(DateTime now) {
    if (!autoNight) return mode;
    final minute = now.hour * 60 + now.minute;
    final dark = nightStart < nightEnd
        ? minute >= nightStart && minute < nightEnd
        : nightStart > nightEnd && (minute >= nightStart || minute < nightEnd);
    return dark ? ThemeMode.dark : ThemeMode.light;
  }

  Duration get sendDelay => sendDelayEnabled ? Duration(seconds: sendDelaySeconds) : Duration.zero;

  Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    palette = (p.getInt('palette') ?? 0).clamp(0, palettes.length - 1).toInt();
    mode = ThemeMode.values[(p.getInt('theme') ?? 0).clamp(0, 2).toInt()];
    autoNight = p.getBool('autoNight') ?? false;
    nightStart = (p.getInt('nightStart') ?? 20 * 60).clamp(0, 1439).toInt();
    nightEnd = (p.getInt('nightEnd') ?? 7 * 60).clamp(0, 1439).toInt();
    scale = (p.getDouble('scale') ?? 1).clamp(1.0, 1.5).toDouble();
    fontChoice = (p.getInt('fontChoice') ?? 0).clamp(0, 2).toInt();
    hidePreview = p.getBool('privatePreview') ?? true;
    notifyPreview = p.getBool('notifyPreview') ?? false;
    notifyIncoming = p.getBool('notifyIncoming') ?? true;
    notifySent = p.getBool('notifySent') ?? true;
    // Preserve the historic default for installations predating the preference.
    sendDelayEnabled = p.getBool('sendDelayEnabled') ?? p.getKeys().any((key)=>!key.startsWith('v5.'));
    if(!p.containsKey('sendDelayEnabled'))await p.setBool('sendDelayEnabled',sendDelayEnabled);
    sendDelaySeconds = (p.getInt('sendDelaySeconds') ?? 5).clamp(1, 10).toInt();
    sentFeedback = SentFeedback.values[(p.getInt('sentFeedback') ?? 0).clamp(0, SentFeedback.values.length - 1).toInt()];
    enterToSend = p.getBool('enterToSend') ?? false;
    signatureEnabled = p.getBool('signatureEnabled') ?? false;
    signature = p.getString('signature') ?? '';
    replyTone = (p.getInt('replyTone') ?? 0).clamp(0, 2).toInt();
    smartReplies = p.getBool('smartReplies') ?? true;
    recipientCapacity = _capacity(p.getInt('recipientCapacity') ?? 500);
    useWallpaper = p.getBool('useWallpaper') ?? false;
    if (useWallpaper) await _loadWallpaper();
    swipeRows = p.getBool('swipeRows') ?? false;
    swipeTabs = p.getBool('swipeTabsV2') ?? false;
    reduceEffects = p.getBool('reduceEffects') ?? false;
    chatStyle = ChatStyle.values[(p.getInt('chatStyle') ?? 0).clamp(0, ChatStyle.values.length - 1).toInt()];
    bubbleText = (p.getDouble('bubbleText') ?? 15.5).clamp(13, 20).toDouble();
    quietHours = p.getBool('quietHours') ?? false;
    quietStart = (p.getInt('quietStart') ?? 23 * 60).clamp(0, 1439).toInt();
    quietEnd = (p.getInt('quietEnd') ?? 7 * 60).clamp(0, 1439).toInt();
    sendQuiet = p.getBool('sendQuiet') ?? false;
    sendQuietStart = (p.getInt('sendQuietStart') ?? 22 * 60).clamp(0, 1439).toInt();
    sendQuietEnd = (p.getInt('sendQuietEnd') ?? 8 * 60).clamp(0, 1439).toInt();
    smsPrice = _price(p.getDouble('smsPrice') ?? 0);
    simpleMode = p.getBool('simpleMode') ?? false;
    notifyInApp = p.getBool('notifyInApp') ?? true;
    // Migration: retire the old vivid/minimal pop-ups. One unified glass style.
    bannerStyle = BannerStyle.glass;
    bannerTint = (p.getInt('bannerTint') ?? palette).clamp(0, palettes.length - 1).toInt();
    bannerHue = (p.getDouble('bannerHue') ?? -1).clamp(-1, 360).toDouble();
    bannerBlur = (p.getDouble('bannerBlur') ?? 18).clamp(0, 30).toDouble();
    bannerEdge = (p.getDouble('bannerEdge') ?? .72).clamp(.15, 1).toDouble();
    bannerShine = (p.getDouble('bannerShine') ?? .55).clamp(0, 1).toDouble();
    bannerCorner = (p.getDouble('bannerCorner') ?? 26).clamp(16, 36).toDouble();
    bannerOpacity = (p.getDouble('bannerOpacity') ?? .9).clamp(.78, 1).toDouble();
    swipeRightRead = p.getBool('swipeRightRead') ?? true;
    swipeLeftRead = p.getBool('swipeLeftRead') ?? !p.containsKey('swipeRightRead');
    bannerTop = p.getBool('bannerTop') ?? true;
    bannerSeconds = (p.getInt('bannerSeconds') ?? 6).clamp(2, 15).toInt();
    bannerCompact = false; // Legacy flag. The card always starts folded and can expand.
    bannerMaxWidth = (p.getDouble('bannerMaxWidth') ?? 360).clamp(280, 520).toDouble();
    bannerBubbles = p.getBool('bannerBubbles') ?? true;
    bannerSourceColors = p.getBool('bannerSourceColors') ?? true;
    bannerSenderTints = _senderTints(p.getString('bannerSenderTints'));
    notifyGlassAvatar = p.getBool('notifyGlassAvatar') ?? true;
    notifyAvatarShape = (p.getInt('notifyAvatarShape') ?? 0).clamp(0, 1).toInt();
    notifyBubbles = false; // No competing OS bubble when one floating style is selected.
    notifyQuickReply = p.getBool('notifyQuickReply') ?? true;
    notifyOtpCopy = p.getBool('notifyOtpCopy') ?? true;
    bannerActionSize = BannerActionSize.fromIndex(p.getInt('bannerActionSize') ?? 0);
    bannerActionIcons = p.getBool('bannerActionIcons') ?? true;
    bannerActionCode = p.getBool('bannerActionCode') ?? false;
    notifyOpen = p.getBool('notifyOpen') ?? true;
    notifyDismiss = p.getBool('notifyDismiss') ?? true;
    notifyMarkRead = p.getBool('notifyMarkRead') ?? true;
    notifyCall = p.getBool('notifyCall') ?? true;
    final replies = p.getString('notifyQuickReplies');
    quickReplies = replies == null ? List.of(defaultQuickReplies) : cleanReplies(replies.split('\n'));
    notifyListeners();
  }

  static double _price(double value) => value.isFinite ? value.clamp(0, 100000).toDouble() : 0;
  static int _capacity(int value) => const [500, 1000, 2000].contains(value) ? value : 500;

  Future<void> _loadWallpaper() async {
    try {
      final value = await const MethodChannel('ir.honarmardomi.payamyar/sms').invokeMethod<int>('wallpaperAccent');
      wallpaperAccent = value == null ? null : Color(value);
    } catch (_) { wallpaperAccent = null; }
  }
  Future<bool> selectWallpaper(bool value) async {
    if (value) {
      await _loadWallpaper();
      if (wallpaperAccent == null) return false;
    }
    useWallpaper = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('useWallpaper', value);
    notifyListeners();
    return true;
  }

  Future<void> update({int? palette, ThemeMode? mode, bool? autoNight, int? nightStart, int? nightEnd, double? scale, int? fontChoice,
      bool? hidePreview, bool? notifyPreview, bool? notifyIncoming, bool? notifySent,
      bool? sendDelayEnabled, int? sendDelaySeconds, SentFeedback? sentFeedback, bool? enterToSend,
      bool? signatureEnabled, String? signature, bool? smartReplies, int? replyTone, int? recipientCapacity,
       bool? swipeTabs, bool? swipeRows, bool? reduceEffects, ChatStyle? chatStyle,
      double? bubbleText, bool? quietHours, int? quietStart, int? quietEnd,
      bool? sendQuiet, int? sendQuietStart, int? sendQuietEnd, double? smsPrice, bool? simpleMode}) async {
    this.palette = palette ?? this.palette;
    this.mode = mode ?? this.mode;
    this.autoNight = autoNight ?? this.autoNight;
    this.nightStart = (nightStart ?? this.nightStart).clamp(0, 1439).toInt();
    this.nightEnd = (nightEnd ?? this.nightEnd).clamp(0, 1439).toInt();
    this.scale = (scale ?? this.scale).clamp(1.0, 1.5).toDouble();
    this.fontChoice = fontChoice ?? this.fontChoice;
    this.hidePreview = hidePreview ?? this.hidePreview;
    this.notifyPreview = notifyPreview ?? this.notifyPreview;
    this.notifyIncoming = notifyIncoming ?? this.notifyIncoming;
    this.notifySent = notifySent ?? this.notifySent;
    this.sendDelayEnabled = sendDelayEnabled ?? this.sendDelayEnabled;
    this.sendDelaySeconds = (sendDelaySeconds ?? this.sendDelaySeconds).clamp(1, 10).toInt();
    this.sentFeedback = sentFeedback ?? this.sentFeedback;
    this.enterToSend = enterToSend ?? this.enterToSend;
    this.signatureEnabled = signatureEnabled ?? this.signatureEnabled;
    this.signature = (signature ?? this.signature).trim();
    this.replyTone = (replyTone ?? this.replyTone).clamp(0, 2).toInt();
    this.smartReplies = smartReplies ?? this.smartReplies;
    this.recipientCapacity = _capacity(recipientCapacity ?? this.recipientCapacity);
    this.swipeRows = swipeRows ?? this.swipeRows;
    this.swipeTabs = swipeTabs ?? this.swipeTabs;
    if (swipeRows == true) this.swipeTabs = false;
    if (swipeTabs == true) this.swipeRows = false;
    this.reduceEffects = reduceEffects ?? this.reduceEffects;
    this.chatStyle = chatStyle ?? this.chatStyle;
    this.bubbleText = bubbleText ?? this.bubbleText;
    this.quietHours = quietHours ?? this.quietHours;
    this.quietStart = quietStart ?? this.quietStart;
    this.quietEnd = quietEnd ?? this.quietEnd;
    this.sendQuiet = sendQuiet ?? this.sendQuiet;
    this.sendQuietStart = (sendQuietStart ?? this.sendQuietStart).clamp(0, 1439).toInt();
    this.sendQuietEnd = (sendQuietEnd ?? this.sendQuietEnd).clamp(0, 1439).toInt();
    this.smsPrice = _price(smsPrice ?? this.smsPrice);
    this.simpleMode = simpleMode ?? this.simpleMode;
    notifyListeners();
    await _save();
  }

  Future<void> _save() async {
    final p = await SharedPreferences.getInstance();
    await p.setInt('palette', palette);
    await p.setInt('theme', mode.index);
    await p.setBool('autoNight', autoNight);
    await p.setInt('nightStart', nightStart);
    await p.setInt('nightEnd', nightEnd);
    await p.setDouble('scale', scale);
    await p.setInt('fontChoice', fontChoice);
    await p.setBool('privatePreview', hidePreview);
    // The keys below are also read by native notification code (FlutterSharedPreferences, "flutter." prefix).
    await p.setBool('notifyPreview', notifyPreview);
    await p.setBool('notifyIncoming', notifyIncoming);
    await p.setBool('notifySent', notifySent && sentFeedback != SentFeedback.silent);
    await p.setInt('sentFeedback', sentFeedback.index);
    await p.setBool('quietHours', quietHours);
    await p.setInt('quietStart', quietStart);
    await p.setInt('quietEnd', quietEnd);
    await p.setBool('sendQuiet', sendQuiet);
    await p.setInt('sendQuietStart', sendQuietStart);
    await p.setInt('sendQuietEnd', sendQuietEnd);
    await p.setDouble('smsPrice', smsPrice);
    await p.setBool('simpleMode', simpleMode);
    await p.setBool('sendDelayEnabled', sendDelayEnabled);
    await p.setInt('sendDelaySeconds', sendDelaySeconds);
    await p.setBool('enterToSend', enterToSend);
    await p.setBool('signatureEnabled', signatureEnabled);
    await p.setString('signature', signature);
    await p.setInt('replyTone', replyTone);
    await p.setBool('smartReplies', smartReplies);
    await p.setInt('recipientCapacity', recipientCapacity);
    await p.setBool('swipeRows', swipeRows);
    await p.setBool('swipeTabsV2', swipeTabs);
    await p.setBool('reduceEffects', reduceEffects);
    await p.setInt('chatStyle', chatStyle.index);
    await p.setDouble('bubbleText', bubbleText);
    await _saveNotify(p);
  }

  /// Notification look; separate from [update] to keep that signature readable.
  Future<void> updateNotify({bool? notifyInApp, BannerStyle? bannerStyle, int? bannerTint, double? bannerHue, double? bannerBlur,
      double? bannerEdge, double? bannerShine, double? bannerCorner,
      double? bannerOpacity, bool? bannerTop, bool? swipeRightRead, bool? swipeLeftRead, int? bannerSeconds, bool? bannerCompact,
      double? bannerMaxWidth, bool? bannerBubbles, bool? bannerSourceColors, Map<String, int>? bannerSenderTints, bool? notifyGlassAvatar,
      int? notifyAvatarShape, bool? notifyBubbles, bool? notifyQuickReply, bool? notifyOtpCopy,
      BannerActionSize? bannerActionSize, bool? bannerActionIcons, bool? bannerActionCode,
      bool? notifyOpen, bool? notifyDismiss, bool? notifyMarkRead, bool? notifyCall,
      List<String>? quickReplies}) async {
    this.notifyInApp = notifyInApp ?? this.notifyInApp;
    this.bannerStyle = BannerStyle.glass;
    this.bannerTint = (bannerTint ?? this.bannerTint).clamp(0, palettes.length - 1).toInt();
    this.bannerHue = (bannerHue ?? this.bannerHue).clamp(-1, 360).toDouble();
    this.bannerEdge = (bannerEdge ?? this.bannerEdge).clamp(.15, 1).toDouble();
    this.bannerShine = (bannerShine ?? this.bannerShine).clamp(0, 1).toDouble();
    this.bannerCorner = (bannerCorner ?? this.bannerCorner).clamp(16, 36).toDouble();
    this.bannerBlur = (bannerBlur ?? this.bannerBlur).clamp(0, 30).toDouble();
    this.bannerOpacity = (bannerOpacity ?? this.bannerOpacity).clamp(.78, 1).toDouble();
    this.swipeLeftRead = swipeLeftRead ?? this.swipeLeftRead;
    this.swipeRightRead = swipeRightRead ?? this.swipeRightRead;
    this.bannerTop = bannerTop ?? this.bannerTop;
    this.bannerSeconds = (bannerSeconds ?? this.bannerSeconds).clamp(2, 15).toInt();
    this.bannerCompact = false;
    this.bannerMaxWidth = (bannerMaxWidth ?? this.bannerMaxWidth).clamp(280, 520).toDouble();
    this.bannerBubbles = bannerBubbles ?? this.bannerBubbles;
    this.bannerSourceColors = bannerSourceColors ?? this.bannerSourceColors;
    if (bannerSenderTints != null) this.bannerSenderTints = Map.of(bannerSenderTints);
    this.notifyGlassAvatar = notifyGlassAvatar ?? this.notifyGlassAvatar;
    this.notifyAvatarShape = (notifyAvatarShape ?? this.notifyAvatarShape).clamp(0, 1).toInt();
    this.notifyBubbles = false;
    this.notifyQuickReply = notifyQuickReply ?? this.notifyQuickReply;
    this.notifyOtpCopy = notifyOtpCopy ?? this.notifyOtpCopy;
    this.bannerActionSize = bannerActionSize ?? this.bannerActionSize;
    this.bannerActionIcons = bannerActionIcons ?? this.bannerActionIcons;
    this.bannerActionCode = bannerActionCode ?? this.bannerActionCode;
    this.notifyOpen = notifyOpen ?? this.notifyOpen;
    this.notifyDismiss = notifyDismiss ?? this.notifyDismiss;
    this.notifyMarkRead = notifyMarkRead ?? this.notifyMarkRead;
    this.notifyCall = notifyCall ?? this.notifyCall;
    if (quickReplies != null) this.quickReplies = cleanReplies(quickReplies);
    notifyListeners();
    await _saveNotify(await SharedPreferences.getInstance());
  }

  /// Trimmed, single-line, unique, at most five answers of up to 60 characters.
  static List<String> cleanReplies(Iterable<String> items) {
    final seen = <String>{};
    return [
      for (final r in items.map((e) => e.replaceAll('\n', ' ').trim()))
        if (r.isNotEmpty && r.length <= 60 && seen.add(r)) r,
    ].take(5).toList();
  }

  Future<void> _saveNotify(SharedPreferences p) async {
    final values = {...notifyJson(), 'notifyQuickReplies': quickReplies.join('\n'),
      'notifyAccent': bannerColor.toARGB32()}..remove('quickReplies');
    final writes = <Future<bool>>[];
    for (final entry in values.entries) {
      final key = entry.key;
      final value = entry.value;
      if (p.get(key) == value) continue;
      if (value is bool) writes.add(p.setBool(key, value));
      if (value is int) writes.add(p.setInt(key, value));
      if (value is double) writes.add(p.setDouble(key, value));
      if (value is String) writes.add(p.setString(key, value));
    }
    await Future.wait(writes);
  }

  Map<String, Object> notifyJson() => {
    'notifyInApp': notifyInApp, 'bannerStyle': bannerStyle.index, 'bannerTint': bannerTint,
    'bannerHue': bannerHue, 'bannerEdge': bannerEdge, 'bannerShine': bannerShine, 'bannerCorner': bannerCorner,
    'bannerBlur': bannerBlur, 'bannerOpacity': bannerOpacity, 'bannerTop': bannerTop, 'swipeRightRead': swipeRightRead, 'swipeLeftRead': swipeLeftRead,
    'bannerSeconds': bannerSeconds, 'bannerCompact': bannerCompact,
    'bannerMaxWidth': bannerMaxWidth, 'bannerBubbles': bannerBubbles, 'bannerSourceColors': bannerSourceColors,
    'bannerSenderTints': jsonEncode(bannerSenderTints), 'notifyGlassAvatar': notifyGlassAvatar,
    'notifyAvatarShape': notifyAvatarShape, 'notifyBubbles': notifyBubbles,
    'notifyQuickReply': notifyQuickReply, 'notifyOtpCopy': notifyOtpCopy, 'quickReplies': quickReplies,
    'bannerActionSize': bannerActionSize.index, 'bannerActionIcons': bannerActionIcons,
    'bannerActionCode': bannerActionCode, 'notifyOpen': notifyOpen, 'notifyDismiss': notifyDismiss,
    'notifyMarkRead': notifyMarkRead, 'notifyCall': notifyCall,
  };

  Future<void> resetNotificationStyle() => _restoreNotify(AppSettings().notifyJson());

  Future<void> _restoreNotify(Map<String, dynamic> j) async {
    bool? b(String k) => j[k] is bool ? j[k] as bool : null;
    int? i(String k) => j[k] is num ? (j[k] as num).toInt() : null;
    double? d(String k) => j[k] is num ? (j[k] as num).toDouble() : null;
    final style = i('bannerStyle');
    final replies = j['quickReplies'];
    await updateNotify(
      notifyInApp: b('notifyInApp'),
      bannerStyle: style == null ? null : BannerStyle.values[style.clamp(0, BannerStyle.values.length - 1).toInt()],
      bannerTint: i('bannerTint'), bannerHue: d('bannerHue'), bannerBlur: d('bannerBlur'),
      bannerEdge: d('bannerEdge'), bannerShine: d('bannerShine'), bannerCorner: d('bannerCorner'), bannerOpacity: d('bannerOpacity'),
      bannerTop: b('bannerTop'), swipeRightRead: b('swipeRightRead'), swipeLeftRead: b('swipeLeftRead'), bannerSeconds: i('bannerSeconds'),
      bannerCompact: b('bannerCompact'), bannerMaxWidth: d('bannerMaxWidth'),
      bannerBubbles: b('bannerBubbles'), bannerSourceColors: b('bannerSourceColors'),
      bannerSenderTints: j.containsKey('bannerSenderTints') ? _senderTints(j['bannerSenderTints']) : null,
      notifyGlassAvatar: b('notifyGlassAvatar'), notifyAvatarShape: i('notifyAvatarShape'),
      notifyBubbles: b('notifyBubbles'), notifyQuickReply: b('notifyQuickReply'), notifyOtpCopy: b('notifyOtpCopy'),
      bannerActionSize: i('bannerActionSize') == null ? null : BannerActionSize.fromIndex(i('bannerActionSize')!),
      bannerActionIcons: b('bannerActionIcons'), bannerActionCode: b('bannerActionCode'),
      notifyOpen: b('notifyOpen'), notifyDismiss: b('notifyDismiss'),
      notifyMarkRead: b('notifyMarkRead'), notifyCall: b('notifyCall'),
      quickReplies: replies is List ? [for (final r in replies) if (r is String) r] : null,
    );
  }

  /// Text actually sent: the user's message plus the optional signature.
  String withSignature(String text) {
    final t = text.trim();
    if (!signatureEnabled || signature.isEmpty || t.endsWith(signature)) return t;
    return '$t\n$signature';
  }

  /// Settings backup as JSON (no messages, contacts or secrets).
  Map<String, Object> toJson() => {
    'palette': palette, 'theme': mode.index, 'scale': scale, 'fontChoice': fontChoice,
    'privatePreview': hidePreview, 'notifyPreview': notifyPreview, 'notifyIncoming': notifyIncoming,
    'notifySent': notifySent, 'sentFeedback': sentFeedback.index, 'sendDelayEnabled': sendDelayEnabled,
    'sendDelaySeconds': sendDelaySeconds, 'enterToSend': enterToSend, 'signatureEnabled': signatureEnabled,
    'signature': signature, 'smartReplies': smartReplies, 'replyTone': replyTone, 'recipientCapacity': recipientCapacity, 'swipeTabs': swipeTabs, 'swipeRows': swipeRows,
     'reduceEffects': reduceEffects, 'chatStyle': chatStyle.index,
    'bubbleText': bubbleText, 'quietHours': quietHours, 'quietStart': quietStart, 'quietEnd': quietEnd,
    'sendQuiet': sendQuiet, 'sendQuietStart': sendQuietStart, 'sendQuietEnd': sendQuietEnd,
    'smsPrice': smsPrice, 'simpleMode': simpleMode,
    ...notifyJson(),
  };

  /// Restores a backup made by [toJson]; unknown or malformed values are ignored.
  Future<void> restore(Map<String, dynamic> j) async {
    T? v<T>(String k) => j[k] is T ? j[k] as T : null;
    int? i(String k) => (j[k] is num) ? (j[k] as num).toInt() : null;
    double? d(String k) => (j[k] is num) ? (j[k] as num).toDouble() : null;
    await update(
      palette: i('palette')?.clamp(0, palettes.length - 1).toInt(),
      mode: i('theme') == null ? null : ThemeMode.values[i('theme')!.clamp(0, 2).toInt()],
      scale: d('scale')?.clamp(1.0, 1.5).toDouble(),
      fontChoice: i('fontChoice')?.clamp(0, 2).toInt(),
      hidePreview: v<bool>('privatePreview'), notifyPreview: v<bool>('notifyPreview'),
      notifyIncoming: v<bool>('notifyIncoming'), notifySent: v<bool>('notifySent'),
      sentFeedback: i('sentFeedback') == null ? null
          : SentFeedback.values[i('sentFeedback')!.clamp(0, SentFeedback.values.length - 1).toInt()],
      sendDelayEnabled: v<bool>('sendDelayEnabled'), sendDelaySeconds: i('sendDelaySeconds'),
      enterToSend: v<bool>('enterToSend'), signatureEnabled: v<bool>('signatureEnabled'),
      signature: v<String>('signature'), smartReplies: v<bool>('smartReplies'), replyTone: v<int>('replyTone'),
       recipientCapacity: i('recipientCapacity'), swipeTabs: v<bool>('swipeTabs'), swipeRows: v<bool>('swipeRows'),
       reduceEffects: v<bool>('reduceEffects'),
      chatStyle: i('chatStyle') == null ? null
          : ChatStyle.values[i('chatStyle')!.clamp(0, ChatStyle.values.length - 1).toInt()],
      bubbleText: d('bubbleText')?.clamp(13, 20).toDouble(),
      quietHours: v<bool>('quietHours'), quietStart: i('quietStart')?.clamp(0, 1439).toInt(),
      quietEnd: i('quietEnd')?.clamp(0, 1439).toInt(),
      sendQuiet: v<bool>('sendQuiet'), sendQuietStart: i('sendQuietStart'), sendQuietEnd: i('sendQuietEnd'),
      smsPrice: d('smsPrice'), simpleMode: v<bool>('simpleMode'),
    );
    await _restoreNotify(j);
  }

  String exportText() => const JsonEncoder.withIndent('  ').convert({'payamyar_settings': 1, ...toJson()});
}
