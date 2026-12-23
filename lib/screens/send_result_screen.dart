import 'package:flutter/material.dart';
import '../app_store.dart';
import '../contacts/contacts_data.dart' show ContactsBridge;
import '../group_send_report.dart';
import '../jalali.dart';
import '../send_plan.dart';
import '../sms_bridge.dart';
import '../sms_groups.dart';
import 'conversation_screen.dart';
import 'group_conversation_screen.dart';

String _stamp(DateTime d) {
  final j = Jalali.fromGregorian(d.year, d.month, d.day);
  String two(int n) => n.toString().padLeft(2, '0');
  return '${j[0]}/${two(j[1])}/${two(j[2])} ${two(d.hour)}:${two(d.minute)}';
}

/// Result of one broadcast for every recipient, with an Excel file of the same list.
class SendResultScreen extends StatefulWidget {
  final AppStore store;
  final GroupSendSummary summary;
  const SendResultScreen({super.key, required this.store, required this.summary});
  @override
  State<SendResultScreen> createState() => _SendResultScreenState();
}

class _SendResultScreenState extends State<SendResultScreen> {
  AppStore get store => widget.store;
  late GroupSendSummary summary = widget.summary;
  late int _revision = store.revision;
  Map<int, String> reasons = const {};
  int filter = 0;
  bool exporting = false;

  @override
  void initState() {
    super.initState();
    _loadReasons();
  }

  Future<void> _loadReasons() async {
    try {
      final found = await SmsBridge.failureReasons();
      if (mounted) setState(() => reasons = found);
    } catch (_) {
      // The list then says that the exact reason is not known.
    }
  }

  List<SendResult> _results() {
    if (_revision != store.revision) {
      _revision = store.revision;
      for (final s in GroupSendSummary.build(store.smsGroups.groups, store.smsGroups.batches, store.messages, limit: 80)) {
        if (s.batch.id == summary.batch.id) summary = s;
      }
    }
    return summary.results(reasons: reasons,
      queued: {for (final p in store.pendingSends) if (p.bulk) SmsGroupStore.normalize(p.to)});
  }

  Future<void> _export() async {
    setState(() => exporting = true);
    String note;
    try {
      final rows = sendResultRows(_results(), nameOf: store.displayName, when: _stamp);
      final name = 'نتیجه-${summary.group.name}-${_stamp(summary.date)}'.replaceAll(RegExp(r'[\\/:*?"<>|\s]+'), '-');
      final saved = await ContactsBridge.saveFile('$name.xlsx',
        'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet', await ContactsBridge.xlsxWrite(rows));
      note = saved ? 'فایل اکسل ذخیره شد.' : '';
    } catch (_) {
      note = 'ساخت فایل اکسل انجام نشد.';
    }
    if (!mounted) return;
    setState(() => exporting = false);
    if (note.isNotEmpty) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(note)));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: store, builder: (context, _) {
    final scheme = Theme.of(context).colorScheme;
    final all = _results();
    final ok = all.where((r) => r.outcome.isSuccess).length, bad = all.where((r) => r.outcome.isFailure).length;
    final shown = [for (final r in all) if (filter == 0 || (filter == 1 && r.outcome.isSuccess) ||
      (filter == 2 && r.outcome.isFailure) || (filter == 3 && !r.outcome.isSuccess && !r.outcome.isFailure)) r];
    final planned = summary.date.isAfter(DateTime.now());
    return Scaffold(
      appBar: AppBar(title: Text(summary.group.name), actions: [
        if (!summary.adhoc) IconButton(tooltip: 'گفتگوی گروه', icon: const Icon(Icons.groups_rounded),
          onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) => GroupConversationScreen(store: store, group: summary.group)))),
      ]),
      body: Column(children: [
        Padding(padding: const EdgeInsets.fromLTRB(16, 4, 16, 6), child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('${planned ? 'زمان‌بندی‌شده برای' : 'زمان ارسال:'} ${SendPlan.when(summary.date)}',
              style: TextStyle(color: scheme.onSurfaceVariant)),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 4, children: [
              for (final (i, label) in [
                'همه (${Jalali.digits(all.length)})', 'ارسال‌شده (${Jalali.digits(ok)})',
                'ناموفق (${Jalali.digits(bad)})', 'در صف یا نامشخص (${Jalali.digits(all.length - ok - bad)})',
              ].indexed)
                ChoiceChip(label: Text(label), selected: filter == i, onSelected: (_) => setState(() => filter = i)),
            ]),
          ])),
        const Divider(height: 1),
        Expanded(child: shown.isEmpty ? const Center(child: Text('موردی نیست.')) : ListView.builder(
          itemCount: shown.length,
          itemBuilder: (context, i) {
            final r = shown[i];
            final color = r.outcome.isFailure ? scheme.error : r.outcome.isSuccess ? const Color(0xFF2E9E6A) : scheme.outline;
            return ListTile(
              leading: Icon(r.outcome.isFailure ? Icons.error_outline_rounded : r.outcome.isSuccess
                ? Icons.check_circle_outline_rounded : Icons.schedule_rounded, color: color),
              title: Text(store.displayName(r.number), maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(r.reason.isEmpty ? r.outcome.title : '${r.outcome.title} — ${r.reason}'),
              onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => ConversationScreen(store: store, address: r.number))));
          })),
      ]),
      bottomNavigationBar: SafeArea(minimum: const EdgeInsets.fromLTRB(16, 6, 16, 10), child: FilledButton.icon(
        onPressed: exporting ? null : _export,
        icon: const Icon(Icons.table_view_rounded),
        label: Text(exporting ? 'در حال ساخت فایل…' : 'خروجی اکسل: چه کسی گرفت، چه کسی نه و چرا'))),
    );
  });
}
