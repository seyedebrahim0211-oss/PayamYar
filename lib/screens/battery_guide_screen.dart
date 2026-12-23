import 'package:flutter/material.dart';
import '../app_store.dart';
import '../battery_guide.dart';
import '../jalali.dart';
import '../sms_bridge.dart';

/// Step-by-step background settings for this phone's own maker.
class BatteryGuideScreen extends StatefulWidget {
  final AppStore store;
  const BatteryGuideScreen({super.key, required this.store});
  @override
  State<BatteryGuideScreen> createState() => _BatteryGuideScreenState();
}

class _BatteryGuideScreenState extends State<BatteryGuideScreen> {
  String family = '';
  String model = '';

  @override
  void initState() {
    super.initState();
    _detect();
  }

  Future<void> _detect() async {
    try {
      final info = await SmsBridge.deviceInfo();
      if (!mounted) return;
      setState(() {
        family = BatteryGuide.familyOf('${info['maker'] ?? ''}', '${info['brand'] ?? ''}');
        model = '${info['brand'] ?? ''} ${info['model'] ?? ''}'.trim();
      });
    } catch (_) {
      // The general guide stays on screen.
    }
  }

  Future<void> _open() async {
    String opened;
    try { opened = await SmsBridge.openBackgroundSettings(); } catch (_) { opened = ''; }
    if (!mounted || opened == 'maker') return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(opened == 'app'
        ? 'صفحهٔ اطلاعات برنامه باز شد؛ مرحله‌های بالا را در آن دنبال کنید.'
        : 'باز کردن تنظیمات ممکن نشد؛ مرحله‌ها را از تنظیمات گوشی دنبال کنید.')));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final guide = BatteryGuide.families[family]!;
    return Scaffold(
      appBar: AppBar(title: const Text('راهنمای باتری و پس‌زمینه')),
      body: ListenableBuilder(listenable: widget.store, builder: (context, _) => ListView(
        padding: EdgeInsets.fromLTRB(16, 4, 16, 24 + MediaQuery.paddingOf(context).bottom),
        children: [
          const Text('بعضی گوشی‌ها برای صرفه‌جویی در باتری، برنامه‌ها را وقتی صفحه خاموش است متوقف می‌کنند. '
            'آن وقت پیامک دیر می‌رسد و ارسال گروهی نیمه‌کاره می‌ماند.', style: TextStyle(height: 1.8)),
          const SizedBox(height: 12),
          Card(child: ListTile(
            leading: Icon(widget.store.access.battery ? Icons.check_circle_rounded : Icons.battery_alert_rounded,
              color: widget.store.access.battery ? Colors.green : scheme.error),
            title: const Text('گام اول: اجرا بدون محدودیت باتری', style: TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text(widget.store.access.battery ? 'فعال است' : 'فعال نیست'),
            trailing: widget.store.access.battery ? null : FilledButton.tonal(
              style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
              onPressed: SmsBridge.requestBatteryExemption, child: const Text('فعال‌سازی')))),
          const SizedBox(height: 12),
          Text('گام دوم: تنظیم ویژهٔ ${guide.title}',
            style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
          if (model.isNotEmpty) Text('گوشی شما: \u2066$model\u2069',
            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
          const SizedBox(height: 6),
          for (final (i, step) in guide.steps.indexed)
            Card(margin: const EdgeInsets.only(bottom: 8), child: ListTile(
              leading: CircleAvatar(radius: 15, child: Text(Jalali.digits(i + 1))),
              title: Text(step, style: const TextStyle(fontSize: 14, height: 1.7)))),
          FilledButton.icon(onPressed: _open, icon: const Icon(Icons.settings_rounded),
            label: const Text('باز کردن تنظیمات گوشی')),
          const SizedBox(height: 10),
          Text('نام گزینه‌ها در نسخه‌های مختلف کمی فرق می‌کند. پیام‌یار نمی‌تواند این گزینه‌ها را خودش روشن کند یا ببیند روشن هستند یا نه.',
            style: TextStyle(fontSize: 12, height: 1.7, color: scheme.onSurfaceVariant)),
          const SizedBox(height: 14),
          Wrap(spacing: 8, runSpacing: 4, children: [
            for (final e in BatteryGuide.families.entries)
              ChoiceChip(label: Text(e.value.title), selected: family == e.key,
                onSelected: (_) => setState(() => family = e.key)),
          ]),
        ])),
    );
  }
}
