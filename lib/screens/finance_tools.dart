import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import '../app_store.dart';
import '../bank_template.dart';
import '../bill_logic.dart';
import '../budget_logic.dart';
import '../finance_alerts.dart';
import '../finance_logic.dart';
import '../jalali.dart';
import '../report_logic.dart';
import '../sms_bridge.dart';
import '../support_service.dart';

/// Shows the masked sample first; nothing leaves the phone before the user presses send.
Future<void> reportBankSample(BuildContext context, AppStore store,
    {required String bank, required String sender, required String body, bool unread = false}) =>
  showDialog<void>(context: context, builder: (_) => _BankSampleDialog(
    store: store, bank: bank, sender: sender, sample: BankTemplate.redact(body), unread: unread));

class _BankSampleDialog extends StatefulWidget {
  final AppStore store;
  final String bank;
  final String sender;
  final String sample;
  final bool unread;
  const _BankSampleDialog({required this.store, required this.bank, required this.sender,
    required this.sample, required this.unread});
  @override
  State<_BankSampleDialog> createState() => _BankSampleDialogState();
}

class _BankSampleDialogState extends State<_BankSampleDialog> {
  bool sending = false;
  String? problem;

  Future<void> _send() async {
    setState(() { sending = true; problem = null; });
    try {
      final info = await PackageInfo.fromPlatform();
      await SupportService.create(category: 'bug', subject: 'قالب پیامک ${widget.bank}',
        body: '${widget.unread ? 'موجودی این قالب خوانده نشد.' : 'موجودی این قالب اشتباه خوانده شد.'}\n'
            'بانک: ${widget.bank}\nفرستنده: ${widget.sender}\nنمونه بدون ارقام واقعی:\n${widget.sample}',
        version: info.version);
      if (!mounted) return;
      Navigator.pop(context);
      widget.store.onNotice?.call('نمونه ثبت شد؛ پاسخ را در «پشتیبانی و پیگیری پاسخ‌ها» ببینید.');
    } catch (_) {
      if (mounted) setState(() { sending = false; problem = 'ارسال نشد؛ اینترنت را بررسی و دوباره تلاش کنید.'; });
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      title: Text(widget.unread ? 'موجودی خوانده نشد' : 'این موجودی اشتباه است'),
      content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('فقط متن زیر برای پشتیبانی فرستاده می‌شود تا قالب این بانک اصلاح شود. '
            'همهٔ رقم‌ها ۹ شده‌اند و نام‌ها و واژه‌های غیربانکی حذف شده‌اند.'),
          const SizedBox(height: 12),
          Container(width: double.infinity, padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: scheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(12)),
            child: Text(widget.sample)),
          const SizedBox(height: 6),
          Text('فرستنده: \u2066${widget.sender}\u2069', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
          if (problem != null) Padding(padding: const EdgeInsets.only(top: 8),
            child: Text(problem!, style: TextStyle(color: scheme.error))),
        ])),
      actions: [
        TextButton(onPressed: sending ? null : () => Navigator.pop(context), child: const Text('انصراف')),
        FilledButton(onPressed: sending ? null : _send, child: Text(sending ? 'در حال ارسال…' : 'ارسال نمونه')),
      ],
    );
  }
}

class _ToolCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final Widget? trailing;
  final List<Widget> children;
  const _ToolCard({required this.icon, required this.title, required this.children, this.trailing});
  @override
  Widget build(BuildContext context) => Card(child: Padding(padding: const EdgeInsets.all(16),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Icon(icon, color: Theme.of(context).colorScheme.primary, size: 21),
        const SizedBox(width: 8),
        Expanded(child: Text(title, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800))),
        if (trailing != null) trailing!,
      ]),
      const SizedBox(height: 8),
      ...children,
    ])));
}

class BudgetCard extends StatefulWidget {
  final ReportResult report;
  final String Function(int) money;
  const BudgetCard({super.key, required this.report, required this.money});
  @override
  State<BudgetCard> createState() => _BudgetCardState();
}

