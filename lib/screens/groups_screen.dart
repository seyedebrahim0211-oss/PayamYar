import 'package:flutter/material.dart';
import '../app_store.dart';
import '../jalali.dart';
import '../persian_sort.dart';
import '../sms_groups.dart';
import '../sms_bridge.dart';
import 'compose_screen.dart';
import 'conversation_screen.dart';
import 'group_conversation_screen.dart';

/// Local SMS broadcast lists. Replies remain in each recipient's private thread.
class GroupsScreen extends StatelessWidget {
  final AppStore store;
  const GroupsScreen({super.key, required this.store});

  String _groupSubtitle(SmsGroup group) {
    final batches = store.smsGroups.batchesFor(group.id);
    final info = batches.isEmpty
        ? 'هنوز ارسال نشده'
        : 'آخرین ارسال: ${Jalali.short(batches.first.createdAt)}';
    return '${Jalali.digits(group.recipients.length)} عضو · $info';
  }

  Future<void> _delete(BuildContext context, SmsGroup group) async {
    final confirmed = await showDialog<bool>(context: context, builder: (ctx) =>
      AlertDialog(
        title: const Text('حذف گروه پیامکی'),
        content: Text('گروه «${group.name}» حذف شود؟ پیام‌های خصوصی اعضا حذف نمی‌شوند.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('انصراف')),
          // Destructive action uses the error color.
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Theme.of(ctx).colorScheme.error,
              foregroundColor: Theme.of(ctx).colorScheme.onError),
            onPressed: () => Navigator.pop(ctx, true), child: const Text('حذف گروه')),
        ],
      ));
    if (confirmed == true) await store.smsGroups.remove(group.id);
  }

  void _compose(BuildContext context, {SmsGroup? group, bool lockGroupRecipients = false}) {
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ComposeScreen(
      store: store, initialRecipients: group?.recipients,
      initialGroupName: group?.name, initialGroupId: group?.id,
      createGroup: true, lockGroupRecipients: lockGroupRecipients,
    )));
  }

  void _members(BuildContext context, SmsGroup group) {
    final lookup = SmsBridge.contactNames(group.recipients);
    showModalBottomSheet<void>(
      context: context, showDragHandle: true, isScrollControlled: true,
      builder: (ctx) => SafeArea(child: SizedBox(
        height: MediaQuery.sizeOf(ctx).height * .7,
        child: Column(children: [
          Padding(padding: const EdgeInsets.all(14), child: Text(
            '${group.name} · ${Jalali.digits(group.recipients.length)} مخاطب',
            style: Theme.of(ctx).textTheme.titleMedium)),
          const Padding(padding: EdgeInsets.symmetric(horizontal: 18),
            child: Text('پاسخ هر نفر فقط در گفتگوی خصوصی همان مخاطب نمایش داده می‌شود.',
              textAlign: TextAlign.center)),
          Expanded(child: FutureBuilder<Map<String, String>>(
            future: lookup,
            builder: (_, snapshot) {
              final data = snapshot.data ?? const <String, String>{};
              final mapped = {
                for (final e in data.entries)
                  if (e.value.trim().isNotEmpty)
                    SmsGroupStore.normalize(e.key): e.value.trim(),
              };
              final names = {for (final number in group.recipients)
                number: mapped[SmsGroupStore.normalize(number)] ?? store.displayName(number)};
              final members = PersianSort.sorted(group.recipients, (number) => names[number]!);
              return ListView.builder(
                itemCount: members.length,
                itemBuilder: (_, index) {
                  final number = members[index];
                  final name = names[number]!;
                  final saved = name != number && name.trim().isNotEmpty;
                  return ListTile(
                    leading: CircleAvatar(
                      backgroundColor: Theme.of(ctx).colorScheme.primaryContainer,
                      child: Text(saved ? String.fromCharCode(name.runes.first) : '؟')),
                    title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: Text(saved ? 'باز کردن گفتگوی خصوصی' : 'شماره ذخیره نشده',
                      style: Theme.of(ctx).textTheme.labelSmall),
                    trailing: const Icon(Icons.chevron_left_rounded),
                    onTap: () {
                      Navigator.pop(ctx);
                      Navigator.push(context, MaterialPageRoute<void>(
                        builder: (_) => ConversationScreen(store: store, address: number)));
                    },
                  );
                },
              );
            },
          )),
        ]),
      )),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: store.smsGroups,
      builder: (context, _) => Scaffold(
        appBar: AppBar(
          title: const Text('گروه‌های پیامکی'),
          centerTitle: true,
          actions: [
            IconButton(tooltip: 'ساخت گروه', icon: const Icon(Icons.group_add_rounded),
              onPressed: () => _compose(context)),
          ],
        ),
        // PageStorageKey keeps the scroll offset when returning to this tab.
        body: ListView(key: const PageStorageKey<String>('groups-tab'),
          padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.paddingOf(context).bottom), children: [
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              gradient: LinearGradient(colors: [
                scheme.primaryContainer,
                scheme.primaryContainer.withValues(alpha: .3),
              ]),
              borderRadius: BorderRadius.circular(26),
              border: Border.all(color: scheme.primary.withValues(alpha: .15)),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Center(child: Container(
                width: 54, height: 54,
                decoration: BoxDecoration(
                  gradient: LinearGradient(colors: [
                    scheme.primary,
                    scheme.primary.withValues(alpha: .7),
                  ]),
                  borderRadius: BorderRadius.circular(18),
                  boxShadow: [BoxShadow(color: scheme.primary.withValues(alpha: .2),
                    blurRadius: 12, offset: const Offset(0, 4))],
                ),
                child: Icon(Icons.groups_2_rounded, color: scheme.onPrimary, size: 28),
              )),
              const SizedBox(height: 10),
              Text('مدیریت پیام‌های گروهی',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w900)),
              const SizedBox(height: 6),
              const Text('به هر عضو پیامک جداگانه می‌رسد. وضعیت هر گیرنده '
                'در تاریخچهٔ گروه نمایش داده می‌شود و پاسخ او خصوصی است.',
                textAlign: TextAlign.center),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: () => _compose(context),
                icon: const Icon(Icons.group_add_rounded),
                label: const Text('ساخت گروه پیامکی جدید')),
            ]),
          ),
          const SizedBox(height: 18),
          if (store.smsGroups.groups.isEmpty)
            Padding(padding: const EdgeInsets.symmetric(vertical: 36),
              child: Column(children: [
                Icon(Icons.groups_outlined, size: 54, color: scheme.primary.withValues(alpha: .45)),
                const SizedBox(height: 12),
                const Text('هنوز گروه پیامکی ذخیره نشده است'),
              ])),
          for (final group in store.smsGroups.groups)
            Card(clipBehavior: Clip.antiAlias, margin: const EdgeInsets.only(bottom: 11),
              child: Column(children: [
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                  leading: Container(
                    width: 45, height: 45,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(colors: [
                        scheme.primaryContainer,
                        scheme.surface,
                      ]),
                      borderRadius: BorderRadius.circular(15),
                      border: Border.all(color: scheme.primary.withValues(alpha: .2)),
                    ),
                    child: Icon(Icons.groups_rounded, color: scheme.primary),
                  ),
                  title: Text(group.name, style: const TextStyle(fontWeight: FontWeight.w800)),
                  subtitle: Text(_groupSubtitle(group)),
                  trailing: PopupMenuButton<String>(
                    tooltip: 'مدیریت گروه',
                    onSelected: (choice) {
                      if (choice == 'members') _members(context, group);
                      if (choice == 'edit') _compose(context, group: group);
                      if (choice == 'delete') _delete(context, group);
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: 'members', child: Text('فهرست اعضا و گفتگوهای خصوصی')),
                      PopupMenuItem(value: 'edit', child: Text('مدیریت و افزودن مخاطبان')),
                      PopupMenuItem(value: 'delete', child: Text('حذف گروه')),
                    ]),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                    builder: (_) => GroupConversationScreen(store: store, group: group))),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(13, 0, 13, 13),
                  child: SizedBox(width: double.infinity, child: FilledButton.tonalIcon(
                    onPressed: () => _compose(context, group: group, lockGroupRecipients: true),
                    icon: const Icon(Icons.send_rounded),
                    label: const Text('ارسال به اعضای گروه'),
                  )),
                ),
              ])),
        ]),
      ),
    );
  }
}
