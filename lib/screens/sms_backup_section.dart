import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../app_store.dart';
import '../finance_logic.dart';
import '../jalali.dart';

/// Encrypted SMS backup. The file is written, read and encrypted by SmsBackupChannel.kt.
class SmsBackupSection extends StatefulWidget {
  final AppStore store;
  const SmsBackupSection({super.key, required this.store});
  @override
  State<SmsBackupSection> createState() => _SmsBackupSectionState();
}

class _SmsBackupSectionState extends State<SmsBackupSection> {
  static const _channel = MethodChannel('ir.honarmardomi.payamyar/sms_backup');
  bool busy = false;
  int progress = 0;
  String? result;

  @override
  void initState() {
    super.initState();
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'progress' && mounted) setState(() => progress = (call.arguments as num).toInt());
    });
  }

  @override
  void dispose() {
    _channel.setMethodCallHandler(null);
    super.dispose();
  }

  Future<void> _run(bool create) async {
    if (!widget.store.android || !widget.store.isDefault) {
      setState(() => result = 'برای این کار، پیام‌یار باید پیام‌رسان پیش‌فرض باشد.');
      return;
    }
    final password = await showDialog<String>(context: context, barrierDismissible: false,
      builder: (_) => BackupPasswordDialog(create: create));
    if (password == null || !mounted) return;
    setState(() { busy = true; progress = 0; result = null; });
    String? text;
    try {
      final now = DateTime.now();
      final j = Jalali.fromGregorian(now.year, now.month, now.day);
      final done = await _channel.invokeMapMethod<String, int>(create ? 'create' : 'restore',
        {'password': password, 'name': 'PayamYar-SMS-${j[0]}-${j[1]}-${j[2]}.pysms'});
      if (done != null) {
        final count = Jalali.digits(done['count'] ?? 0), added = Jalali.digits(done['added'] ?? 0);
        text = create ? 'پشتیبان $count پیامک ساخته و بررسی شد.'
            : '$added پیامک از $count پیامک اضافه شد؛ پیام‌های تکراری دوباره ثبت نشدند.'
                '${(done['failed'] ?? 0) > 0 ? ' ${Jalali.digits(done['failed']!)} پیامک را گوشی نپذیرفت؛ دوباره بازیابی کنید.' : ''}';
        if (!create) await widget.store.loadAll();
      }
    } on PlatformException catch (e) {
      text = e.message ?? 'انجام نشد.';
      if (!create) await widget.store.loadAll();
    } catch (_) {
      text = 'انجام نشد؛ دوباره تلاش کنید.';
    }
    if (mounted) setState(() { busy = false; result = text; });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(child: Padding(padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('پشتیبان رمزدار پیامک‌ها', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
        const SizedBox(height: 6),
        const Text('همهٔ پیامک‌ها در یک فایل رمزدار ذخیره می‌شوند. در گوشی جدید، همان فایل و رمز را وارد کنید. '
          'اگر رمز را فراموش کنید، هیچ‌کس نمی‌تواند فایل را باز کند.', style: TextStyle(fontSize: 12.5, height: 1.8)),
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 8, children: [
          FilledButton.icon(onPressed: busy ? null : () => _run(true),
            icon: const Icon(Icons.lock_outline_rounded), label: const Text('ساخت پشتیبان')),
          OutlinedButton.icon(onPressed: busy ? null : () => _run(false),
            icon: const Icon(Icons.settings_backup_restore_rounded), label: const Text('بازیابی پیامک‌ها')),
        ]),
        if (busy) ...[
          const SizedBox(height: 12),
          const LinearProgressIndicator(),
          const SizedBox(height: 6),
          Text(progress == 0 ? 'در حال آماده‌سازی…' : '${Jalali.digits(progress)} پیامک؛ برنامه را نبندید.'),
        ],
        if (result != null) Padding(padding: const EdgeInsets.only(top: 10),
          child: Text(result!, style: TextStyle(fontWeight: FontWeight.w700, color: scheme.primary))),
      ])));
  }
}

class BackupPasswordDialog extends StatefulWidget {
  final bool create;
  const BackupPasswordDialog({super.key, required this.create});
  @override
  State<BackupPasswordDialog> createState() => _BackupPasswordDialogState();
}

class _BackupPasswordDialogState extends State<BackupPasswordDialog> {
  final first = TextEditingController();
  final second = TextEditingController();
  String? problem;

  @override
  void dispose() {
    first.dispose();
    second.dispose();
    super.dispose();
  }

  void _done() {
    // Persian and Latin keyboards must give the same password.
    final password = FinanceLogic.digits(first.text);
    final error = password.length < 8 ? 'رمز باید دست‌کم ۸ نویسه باشد.'
        : widget.create && password != FinanceLogic.digits(second.text) ? 'دو رمز یکسان نیستند.' : null;
    if (error != null) {
      setState(() => problem = error);
    } else {
      Navigator.pop(context, password);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.create ? 'رمز فایل پشتیبان' : 'رمز همان پشتیبان'),
    content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
      TextField(controller: first, obscureText: true, autocorrect: false, enableSuggestions: false, autofocus: true,
        textDirection: TextDirection.ltr,
        decoration: InputDecoration(labelText: 'رمز (دست‌کم ۸ نویسه)', errorText: problem)),
      if (widget.create) ...[
        const SizedBox(height: 10),
        TextField(controller: second, obscureText: true, autocorrect: false, enableSuggestions: false,
          textDirection: TextDirection.ltr, decoration: const InputDecoration(labelText: 'تکرار رمز')),
      ],
    ])),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('انصراف')),
      FilledButton(onPressed: _done, child: const Text('ادامه')),
    ],
  );
}
