import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PlatformException;
import '../sms_bridge.dart';
import '../jalali.dart';

/// Small on-device-only view of the durable, carrier-aware SMS queue.
/// A queued SMS must not be described as delivered.
class BulkQueueNotice extends StatefulWidget {
  const BulkQueueNotice({super.key});

  @override
  State<BulkQueueNotice> createState() => _BulkQueueNoticeState();
}

class _BulkQueueNoticeState extends State<BulkQueueNotice> {
  Timer? _poll;
  bool _loading = false;
  bool _acting = false;
  int _etaMs = 0;
  int _queued = 0;
  bool _waiting = false;
  bool _paused = false;
  String _reason = '';
  int _issues = 0;
  int _accepted = 0;
  int _unconfirmed = 0;

  @override
  void initState() {
    super.initState();
    _refresh();
    _poll = Timer.periodic(const Duration(seconds: 3), (_) => _refresh());
  }

  Future<void> _refresh() async {
    if (!SmsBridge.supported || _loading) return;
    _loading = true;
    try {
      final state = await SmsBridge.bulkState();
      if (!mounted) return;
      setState(() {
        _queued = (state['queued'] as num?)?.toInt() ?? 0;
        _etaMs = (state['etaMs'] as num?)?.toInt() ?? 0;
        _waiting = state['waiting'] == true;
        _paused = state['paused'] == true;
        _reason = state['reason']?.toString() ?? '';
        _issues = (state['issues'] as num?)?.toInt() ?? 0;
        _accepted = (state['accepted'] as num?)?.toInt() ?? 0;
        _unconfirmed = (state['unconfirmed'] as num?)?.toInt() ?? 0;
      });
    } catch (_) {
      // Failure to read diagnostics cannot block sending or navigation.
    } finally {
      _loading = false;
    }
  }

  /// Runs one queue command; the buttons stay disabled until the state is read again.
  Future<void> _act(Future<Object?> Function() command, String done) async {
    if (_acting) return;
    setState(() => _acting = true);
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      await command();
      messenger?.showSnackBar(SnackBar(content: Text(done)));
    } on PlatformException catch (e) {
      messenger?.showSnackBar(SnackBar(
        content: Text(e.message ?? 'انجام نشد؛ مجوزها و سیم‌کارت را بررسی کنید.')));
    } catch (_) {
      messenger?.showSnackBar(const SnackBar(content: Text('انجام نشد؛ دوباره تلاش کنید.')));
    } finally {
      await _refresh();
      if (mounted) setState(() => _acting = false);
    }
  }

  Future<void> _cancel() async {
    final approved = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('لغو پیام‌های باقی‌مانده؟'),
        content: Text('${Jalali.digits(_queued)} پیامی که هنوز نوبتشان نشده ارسال نمی‌شوند. '
          'پیام‌های ارسال‌شده برنمی‌گردند.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false),
            child: const Text('بازگشت')),
          FilledButton(onPressed: () => Navigator.pop(dialog, true),
            style: FilledButton.styleFrom(minimumSize: const Size(0, 48),
              backgroundColor: Theme.of(dialog).colorScheme.error,
              foregroundColor: Theme.of(dialog).colorScheme.onError),
            child: const Text('لغو باقی‌مانده')),
        ],
      ),
    );
    if (approved == true && mounted) await _act(SmsBridge.cancelBulk, 'پیام‌های باقی‌مانده لغو شدند.');
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final finished = _queued == 0 && !_waiting;
    if (finished && _accepted + _issues == 0) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    String n(int value) => Jalali.digits(value);
    final done = _accepted + _issues;
    final total = done + _queued + (_waiting ? 1 : 0);
    final minutes = (_etaMs / 60000).ceil();
    final failed = _issues - _unconfirmed;
    final status = finished
        ? 'آخرین ارسال گروهی تمام شد: ${n(_accepted)} پیام را شبکه پذیرفت.'
        : _paused
            ? 'ارسال متوقف است؛ ${n(_queued)} پیام در صف مانده.'
            : _reason.isNotEmpty
                ? '$_reason ${n(_queued)} پیام در صف محفوظ است و هر یک دقیقه دوباره بررسی می‌شود.'
                : 'در حال ارسال: ${n(done)} از ${n(total)}'
                  '${_queued > 0 ? ' • حدود ${n(minutes)} دقیقه مانده' : ''}';
    final warning = _issues > 0
        ? '${n(failed)} ناموفق و ${n(_unconfirmed)} بدون پاسخ شبکه؛ این پیام‌ها خودکار تکرار نمی‌شوند.'
        : null;
    final alert = _paused || _reason.isNotEmpty;
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: alert ? colors.errorContainer.withValues(alpha: .6)
          : colors.primaryContainer.withValues(alpha: .45),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: alert ? colors.error.withValues(alpha: .3)
          : colors.primary.withValues(alpha: .2)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        Row(children: [
          Icon(finished ? Icons.task_alt_rounded : alert ? Icons.pause_circle_outline_rounded
              : Icons.schedule_send_rounded,
            color: alert ? colors.error : colors.primary),
          const SizedBox(width: 9),
          Expanded(child: Text(status, style: theme.textTheme.bodySmall,
            maxLines: 3, overflow: TextOverflow.ellipsis)),
        ]),
        if (!finished) Padding(
          padding: const EdgeInsets.only(top: 8),
          child: ClipRRect(borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(value: total == 0 ? null : done / total, minHeight: 6)),
        ),
        if (warning != null) Padding(padding: const EdgeInsets.only(top: 5),
          child: Text(warning, style: theme.textTheme.labelSmall?.copyWith(color: colors.error),
            maxLines: 2, overflow: TextOverflow.ellipsis)),
        if (_queued > 0) Wrap(alignment: WrapAlignment.end, children: [
          if (alert)
            TextButton.icon(
              onPressed: _acting ? null : () => _act(SmsBridge.resumeBulk, 'ارسال از سر گرفته شد.'),
              icon: const Icon(Icons.play_arrow_rounded, size: 18), label: const Text('ادامه ارسال'))
          else
            TextButton.icon(
              onPressed: _acting ? null : () => _act(SmsBridge.pauseBulk, 'ارسال پس از پیام فعلی متوقف می‌شود.'),
              icon: const Icon(Icons.pause_rounded, size: 18), label: const Text('توقف موقت')),
          TextButton.icon(
            onPressed: _acting ? null : _cancel,
            icon: const Icon(Icons.close_rounded, size: 18), label: const Text('لغو باقی‌مانده')),
        ]),
      ]),
    );
  }
}