class _BudgetCardState extends State<BudgetCard> {
  int limit = 0;
  // The page rebuilds often; the comparison runs once per report.
  ReportResult? _checked;
  List<FinanceEntry> unusual = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final saved = await FinanceAlerts.budget();
    if (mounted && saved != limit) setState(() => limit = saved);
  }

  Future<void> _edit() async {
    var typed = '';
    final value = await showDialog<int>(context: context, builder: (dialog) => AlertDialog(
      title: const Text('بودجهٔ ماهانه'),
      content: TextField(autofocus: true, keyboardType: TextInputType.number, onChanged: (v) => typed = v,
        decoration: const InputDecoration(labelText: 'سقف خرج در هر ماه شمسی', suffixText: 'تومان')),
      actions: [
        if (limit > 0) TextButton(onPressed: () => Navigator.pop(dialog, 0), child: const Text('حذف بودجه')),
        TextButton(onPressed: () => Navigator.pop(dialog), child: const Text('انصراف')),
        FilledButton(onPressed: () {
          final n = int.tryParse(FinanceLogic.digits(typed).replaceAll(RegExp(r'\D'), '')) ?? 0;
          if (n > 0 && n <= 1000000000000) Navigator.pop(dialog, n);
        }, child: const Text('ذخیره')),
      ],
    ));
    if (value == null) return;
    await FinanceAlerts.setBudget(value);
    if (mounted) setState(() => limit = value);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final now = widget.report.builtAt ?? DateTime.now();
    final spent = widget.report.months.isEmpty ? 0 : widget.report.months.last.withdrawals;
    final s = BudgetLogic.status(limit, spent, now);
    if (!identical(_checked, widget.report)) {
      _checked = widget.report;
      unusual = BudgetLogic.unusual(widget.report.periods[ReportPeriod.quarter]?.transactions ?? const [], now);
    }
    final tone = s.level == 100 ? scheme.error : s.level == 80 ? const Color(0xFFB26A00) : scheme.primary;
    final projected = s.projected;
    return _ToolCard(icon: Icons.savings_outlined, title: 'بودجهٔ این ماه',
      trailing: TextButton(onPressed: _edit, child: Text(limit > 0 ? 'تغییر' : 'تعیین بودجه')),
      children: [
        if (limit <= 0)
          Text('سقف خرج ماهانه را تعیین کنید تا با رسیدن به ۸۰٪ و ۱۰۰٪ هشدار بگیرید. خرج این ماه: ${widget.money(spent)}',
            style: TextStyle(fontSize: 12.5, height: 1.7, color: scheme.onSurfaceVariant))
        else ...[
          ClipRRect(borderRadius: BorderRadius.circular(6), child: LinearProgressIndicator(
            value: s.ratio.clamp(0, 1).toDouble(), minHeight: 10, color: tone,
            backgroundColor: scheme.surfaceContainerHighest)),
          const SizedBox(height: 8),
          Text('${Jalali.digits((s.ratio * 100).round())}٪ خرج شده: ${widget.money(spent)} از ${widget.money(limit)}',
            style: TextStyle(fontWeight: FontWeight.w700, color: tone)),
          Text(s.remaining >= 0
              ? 'مانده: ${widget.money(s.remaining)} برای ${Jalali.digits(s.daysLeft)} روز'
              : 'بیش از بودجه: ${widget.money(-s.remaining)}',
            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
          if (s.remaining > 0 && projected != null && projected > limit)
            Text('با این روند تا پایان ماه از بودجه می‌گذرید.', style: TextStyle(fontSize: 12, color: scheme.error)),
        ],
        for (final e in unusual.take(3))
          Padding(padding: const EdgeInsets.only(top: 10), child: Row(children: [
            Icon(Icons.warning_amber_rounded, size: 19, color: scheme.error),
            const SizedBox(width: 8),
            Expanded(child: Text('خرج غیرعادی: ${widget.money(e.amountTomans)} از ${e.bank} (${Jalali.short(e.date)})',
              style: const TextStyle(fontSize: 12.5))),
          ])),
      ]);
  }
}

class BillsCard extends StatefulWidget {
  final AppStore store;
  final List<Bill> bills;
  final String Function(int) money;
  const BillsCard({super.key, required this.store, required this.bills, required this.money});
  @override
  State<BillsCard> createState() => _BillsCardState();
}

class _BillsCardState extends State<BillsCard> {
  Set<String> done = {};
  bool remind = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final saved = await FinanceAlerts.doneBills();
    final on = await FinanceAlerts.remind();
    if (mounted) setState(() { done = saved; remind = on; });
  }

  Future<void> _calendar(Bill b) async {
    try {
      await SmsBridge.calendarDraft(b.title, b.due.add(const Duration(hours: 9)));
    } catch (_) {
      widget.store.onNotice?.call('تقویم در دسترس نیست.');
    }
  }

  String _when(int days) => switch (days) {
    0 => 'امروز', 1 => 'فردا', < 0 => '${Jalali.digits(-days)} روز گذشته', _ => '${Jalali.digits(days)} روز دیگر',
  };

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final now = DateTime.now();
    return _ToolCard(icon: Icons.event_note_rounded, title: 'قسط‌ها و قبض‌ها', children: [
      SwitchListTile(contentPadding: EdgeInsets.zero, dense: true, value: remind,
        title: const Text('یادآوری یک روز قبل و روز سررسید'),
        subtitle: const Text('ساعت ۹ صبح، حتی وقتی برنامه بسته است'),
        onChanged: (v) {
          setState(() => remind = v);
          FinanceAlerts.setRemind(v, widget.bills);
        }),
      if (widget.bills.isEmpty)
        Text('پیامکی با تاریخ سررسید پیدا نشد.', style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant)),
      for (final b in widget.bills.take(12))
        ListTile(contentPadding: EdgeInsets.zero, dense: true,
          leading: Tooltip(message: 'پرداخت شد', child: Checkbox(value: done.contains(b.id), onChanged: (v) {
            final paid = v == true;
            setState(() => done = paid ? {...done, b.id} : ({...done}..remove(b.id)));
            FinanceAlerts.setDone(b, paid, widget.bills);
          })),
          title: Text(b.title, style: TextStyle(fontWeight: FontWeight.w700,
            decoration: done.contains(b.id) ? TextDecoration.lineThrough : null)),
          subtitle: Text('${Jalali.dayHeader(b.due, now: now)} • ${_when(b.daysLeft(now))}'
              '${b.amountTomans == null ? '' : '\n${widget.money(b.amountTomans!)}'}',
            style: TextStyle(color: !done.contains(b.id) && b.daysLeft(now) <= 1 ? scheme.error : null)),
          trailing: IconButton(tooltip: 'افزودن به تقویم', icon: const Icon(Icons.edit_calendar_outlined),
            onPressed: () => _calendar(b))),
    ]);
  }
}
