import 'writing_options.dart';
import 'package:flutter/material.dart';
import '../app_settings.dart';
import '../app_store.dart';
import '../jalali.dart';
import '../sms_bridge.dart';
import 'battery_guide_screen.dart';
import 'birthdays_screen.dart';
import 'compose_screen.dart';
import 'compose_tools.dart';
import 'dialect_card.dart';
import 'error_report_screen.dart';
import 'failed_messages_screen.dart';
import 'home_screen.dart';
import 'local_tools.dart';
import 'message_collection.dart';
import 'settings_screen.dart';

/// Everything that is useful now and then, so the inbox keeps only the daily things.
class ToolsScreen extends StatelessWidget {
  final AppStore store;
  final AppSettings settings;
  /// Creates a conversation folder; the inbox owns that dialog.
  final Future<void> Function() onNewFolder;
  const ToolsScreen({super.key, required this.store, required this.settings, required this.onNewFolder});

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: store, builder: (context, _) {
    void open(Widget page) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
    const teal = Color(0xFF087F81), blue = Color(0xFF305F91), brown = Color(0xFFA17A37), green = Color(0xFF47765F);
    final failed = store.failedMessagesCount;
    return Scaffold(
      appBar: AppBar(title: const Text('ابزارها')),
      body: ListView(padding: EdgeInsets.fromLTRB(16, 0, 16, 24 + MediaQuery.paddingOf(context).bottom), children: [
        SettingsGroup(title: 'پیام‌ها', children: [
          if(store.android) SettingsTile(icon:Icons.shield_outlined,color:teal,title:'حریم خصوصی و پاسخ خودکار',
            subtitle:'پوشه خصوصی، بازیابی حذف‌شده‌ها و پاسخ یک‌باره',onTap:()=>open(LocalTools(store:store))),
          SettingsTile(icon: Icons.outbox_rounded, color: const Color(0xFFC0583B), title: 'پیام‌های ارسال‌نشده',
            subtitle: failed == 0 ? 'موردی نیست' : '${Jalali.digits(failed)} پیام برای بررسی',
            onTap: () => open(FailedMessagesScreen(store: store))),
          for (final (kind, icon) in const [
            (CollectionKind.search, Icons.manage_search_rounded), (CollectionKind.spam,Icons.shield_outlined), (CollectionKind.codes, Icons.password_rounded),
            (CollectionKind.starred, Icons.star_outline_rounded), (CollectionKind.cleanup, Icons.cleaning_services_outlined),
          ])
            SettingsTile(icon: icon, color: teal, title: kind.title,
              onTap: () => open(MessageCollection(store: store, kind: kind))),
          SettingsTile(icon: Icons.archive_outlined, color: teal, title: 'بایگانی',
            onTap: () => open(ConversationsPage(store: store, settings: settings, archive: true))),
          SettingsTile(icon: Icons.create_new_folder_outlined, color: teal, title: 'ساخت پوشهٔ گفتگو',
            subtitle: 'پوشه‌ها در نوار بالای گفتگوها دیده می‌شوند', onTap: onNewFolder),
          SettingsTile(icon: Icons.done_all_rounded, color: teal, title: 'خواندن همه', onTap: () {
            store.markAllRead();
            store.onNotice?.call('همهٔ گفتگوها خوانده‌شده شدند.');
          }),
          if (SmsBridge.supported)
            const SettingsTile(icon: Icons.block_rounded, color: Color(0xFFC0583B), title: 'شماره‌های مسدود',
              onTap: SmsBridge.manageBlocked),
        ]),
        SettingsGroup(title: 'نوشتن و مناسبت', children: [
          const DailyWord(),
          SettingsTile(icon: Icons.bolt_rounded, color: brown, title: 'پیام‌های آماده', onTap: () async {
            final text = await showTemplatesSheet(context, store);
            if (text != null && context.mounted) open(ComposeScreen(store: store, initialBody: text));
          }),
          SettingsTile(icon: Icons.cake_outlined, color: brown, title: 'تولد مخاطبین',
            onTap: () => open(BirthdaysScreen(store: store))),
          SettingsTile(icon: Icons.auto_stories_rounded, color: brown, title: 'واژه‌نامه و گویش بشرویه',
            onTap: () => open(const DialectCard())),
        ]),
        SettingsGroup(title: 'گوشی و پشتیبانی', children: [
          SettingsTile(icon: Icons.battery_charging_full_rounded, color: green, title: 'راهنمای باتری این گوشی',
            onTap: () => open(BatteryGuideScreen(store: store))),
          SettingsTile(icon: Icons.backup_outlined, color: blue, title: 'پشتیبان پیامک‌ها و تنظیمات',
            onTap: () => open(BackupPage(store: store, settings: settings))),
          SettingsTile(icon: Icons.troubleshoot_rounded, color: blue, title: 'ارسال گزارش خطا',
            onTap: () => open(ErrorReportScreen(store: store))),
          SettingsTile(icon: Icons.elderly_rounded, color: green, title: 'حالت ساده',
            subtitle: 'متن درشت و فقط چند دکمهٔ اصلی', onTap: () {
              Navigator.of(context).pop();
              settings.update(simpleMode: true);
            }),
        ]),
      ]),
    );
  });
}
