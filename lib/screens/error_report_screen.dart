import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import '../app_store.dart';
import '../device_report.dart';
import '../error_log.dart';
import '../support_service.dart';
import 'support_inbox_screen.dart';

/// One tap sends the technical facts; the user first sees exactly what leaves the phone.
class ErrorReportScreen extends StatefulWidget {
  final AppStore store;
  const ErrorReportScreen({super.key, required this.store});
  @override
  State<ErrorReportScreen> createState() => _ErrorReportScreenState();
}

class _ErrorReportScreenState extends State<ErrorReportScreen> {
  final comment = TextEditingController();
  String? report;
  bool sending = false;

  @override
  void initState() {
    super.initState();
    DeviceReport.build(widget.store).then((text) {
      if (mounted) setState(() => report = text);
    });
  }

  @override
  void dispose() {
    comment.dispose();
    super.dispose();
  }

  String get _text => [
    'گزارش خطای پیام‌یار',
    if (comment.text.trim().isNotEmpty) 'توضیح کاربر: ${comment.text.trim()}',
    '—', report ?? '',
  ].join('\n');

  Future<void> _send() async {
    setState(() => sending = true);
    try {
      final info = await PackageInfo.fromPlatform();
      final id = await SupportService.create(category: 'bug',
        subject: 'گزارش خطا — نسخه ${info.version}', body: _text, version: info.version);
      await ErrorLog.clear();
      if (!mounted) return;
      Navigator.of(context).pushReplacement(MaterialPageRoute<void>(
        builder: (_) => SupportThreadScreen(ticketId: id)));
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('ارسال نشد؛ اینترنت را بررسی کنید یا متن را کپی کنید و بفرستید.')));
      }
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('ارسال گزارش خطا')),
      body: ListView(padding: EdgeInsets.fromLTRB(16, 4, 16, 24 + MediaQuery.paddingOf(context).bottom), children: [
        const Text('مدل گوشی، نسخهٔ برنامه و خطاهای فنی برای پشتیبانی هنر مردمی فرستاده می‌شود. '
          'متن پیامک‌ها، نام‌ها و شماره‌ها در آن نیست.', style: TextStyle(height: 1.8)),
        const SizedBox(height: 12),
        TextField(controller: comment, minLines: 2, maxLines: 4, maxLength: 500,
          decoration: const InputDecoration(labelText: 'چه اتفاقی افتاد؟ (اختیاری)', alignLabelWithHint: true)),
        const SizedBox(height: 6),
        FilledButton.icon(
          onPressed: report == null || sending ? null : _send,
          icon: const Icon(Icons.send_rounded),
          label: Text(sending ? 'در حال ارسال…' : 'ارسال گزارش خطا')),
        const SizedBox(height: 14),
        Text('آنچه فرستاده می‌شود', style: TextStyle(color: scheme.primary, fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        if (report == null) const Center(child: Padding(padding: EdgeInsets.all(20), child: CircularProgressIndicator()))
        else Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: scheme.surfaceContainerLow, borderRadius: BorderRadius.circular(14)),
          child: SelectableText(report!, style: const TextStyle(fontSize: 12.5, height: 1.8))),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: report == null ? null : () async {
            await Clipboard.setData(ClipboardData(text: _text));
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('متن گزارش کپی شد.')));
            }
          },
          icon: const Icon(Icons.copy_rounded), label: const Text('کپی متن گزارش')),
      ]),
    );
  }
}
