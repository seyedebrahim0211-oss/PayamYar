import 'package:flutter/material.dart';
import '../app_store.dart';
import '../message_logic.dart';
import '../sms_bridge.dart';

/// Failed SMS is a real provider row. Editing queues a NEW SMS; it never edits
/// an already attempted network message or silently deletes its audit trail.
Future<void> failedMessageActions(
  BuildContext context,
  AppStore store,
  MessageRecord message, {
  Future<void> Function(PendingSend, DateTime)? onRetried,
  Future<void> Function()? onDeleted,
}) async {
  if (!message.failedSendOrDelivery || message.id == null) return;
  final choice = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (sheet) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(
          leading: const Icon(Icons.report_gmailerrorred_rounded),
          title: Text(store.displayName(message.sender)),
          subtitle: Text(message.type == 5
              ? 'این پیام ارسال نشد.'
              : 'تحویل توسط شبکه ناموفق گزارش شده است؛ ممکن است مخاطب پیام را دریافت کرده باشد.'),
        ),
        ListTile(
          leading: const Icon(Icons.refresh_rounded),
          title: const Text('ارسال مجدد'),
          onTap: () => Navigator.pop(sheet, 'retry'),
        ),
        ListTile(
          leading: const Icon(Icons.edit_note_rounded),
          title: const Text('ویرایش و ارسال مجدد'),
          onTap: () => Navigator.pop(sheet, 'edit'),
        ),
        ListTile(
          leading: const Icon(Icons.delete_outline_rounded),
          title: const Text('پاک کردن'),
          onTap: () => Navigator.pop(sheet, 'delete'),
        ),
      ]),
    ),
  );
  if (choice == null || !context.mounted) return;

  if (choice == 'delete') {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('پیام ناموفق حذف شود؟'),
        content: const Text('فقط همین پیام از حافظهٔ پیامک گوشی پاک می‌شود. این کار برگشت‌پذیر نیست.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false),
              child: const Text('انصراف')),
          // Destructive action uses the error color.
          FilledButton(onPressed: () => Navigator.pop(dialog, true),
              style: FilledButton.styleFrom(backgroundColor: Theme.of(dialog).colorScheme.error,
                foregroundColor: Theme.of(dialog).colorScheme.onError),
              child: const Text('حذف')),
        ],
      ),
    );
    if (confirmed == true && await store.deleteMessages([message.id!])) {
      await onDeleted?.call();
    }
    return;
  }

  String body = message.body;
  if (choice == 'edit') {
    final controller = TextEditingController(text: body);
    final edited = await showDialog<String>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (dialog, refresh) => AlertDialog(
          title: const Text('ویرایش پیام ناموفق'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            Text('گیرنده: ${store.displayName(message.sender)}',
                textAlign: TextAlign.center),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              autofocus: true,
              minLines: 2,
              maxLines: 7,
              maxLength: 2000, // same limit as the native queue
              onChanged: (_) => refresh(() {}),
              decoration: const InputDecoration(
                labelText: 'متن جدید',
                border: OutlineInputBorder(),
              ),
            ),
            const Text('نسخهٔ قبلی تا زمان حذف دستی در تاریخچه می‌ماند.',
                textAlign: TextAlign.center),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialog),
                child: const Text('انصراف')),
            FilledButton(
              onPressed: controller.text.trim().isEmpty
                  ? null
                  : () => Navigator.pop(dialog, controller.text.trim()),
              child: const Text('ثبت در صف ارسال'),
            ),
          ],
        ),
      ),
    );
    // The closing dialog still uses the controller during its exit animation.
    WidgetsBinding.instance.addPostFrameCallback((_) => controller.dispose());
    if (edited == null || edited.isEmpty) return;
    body = edited;
  }

  // A failed delivery acknowledgment does not prove non-receipt.
  if (message.type != 5 && context.mounted) {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('احتمال ارسال تکراری'),
        content: const Text('شبکه تحویل را تأیید نکرده است. ممکن است گیرنده پیام قبلی را دریافت کرده باشد. دوباره ارسال شود؟'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false),
              child: const Text('انصراف')),
          FilledButton(onPressed: () => Navigator.pop(dialog, true),
              child: const Text('ارسال دوباره')),
        ],
      ),
    );
    if (confirmed != true) return;
  }

  int? retrySim;
  if (store.android) {
    // Even repeated individual retry taps share the same paced native queue.
    List<Map<dynamic, dynamic>> active;
    try {
      active = await SmsBridge.subscriptions();
    } catch (_) {
      store.onNotice?.call('سیم‌کارت‌های فعال شناسایی نشدند.');
      return;
    }
    if (!context.mounted) return;
    if (active.isEmpty) {
      store.onNotice?.call('سیم‌کارت فعال در دسترس نیست.');
      return;
    }
    final chosen = await showDialog<int>(
      context: context,
      builder: (dialog) => SimpleDialog(
        title: const Text('سیم‌کارت ارسال مجدد'),
        children: [
          for (final sim in active)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(dialog, sim['id'] as int),
              child: Padding(padding: const EdgeInsets.all(8),
                child: Text(sim['label']?.toString() ?? 'سیم‌کارت')),
            ),
        ],
      ),
    );
    if (chosen == null || !context.mounted) return;
    try {
      retrySim = await SmsBridge.resolveSendSim(chosen);
      store.sims = active;
    } catch (_) {
      store.onNotice?.call('سیم‌کارت انتخابی غیرفعال است.');
      return;
    }
  }
  final at = DateTime.now();
  final pending = await store.send(message.sender, body, exactBody: true,
      groupSim: retrySim, groupTime: onRetried == null ? null : at);
  if (pending != null) {
    store.onNotice?.call('در صف ارسال مجدد قرار گرفت؛ نتیجهٔ نهایی بعداً مشخص می‌شود.');
    await onRetried?.call(pending, at);
  }
}
