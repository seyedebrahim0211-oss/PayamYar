import 'package:package_info_plus/package_info_plus.dart';
import 'app_store.dart';
import 'error_log.dart';
import 'jalali.dart';
import 'sms_bridge.dart';

/// The technical text of an error report: phone, app version and errors.
/// Message text, names and phone numbers are never read here.
class DeviceReport {
  static const _exits = {
    'crash': 'خطای برنامه', 'native_crash': 'خطای داخلی', 'not_responding': 'پاسخ ندادن',
    'low_memory': 'کمبود حافظه', 'stopped_by_battery_manager': 'توقف به‌دست مدیریت باتری', 'start_failure': 'خطای شروع',
  };

  static Future<String> build(AppStore store) async {
    Future<T> safe<T>(Future<T> Function() read, T fallback) async {
      try { return await read(); } catch (_) { return fallback; }
    }
    final info = await safe<PackageInfo?>(PackageInfo.fromPlatform, null);
    final device = await safe(SmsBridge.deviceInfo, const <String, dynamic>{});
    final queue = await safe(SmsBridge.bulkState, const <String, dynamic>{});
    final reasons = await safe(SmsBridge.failureReasons, const <int, String>{});
    final errors = await safe(ErrorLog.recent, const <(DateTime, String)>[]);
    return compose(
      version: info == null ? '؟' : '${info.version} (${info.buildNumber})',
      device: device, queue: queue, reasons: reasons.values, errors: errors,
      state: {
        'پیام‌رسان پیش‌فرض': store.isDefault, 'اعلان‌ها': store.access.notifications,
        'بدون محدودیت باتری': store.access.battery, 'زمان‌بندی دقیق': store.access.exactAlarm,
        'ساعت سکوت ارسال': store.settings?.sendQuiet ?? false,
      });
  }

  static String compose({required String version, required Map<String, dynamic> device,
      required Map<String, dynamic> queue, required Iterable<String> reasons,
      required List<(DateTime, String)> errors, required Map<String, bool> state}) {
    String when(DateTime at) => '${Jalali.dayHeader(at)} ${Jalali.time(at)}';
    final counts = <String, int>{};
    for (final reason in reasons) {
      final text = scrub(reason);
      counts[text] = (counts[text] ?? 0) + 1;
    }
    final top = counts.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    final exits = [
      for (final row in (device['exits'] as List? ?? const []))
        if (int.tryParse('$row'.split('|').first) case final int at)
          '${when(DateTime.fromMillisecondsSinceEpoch(at))}: ${_exits['$row'.split('|').last] ?? 'نامشخص'}',
    ];
    final text = [
      'نسخهٔ پیام‌یار: $version',
      'گوشی: ${device['maker'] ?? '؟'} ${device['model'] ?? ''} • اندروید ${device['android'] ?? '؟'} (${device['sdk'] ?? '؟'})',
      for (final e in state.entries) '${e.key}: ${e.value ? 'بله' : 'خیر'}',
      'صف گروهی: در صف ${queue['queued'] ?? 0}، پذیرفته ${queue['accepted'] ?? 0}، مشکل‌دار ${queue['issues'] ?? 0}، '
        'بی‌پاسخ ${queue['unconfirmed'] ?? 0}، زمان‌بندی‌شده ${queue['scheduled'] ?? 0}'
        '${queue['paused'] == true ? '، متوقف' : ''}',
      if ('${queue['reason'] ?? ''}'.isNotEmpty) 'علت انتظار صف: ${scrub('${queue['reason']}')}',
      for (final e in top.take(4)) 'ارسال ناموفق (${e.value} بار): ${e.key}',
      if (exits.isNotEmpty) 'آخرین بسته‌شدن‌ها:',
      ...exits,
      if (errors.isNotEmpty) 'آخرین خطاهای فنی:',
      for (final (at, line) in errors.take(5)) '${when(at)}: $line',
      if (errors.isEmpty && exits.isEmpty && top.isEmpty) 'خطای فنی ثبت نشده است.',
    ].join('\n');
    return text.length > 1800 ? '${text.substring(0, 1800)}…' : text;
  }

  /// Error texts come from Android and could quote a number: any long digit run is masked.
  static String scrub(String text) =>
      text.replaceAll(RegExp(r'\+?[0-9۰-۹٠-٩][0-9۰-۹٠-٩ \-]{3,}[0-9۰-۹٠-٩]'), '•••');
}
