import 'package:flutter/material.dart';
import '../app_settings.dart';
import '../app_store.dart';
import '../contacts/contacts_screen.dart';
import '../jalali.dart';
import 'city_report_screen.dart';
import 'compose_screen.dart';
import 'home_screen.dart';

/// First screen of the simple mode: large text and four large buttons.
class SimpleHome extends StatelessWidget {
  final AppStore store;
  final AppSettings settings;
  const SimpleHome({super.key, required this.store, required this.settings});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final unread = store.unreadConversations;
    void open(Widget page) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
    Widget button(IconData icon, String title, String subtitle, Color color, VoidCallback onTap) => Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(color: color, borderRadius: BorderRadius.circular(24), clipBehavior: Clip.antiAlias,
        child: InkWell(onTap: onTap, child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 104),
          child: Padding(padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14), child: Row(children: [
            Icon(icon, size: 46, color: Colors.white),
            const SizedBox(width: 18),
            Expanded(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w900)),
              Text(subtitle, style: const TextStyle(color: Colors.white, fontSize: 13)),
            ])),
          ]))))));
    return Scaffold(
      appBar: AppBar(title: const Text('پیام‌یار')),
      body: SafeArea(child: ListView(padding: const EdgeInsets.all(16), children: [
        if (store.update != null && !store.updateDismissed) UpdateBanner(store: store),
        if (store.android && !store.isDefault) Padding(padding: const EdgeInsets.only(bottom: 12),
          child: FilledButton(onPressed: store.requestDefault,
            child: const Text('فعال کردن پیام‌یار برای دریافت پیام'))),
        button(Icons.sms_rounded, 'پیام‌ها', unread == 0 ? 'پیام تازه‌ای نیست' : '${Jalali.digits(unread)} گفتگوی خوانده‌نشده',
          const Color(0xFF0B6C70), () => open(ConversationsPage(store: store, settings: settings, simple: true))),
        button(Icons.edit_rounded, 'نوشتن پیام', 'فرستادن پیامک تازه',
          const Color(0xFF305F91), () => open(ComposeScreen(store: store))),
        button(Icons.contacts_rounded, 'مخاطبین', 'دفترچه تلفن',
          const Color(0xFF7A5A20), () => open(ContactsScreen(store: store))),
        button(Icons.location_city_rounded, 'گزارش به ۱۳۷', 'خبر دادن خرابی به شهرداری',
          const Color(0xFF75539A), () => open(CityReportScreen(store: store))),
        TextButton.icon(onPressed: () => settings.update(simpleMode: false),
          icon: const Icon(Icons.apps_rounded), label: const Text('رفتن به حالت کامل')),
        Text('تنظیمات و ابزارها در حالت کامل هستند.', textAlign: TextAlign.center,
          style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
      ])),
    );
  }
}
