import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import '../app_channel.dart';
import '../security/app_lock.dart';
import '../sms_panel/admin_panel_screen.dart';
import '../app_settings.dart';
import 'writing_options.dart';
import 'staff_desk.dart';
import '../app_store.dart';
import '../brand_mark.dart';
import '../chat_theme.dart';
import '../jalali.dart';
import '../send_plan.dart';
import '../sms_bridge.dart';
import '../templates.dart';
import 'compose_screen.dart';
import 'compose_tools.dart';
import 'home_screen.dart';
import 'battery_guide_screen.dart';
import 'birthdays_screen.dart';
import 'error_report_screen.dart';
import 'sms_backup_section.dart';
import 'notification_style_screen.dart';
import 'support_pages.dart';
import 'support_inbox_screen.dart';
import 'invite_friends_screen.dart';
import 'privacy_disclosure_screen.dart';

/// Settings hub: a short, friendly list of sections; each opens its own page.
class SettingsScreen extends StatefulWidget {
  final AppStore store;
  final AppSettings settings;
  const SettingsScreen({super.key, required this.store, required this.settings});
  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool checking = false;
  late final Future<PackageInfo> packageInfo = PackageInfo.fromPlatform();
  AppStore get store => widget.store;
  AppSettings get settings => widget.settings;

  Future<void> _checkUpdate() async {
    setState(() => checking = true);
    final found = await store.checkForUpdate(manual: true);
    if (!mounted) return;
    setState(() => checking = false);
    if (!found) {
      if (!store.updateCheckFailed) store.onNotice?.call('نسخهٔ جدیدی برای این نصب در دسترس نیست.');
      return;
    }
    final info = store.update;
    if (info == null) return;
    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      scrollable: true,
      title: Text('نسخه جدید ${Jalali.digits(info.version)}'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(info.notes.isEmpty ? 'نسخه جدید دریافت و نصب شود؟' : info.notes),
        if (info.sizeLabel.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text('حجم دریافت: ${info.sizeLabel}', style: const TextStyle(fontWeight: FontWeight.w700)),
        ],
        const SizedBox(height: 6),
        const Text('فایل از honarmardomi.ir دریافت و امضای آن پیش از نصب بررسی می‌شود. داده‌های شما حفظ می‌شود.',
          style: TextStyle(fontSize: 12)),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('بعداً')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true),
          style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
          child: const Text('دریافت و نصب به‌روزرسانی')),
      ]));
    if (ok == true && mounted) await store.installUpdate(confirmed: info);
  }

  void _open(Widget page) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  bool admin = false;
  int _taps = 0;
  DateTime _lastTap = DateTime(0);

  @override
  void initState() {
    super.initState();
    AdminAccess.enabled().then((v) {
      if (mounted) setState(() => admin = v);
    });
  }

  Future<void> _openAdmin() async {
    await AdminAccess.open(context, onNotice: store.onNotice);
    final v = await AdminAccess.enabled();
    if (mounted) setState(() => admin = v);
  }

  void _secretTap() {
    final now = DateTime.now();
    _taps = now.difference(_lastTap).inMilliseconds < 700 ? _taps + 1 : 1;
    _lastTap = now;
    if (_taps >= 7) {
      _taps = 0;
      _openAdmin();
    }
  }

  // Built once per state: a fresh Listenable.merge on every build made the
  // ListenableBuilder detach and re-attach its listeners each time.
  late final Listenable _changes = Listenable.merge([store, settings, AppLock.instance]);

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _changes,
      builder: (context, _) {
        final scheme = Theme.of(context).colorScheme;
        final delay = settings.sendDelayEnabled ? '${Jalali.digits(settings.sendDelaySeconds)} ثانیه فرصت لغو' : 'ارسال فوری';
        const feedback = {SentFeedback.sound: 'صدای کوتاه ارسال', SentFeedback.notification: 'اعلان', SentFeedback.silent: 'بی‌صدا'};
        return Scaffold(
          appBar: AppBar(title: const Text('تنظیمات')),
          // PageStorageKey keeps the scroll offset when returning to this tab.
          body: ListView(key: const PageStorageKey<String>('settings-tab'), padding: EdgeInsets.fromLTRB(16, 4, 16, 28 + MediaQuery.paddingOf(context).bottom), children: [
            _HeaderCard(packageInfo: packageInfo, store: store, checking: checking, onCheck: _checkUpdate,
              onSecretTap: _secretTap),
            const SizedBox(height: 14),
            Row(children: [
              _QuickAction(
                icon: settings.mode == ThemeMode.dark ? Icons.dark_mode_rounded
                    : settings.mode == ThemeMode.light ? Icons.light_mode_rounded : Icons.brightness_auto_rounded,
                label: settings.mode == ThemeMode.dark ? 'تیره' : settings.mode == ThemeMode.light ? 'روشن' : 'خودکار',
                colors: const [Color(0xFF3F3A88), Color(0xFF6A5ACD)],
                onTap: () => settings.update(mode: ThemeMode.values[(settings.mode.index + 1) % 3]),
              ),
              const SizedBox(width: 10),
              _QuickAction(
                icon: Icons.auto_awesome_rounded,
                label: 'اعلان شیشه‌ای',
                colors: const [Color(0xFF087F81), Color(0xFF3A7CA5)],
                onTap: () => _open(NotificationStyleScreen(settings: settings)),
              ),
              const SizedBox(width: 10),
              _QuickAction(
                icon: Icons.cake_rounded,
                label: 'تولدها',
                colors: const [Color(0xFFB4537A), Color(0xFFE08A5B)],
                onTap: () => _open(BirthdaysScreen(store: store)),
              ),
              const SizedBox(width: 10),
              _QuickAction(
                icon: Icons.palette_rounded,
                label: 'ظاهر',
                colors: const [Color(0xFFA17A37), Color(0xFFD4A64A)],
                onTap: () => _open(AppearanceSettingsPage(settings: settings)),
              ),
            ]),
            const SizedBox(height: 14),
            SettingsGroup(children: [
              SettingsTile(icon: Icons.send_rounded, color: const Color(0xFF087F81),
                title: 'پیامک و ارسال', subtitle: '$delay • ${feedback[settings.sentFeedback]}',
                onTap: () => _open(SendingSettingsPage(store: store, settings: settings))),
              SettingsTile(icon: Icons.palette_outlined, color: const Color(0xFF75539A),
                title: 'ظاهر و قالب گفتگو', subtitle: 'قالب ${chatStyleNames[settings.chatStyle]} • رنگ، قلم و اندازه متن',
                onTap: () => _open(AppearanceSettingsPage(settings: settings))),
              SettingsTile(icon: Icons.notifications_none_rounded, color: const Color(0xFFC0583B),
                title: 'اعلان‌ها و صدا', subtitle: settings.quietHours ? 'ساعت سکوت فعال است' : 'اعلان پیام، صدا و ساعت سکوت',
                onTap: () => _open(NotificationSettingsPage(store: store, settings: settings))),
              SettingsTile(icon: Icons.shield_outlined, color: const Color(0xFF305F91),
                title: 'حریم خصوصی و امنیت', subtitle: 'مخفی‌سازی متن، مسدودها و دسترسی‌ها',
                onTap: () => _open(PrivacySettingsPage(store: store, settings: settings))),
              SettingsTile(icon: Icons.lock_outline_rounded, color: const Color(0xFF3F3A88),
                title: 'قفل برنامه', subtitle: AppLock.instance.enabled ? 'فعال • رمز هنگام ورود' : 'رمز ورود و جلوگیری از عکس صفحه',
                onTap: () => _open(AppLockSettingsPage(lock: AppLock.instance, onNotice: store.onNotice))),
            ]),
            const SizedBox(height: 12),
            SettingsGroup(children: [
              SwitchListTile(
                secondary: const Icon(Icons.elderly_rounded, color: Color(0xFF47765F)),
                title: const Text('حالت ساده', style: TextStyle(fontWeight: FontWeight.w700)),
                subtitle: const Text('متن درشت و فقط چند دکمهٔ اصلی؛ مناسب سالمندان'),
                value: settings.simpleMode, onChanged: (v) => settings.update(simpleMode: v)),
              SettingsTile(icon: Icons.battery_charging_full_rounded, color: const Color(0xFF47765F),
                title: 'راهنمای باتری این گوشی', subtitle: 'تا پیامک دیر نرسد و ارسال گروهی متوقف نشود',
                onTap: () => _open(BatteryGuideScreen(store: store))),
            ]),
            if (!admin) ...[
              const SizedBox(height: 12),
              SettingsGroup(children: [
                SettingsTile(icon: Icons.account_circle_outlined, color: const Color(0xFF087F81),
                  title: 'اتصال حساب به هنر مردمی',
                  subtitle: 'برای فعال‌سازی دسترسی مدیریتی، کد صادرشده از سایت را وارد کنید',
                  onTap: _openAdmin),
              ]),
            ],
            if (admin) ...[
              const SizedBox(height: 12),
              SettingsGroup(children: [
                SettingsTile(icon: Icons.admin_panel_settings_rounded, color: const Color(0xFF305F91),
                  title: 'پنل ملی پیامک (مدیر)', subtitle: 'اعتبار، شارژ، ارسال و پیام‌های دریافتی خط ۹۰۰۰۸۳۲۵',
                  onTap: _openAdmin),
              ]),
            ],
            const SizedBox(height: 12),
            SettingsGroup(children: [
              SettingsTile(icon: Icons.cake_outlined, color: const Color(0xFFB4537A),
                title: 'تولد مخاطبین', subtitle: 'تبریک خودکار با پیامک و یادآور یک روز قبل',
                onTap: () => _open(BirthdaysScreen(store: store))),
              SettingsTile(icon: Icons.bolt_rounded, color: const Color(0xFFA17A37),
                title: 'پیام‌های آماده',
                subtitle: '${Jalali.digits(builtInTemplates.values.fold<int>(0, (n, l) => n + l.length))} پیام آماده و ${Jalali.digits(store.templates.length)} پیام شما',
                onTap: () async {
                  final text = await showTemplatesSheet(context, store);
                  if (text != null && context.mounted) _open(ComposeScreen(store: store, initialBody: text));
                }),
              SettingsTile(icon: Icons.done_all_rounded, color: const Color(0xFF47765F),
                title: 'خواندن همه پیام‌ها', subtitle: 'علامت‌گذاری همه گفتگوها به‌عنوان خوانده‌شده',
                onTap: store.markAllRead),
              SettingsTile(icon: Icons.backup_outlined, color: const Color(0xFF3A7CA5),
                title: 'پشتیبان پیامک‌ها و تنظیمات', subtitle: 'فایل رمزدار پیامک‌ها برای تعویض گوشی',
                onTap: () => _open(BackupPage(store: store, settings: settings))),
            ]),
            const SizedBox(height: 12),
            SettingsGroup(children: [
              SettingsTile(icon:Icons.tune,color:Theme.of(context).colorScheme.primary,title:'نوشتن و رفتار گفتگوها',subtitle:'گویش، فیلتر مزاحم‌ها و حرکت دست',onTap:()=>Navigator.push(context,MaterialPageRoute(builder:(_)=>const WritingOptions()))),
              SettingsTile(icon:Icons.badge_outlined,color:Theme.of(context).colorScheme.primary,title:'ورود کارکنان ۱۳۷',onTap:()=>openStaff(context)),
              SettingsTile(icon: Icons.help_outline_rounded, color: scheme.primary,
                title: 'سوالات متداول', onTap: () => _open(const FaqPage())),
              SettingsTile(icon: Icons.troubleshoot_rounded, color: scheme.primary,
                title: 'ارسال گزارش خطا', subtitle: 'مدل گوشی، نسخه و خطای فنی؛ بدون متن پیام و شماره',
                onTap: () => _open(ErrorReportScreen(store: store))),
              SettingsTile(icon: Icons.bug_report_outlined, color: scheme.primary,
                title: 'گزارش خرابی', onTap: () => _open(BugReportPage(store: store, settings: settings))),
              SettingsTile(icon: Icons.support_agent_rounded, color: const Color(0xFF087F81),
                title: 'پشتیبانی و پیگیری پاسخ‌ها', subtitle: 'گفتگوی محرمانه با مدیر، بدون شماره تماس',
                onTap: () => _open(const SupportInboxScreen())),
              SettingsTile(icon: Icons.group_add_rounded, color: const Color(0xFF087F81),
                title: 'معرفی پیام‌یار به دوستان',
                subtitle: 'دعوت با پیامک، اشتراک‌گذاری و لینک دانلود',
                onTap: () => _open(InviteFriendsScreen(store: store))),
              SettingsTile(icon: Icons.volunteer_activism_outlined, color: const Color(0xFFAE813C),
                title: 'نذر فرهنگی؛ همراهی با هنر مردمی',
                subtitle: 'مشارکت داوطلبانه در فعالیت‌های مجموعه هنر مردمی',
                onTap: () => _open(const CulturalSupportPage())),
              SettingsTile(icon: Icons.chat_outlined, color: scheme.primary,
                title: 'ارتباط با ما', onTap: () => _open(const ContactPage())),
              SettingsTile(icon: Icons.info_outline_rounded, color: scheme.primary,
                title: 'درباره پیام‌یار', onTap: () => _open(AboutPage(packageInfo: packageInfo))),
            ]),
          ]),
        );
      },
    );
  }
}

/// Colourful shortcut tile at the top of Settings.
class _QuickAction extends StatelessWidget {
  final IconData icon;
  final String label;
  final List<Color> colors;
  final VoidCallback onTap;
  const _QuickAction({required this.icon, required this.label, required this.colors, required this.onTap});

  @override
  Widget build(BuildContext context) => Expanded(
        child: Material(
          borderRadius: BorderRadius.circular(20),
          clipBehavior: Clip.antiAlias,
          child: Ink(
            decoration: BoxDecoration(
              gradient: LinearGradient(begin: Alignment.topRight, end: Alignment.bottomLeft, colors: colors),
            ),
            child: InkWell(
              onTap: onTap,
              child: SizedBox(
                height: 86,
                child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: .2),
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white.withValues(alpha: .35)),
                    ),
                    child: Icon(icon, color: Colors.white, size: 21),
                  ),
                  const SizedBox(height: 7),
                  Text(label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700)),
                ]),
              ),
            ),
          ),
        ),
      );
}

class _HeaderCard extends StatelessWidget {
  final Future<PackageInfo> packageInfo;
  final AppStore store;
  final bool checking;
  final VoidCallback onCheck;
  final VoidCallback onSecretTap;
  const _HeaderCard({required this.packageInfo, required this.store, required this.checking, required this.onCheck,
    required this.onSecretTap});
  @override
  Widget build(BuildContext context) {
    final busy = checking || store.updateProgress != null;
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        gradient: const LinearGradient(begin: Alignment.topRight, end: Alignment.bottomLeft,
          colors: [Color(0xFF0B6C70), Color(0xFF12444C), Color(0xFF17353B)])),
      padding: const EdgeInsets.all(18),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const PayamYarLogotype(height: 48, tagline: true, color: Colors.white),
        const SizedBox(height: 14),
        Row(children: [
          Expanded(child: GestureDetector(
            // Hidden admin entry: seven quick taps on the version text.
            behavior: HitTestBehavior.opaque,
            onTap: onSecretTap,
            child: FutureBuilder<PackageInfo>(
              future: packageInfo,
              builder: (context, snap) => Text(
                snap.hasData ? 'نسخه ${Jalali.digits(snap.data!.version)} • ${AppChannel.isSite ? 'اندروید' : AppChannel.storeName}' : 'در حال خواندن نسخه…',
                style: const TextStyle(color: Color(0xFFD8E9E6), fontSize: 12.5))))),
          if (!AppChannel.inAppUpdates)
            FilledButton.icon(
              style: FilledButton.styleFrom(minimumSize: const Size(0, 40),
                backgroundColor: const Color(0xFFFFD27A), foregroundColor: const Color(0xFF3A2A05)),
              onPressed: () => launchUrl(Uri.parse(AppChannel.storeUrl), mode: LaunchMode.externalApplication),
              icon: const Icon(Icons.storefront_rounded, size: 18),
              label: Text('به‌روزرسانی در ${AppChannel.storeName}'))
          else
          FilledButton.icon(
            style: FilledButton.styleFrom(minimumSize: const Size(0, 40),
              backgroundColor: const Color(0xFFFFD27A), foregroundColor: const Color(0xFF3A2A05)),
            onPressed: busy ? null : onCheck,
            icon: busy
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.system_update_rounded, size: 18),
            label: Text(store.updateProgress != null
                ? '${Jalali.digits(((store.updateProgress ?? 0) * 100).round())}٪'
                : store.updateError != null ? 'تلاش دوباره' : 'بررسی نسخه جدید')),
        ]),
        if (AppChannel.inAppUpdates && store.updateError != null)
          Padding(padding: const EdgeInsets.only(top: 8),
            child: Text(store.updateError!, style: const TextStyle(color: Colors.white))),

      ]),
    );
  }
}

/// Rounded card that groups related tiles with hairline dividers.
class SettingsGroup extends StatelessWidget {
  final List<Widget> children;
  final String? title;
  const SettingsGroup({super.key, required this.children, this.title});
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (title != null)
        Padding(padding: const EdgeInsets.fromLTRB(8, 14, 8, 8),
          child: Text(title!, style: TextStyle(color: scheme.primary, fontWeight: FontWeight.w700))),
      Card(child: Column(children: [
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0) Divider(height: 1, indent: 64, endIndent: 16, color: scheme.outlineVariant.withValues(alpha: .5)),
          children[i],
        ],
      ])),
    ]);
  }
}

/// List row with a coloured rounded icon, like a native settings app.
class SettingsTile extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;
  const SettingsTile({super.key, required this.icon, required this.color, required this.title,
    this.subtitle, this.trailing, this.onTap});
  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
    leading: Container(width: 38, height: 38,
      decoration: BoxDecoration(color: color.withValues(alpha: .13), borderRadius: BorderRadius.circular(12)),
      child: Icon(icon, color: color, size: 21)),
    title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
    subtitle: subtitle == null ? null : Text(subtitle!, maxLines: 2, overflow: TextOverflow.ellipsis),
    trailing: trailing ?? (onTap == null ? null : const Icon(Icons.chevron_left_rounded)),
    onTap: onTap,
  );
}

class _Page extends StatelessWidget {
  final String title;
  final Listenable listenable;
  final List<Widget> Function(BuildContext) children;
  const _Page({required this.title, required this.listenable, required this.children});
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(title)),
    body: ListenableBuilder(listenable: listenable,
      builder: (context, _) => ListView(padding: EdgeInsets.fromLTRB(16, 0, 16, 28 + MediaQuery.paddingOf(context).bottom), children: children(context))),
  );
}

// ───────────── sending ─────────────

class SendingSettingsPage extends StatelessWidget {
  final AppStore store;
  final AppSettings settings;
  const SendingSettingsPage({super.key, required this.store, required this.settings});
  @override
  Widget build(BuildContext context) => _Page(
    title: 'پیامک و ارسال',
    listenable: Listenable.merge([store, settings]),
    children: (context) {
      final scheme = Theme.of(context).colorScheme;
      return [
        if (SmsBridge.supported)
          SettingsGroup(title: 'پیام‌رسان', children: [
            SettingsTile(icon: store.isDefault ? Icons.verified_rounded : Icons.sms_outlined,
              color: store.isDefault ? Colors.green : scheme.primary,
              title: 'پیام‌رسان پیش‌فرض',
              subtitle: store.isDefault ? 'پیام‌یار پیام‌رسان پیش‌فرض گوشی است' : 'برای دریافت پیام‌های جدید فعال کنید',
              onTap: store.isDefault ? null : store.requestDefault),
            SettingsTile(
              icon: Icons.sim_card_outlined,
              color: scheme.primary,
              title: 'سیم‌کارت ارسال پیامک',
              subtitle: store.sims.isEmpty
                  ? 'سیم‌کارت فعال شناسایی نشد؛ دسترسی تلفن را بررسی کنید'
                  : store.sims.where((sim) => sim['id'] == store.selectedSim)
                      .map((sim) => sim['label'].toString()).firstOrNull
                      ?? 'انتخاب نشده؛ سیم‌کارت ۱ یا ۲ را مشخص کنید',
              onTap: store.sims.isEmpty ? SmsBridge.openAppSettings :
                () => showModalBottomSheet<void>(
                  context: context, showDragHandle: true,
                  builder: (ctx) => SafeArea(child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const ListTile(title: Text('سیم‌کارت برای ارسال'),
                        subtitle: Text('هیچ پیامکی با گزینهٔ «پیش‌فرض» ارسال نمی‌شود.')),
                      for (final sim in store.sims)
                        ListTile(
                          leading: Icon(
                            store.selectedSim == sim['id']
                                ? Icons.radio_button_checked_rounded
                                : Icons.radio_button_off_rounded,
                            color: scheme.primary),
                          title: Text(sim['label'].toString()),
                          onTap: () {
                            store.selectSim(sim['id'] as int);
                            Navigator.pop(ctx);
                          }),
                    ],
                  ))),
            ),
          ]),
        SettingsGroup(title: 'ظرفیت فهرست گیرندگان', children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
            child: Text('تعداد مجاز برای انتخاب یا ساخت فهرست: ظرفیت بیشتر مجوز ارسال انبوه از سیم‌کارت نیست.',
              style: Theme.of(context).textTheme.bodySmall),
          ),
          for (final size in const [500, 1000, 2000])
            ListTile(
              leading: Icon(settings.recipientCapacity == size ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded),
              title: Text('${Jalali.digits(size)} مخاطب'),
              subtitle: Text(size == 500 ? 'پیش‌فرض محافظه‌کارانه' : 'فقط افزایش ظرفیت فهرست؛ ارسال انبوه تابع محدودیت اپراتور'),
              onTap: () async {
                if (size > 500) {
                  final ok = await showDialog<bool>(context: context,
                    builder: (ctx) => AlertDialog(
                      title: const Text('تأیید افزایش ظرفیت انتخاب'),
                      content: const Text('این تغییر فقط ظرفیت انتخاب مخاطب را افزایش می‌دهد. '
                        'برای ارسال انبوه بیش از ۵۰۰ شماره باید از سرویس پیامکی مجاز با رضایت گیرندگان استفاده شود. '
                        'اپراتورها سقف یکسان و تضمین‌شده ندارند.'),
                      actions: [
                        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('انصراف')),
                        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('متوجه شدم')),
                      ],
                    ));
                  if (ok != true) return;
                }
                await settings.update(recipientCapacity: size);
              },
            ),
        ]),
        SettingsGroup(title: 'تأخیر در ارسال (فرصت لغو)', children: [
          SwitchListTile(
            secondary: Icon(Icons.timer_outlined, color: scheme.primary),
            title: const Text('فرصت لغو پیش از ارسال'),
            subtitle: const Text('دور دکمه ارسال حلقه‌ای می‌چرخد؛ تا پایان آن با لمس ✕ پیام لغو می‌شود.'),
            value: settings.sendDelayEnabled,
            onChanged: (v) => settings.update(sendDelayEnabled: v)),
          if (settings.sendDelayEnabled)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('مدت تأخیر: ${Jalali.digits(settings.sendDelaySeconds)} ثانیه',
                  style: const TextStyle(fontWeight: FontWeight.w700)),
                Slider(value: settings.sendDelaySeconds.toDouble(), min: 1, max: 10, divisions: 9,
                  label: '${Jalali.digits(settings.sendDelaySeconds)} ثانیه',
                  onChanged: (v) => settings.update(sendDelaySeconds: v.round())),
                Wrap(spacing: 8, children: [
                  for (final s in const [2, 3, 5, 8])
                    ChoiceChip(label: Text('${Jalali.digits(s)} ثانیه'), selected: settings.sendDelaySeconds == s,
                      onSelected: (_) => settings.update(sendDelaySeconds: s)),
                ]),
              ]),
            ),
        ]),
        SettingsGroup(title: 'ارسال گروهی', children: [
          SwitchListTile(
            secondary: Icon(Icons.bedtime_outlined, color: scheme.primary),
            title: const Text('ساعت سکوت ارسال'),
            subtitle: Text('از ${SendPlan.clock(settings.sendQuietStart)} تا ${SendPlan.clock(settings.sendQuietEnd)} '
              'پیام گروهی فرستاده نمی‌شود و صبح خودکار ادامه می‌یابد.'),
            value: settings.sendQuiet,
            onChanged: (v) => _quiet(on: v)),
          if (settings.sendQuiet) ...[
            ListTile(leading: const Icon(Icons.nights_stay_outlined), title: const Text('شروع سکوت'),
              trailing: Text(SendPlan.clock(settings.sendQuietStart)),
              onTap: () async {
                final m = await _pickMinutes(context, settings.sendQuietStart);
                if (m != null) await _quiet(start: m);
              }),
            ListTile(leading: const Icon(Icons.wb_sunny_outlined), title: const Text('پایان سکوت'),
              trailing: Text(SendPlan.clock(settings.sendQuietEnd)),
              onTap: () async {
                final m = await _pickMinutes(context, settings.sendQuietEnd);
                if (m != null) await _quiet(end: m);
              }),
          ],
          ListTile(leading: Icon(Icons.payments_outlined, color: scheme.primary),
            title: const Text('قیمت هر پیامک (تومان)'),
            subtitle: Text(settings.smsPrice <= 0 ? 'وارد نشده؛ تعرفهٔ فارسی را از اپراتور خود بپرسید'
              : '${Jalali.digits(_priceText(settings.smsPrice))} تومان برای هر بخش؛ هزینه پیش از ارسال نشان داده می‌شود'),
            onTap: () => _askPrice(context)),
        ]),
        SettingsGroup(title: 'تأیید ارسال', children: [
          for (final f in SentFeedback.values)
            ListTile(
              leading: Icon(settings.sentFeedback == f ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded,
                color: scheme.primary),
              onTap: () => settings.update(sentFeedback: f),
              title: Text(const {SentFeedback.sound: 'فقط صدای کوتاه ارسال',
                SentFeedback.notification: 'اعلان «پیامک ارسال شد»', SentFeedback.silent: 'بدون صدا و اعلان'}[f]!),
              subtitle: Text(const {SentFeedback.sound: 'مثل پیام‌رسان‌ها؛ وقتی شبکه پیام را پذیرفت یک صدای ملایم پخش می‌شود',
                SentFeedback.notification: 'کارت اعلان در نوار وضعیت', SentFeedback.silent: 'وضعیت فقط داخل گفتگو دیده می‌شود'}[f]!),
            ),
          if (SmsBridge.supported && settings.sentFeedback == SentFeedback.sound)
            ListTile(leading: Icon(Icons.play_circle_outline_rounded, color: scheme.primary),
              title: const Text('شنیدن صدای ارسال'), onTap: SmsBridge.previewSentSound),
        ]),
        SettingsGroup(title: 'نوشتن پیام', children: [
          SwitchListTile(
            secondary: Icon(Icons.keyboard_return_rounded, color: scheme.primary),
            title: const Text('ارسال با کلید Enter'),
            subtitle: const Text('خاموش: Enter به خط بعد می‌رود'),
            value: settings.enterToSend, onChanged: (v) => settings.update(enterToSend: v)),
          SwitchListTile(
            secondary: Icon(Icons.auto_awesome_outlined, color: scheme.primary),
            title: const Text('پیشنهاد پاسخ سریع'),
            subtitle: const Text('پاسخ‌های کوتاه پیشنهادی زیر پیام دریافتی'),
            value: settings.smartReplies, onChanged: (v) => settings.update(smartReplies: v)),
          if (settings.smartReplies) ListTile(title: const Text('لحن پاسخ پیشنهادی'),
            subtitle: Wrap(spacing: 6, children: [
              for (final (index, label) in const ['خودکار', 'رسمی', 'صمیمی'].indexed)
                ChoiceChip(label: Text(label), selected: settings.replyTone == index,
                  onSelected: (_) => settings.update(replyTone: index)),
            ])),
          SwitchListTile(
            secondary: Icon(Icons.draw_outlined, color: scheme.primary),
            title: const Text('امضای خودکار'),
            subtitle: Text(settings.signature.isEmpty ? 'متن امضا را وارد کنید' : settings.signature, maxLines: 1,
              overflow: TextOverflow.ellipsis),
            value: settings.signatureEnabled && settings.signature.isNotEmpty,
            onChanged: (v) async {
              if (v && settings.signature.isEmpty) {
                final text = await _askSignature(context, settings.signature);
                if (text == null || text.isEmpty) return;
                await settings.update(signature: text, signatureEnabled: true);
              } else {
                await settings.update(signatureEnabled: v);
              }
            }),
          ListTile(leading: Icon(Icons.edit_outlined, color: scheme.primary), title: const Text('ویرایش متن امضا'),
            onTap: () async {
              final text = await _askSignature(context, settings.signature);
              if (text != null) await settings.update(signature: text);
            }),
        ]),
      ];
    },
  );

  /// Saves the window, then lets a queue that is already waiting follow it at once.
  Future<void> _quiet({bool? on, int? start, int? end}) async {
    await settings.update(sendQuiet: on, sendQuietStart: start, sendQuietEnd: end);
    try { await SmsBridge.recheckBulk(); } catch (_) { /* Checked again before the next message. */ }
  }

  static Future<int?> _pickMinutes(BuildContext context, int minutes) async {
    final t = await showTimePicker(context: context, cancelText: 'انصراف', confirmText: 'تأیید',
      initialTime: TimeOfDay(hour: minutes ~/ 60, minute: minutes % 60));
    return t == null ? null : t.hour * 60 + t.minute;
  }

  static String _priceText(double price) =>
      price == price.roundToDouble() ? price.round().toString() : price.toString();

  Future<void> _askPrice(BuildContext context) async {
    final c = TextEditingController(text: settings.smsPrice <= 0 ? '' : _priceText(settings.smsPrice));
    final raw = await showDialog<String>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('قیمت هر بخش پیامک'),
      content: TextField(controller: c, autofocus: true,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: const InputDecoration(suffixText: 'تومان', helperMaxLines: 3,
          helperText: 'پیامک فارسی با پیامک انگلیسی فرق قیمت دارد. خالی = بدون برآورد هزینه')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('انصراف')),
        FilledButton(onPressed: () => Navigator.pop(ctx, c.text),
          style: FilledButton.styleFrom(minimumSize: const Size(0, 44)), child: const Text('ذخیره')),
      ]));
    if (raw == null) return;
    final price = SendPlan.parsePrice(raw);
    if (price == null) {
      store.onNotice?.call('قیمت را فقط با عدد وارد کنید.');
    } else {
      await settings.update(smsPrice: price);
    }
  }

  static Future<String?> _askSignature(BuildContext context, String current) {
    final c = TextEditingController(text: current);
    return showDialog<String>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('امضای پیام'),
      content: TextField(controller: c, maxLength: 60, autofocus: true,
        decoration: const InputDecoration(hintText: 'مثلاً: با احترام، علی')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('انصراف')),
        FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()),
          style: FilledButton.styleFrom(minimumSize: const Size(0, 44)), child: const Text('ذخیره')),
      ]));
  }
}

// ───────────── appearance ─────────────

class AppearanceSettingsPage extends StatelessWidget {
  final AppSettings settings;
  const AppearanceSettingsPage({super.key, required this.settings});
  Future<int?> _pickTime(BuildContext context, int minutes) async {
    final value = await showTimePicker(context: context,
      initialTime: TimeOfDay(hour: minutes ~/ 60, minute: minutes % 60));
    return value == null ? null : value.hour * 60 + value.minute;
  }
  @override
  Widget build(BuildContext context) => _Page(
    title: 'ظاهر و قالب گفتگو',
    listenable: settings,
    children: (context) => [
      SettingsGroup(title: 'قالب صفحه گفتگو', children: [
        Padding(padding: const EdgeInsets.all(12), child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(children: [
            for (final style in ChatStyle.values)
              Padding(padding: const EdgeInsetsDirectional.only(end: 10),
                child: ChatStylePreview(style: style, selected: settings.chatStyle == style,
                  onTap: () => settings.update(chatStyle: style))),
          ]))),
        Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 8), child: Column(
          crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('اندازه متن حباب‌ها: ${Jalali.digits(settings.bubbleText.round())}'),
            Slider(value: settings.bubbleText, min: 13, max: 20, divisions: 14,
              onChanged: (v) => settings.update(bubbleText: v)),
          ])),
      ]),
      SettingsGroup(title: 'پیمایش و عملکرد', children: [
        SwitchListTile(
          secondary: const Icon(Icons.swipe),
          title: const Text('کشیدن روی گفتگو'),
          subtitle: const Text('به راست برای بایگانی، به چپ برای خوانده‌شدن. این انتخاب جای کشیدن بین صفحه‌ها را می‌گیرد.'),
          value: settings.swipeRows,
          onChanged: (value) => settings.update(swipeRows: value)),
        SwitchListTile(
          secondary: const Icon(Icons.swipe_outlined),
          title: const Text('کشیدن بین صفحه‌ها'),
          subtitle: const Text('با کشیدن سریع افقی بین گفتگوها، مخاطبین، گروه‌ها، گزارش‌ها و تنظیمات بروید.'),
          value: settings.swipeTabs,
          onChanged: (value) => settings.update(swipeTabs: value)),
        SwitchListTile(
          secondary: const Icon(Icons.speed_outlined),
          title: const Text('حالت سبک برای گوشی‌های ضعیف‌تر'),
          subtitle: const Text('افکت تاری اعلان‌های داخل برنامه را کاهش می‌دهد و مصرف گرافیکی را کم می‌کند.'),
          value: settings.reduceEffects,
          onChanged: (value) => settings.update(reduceEffects: value)),
      ]),
      SettingsGroup(title: 'شخصی‌سازی ظاهر و فونت', children: [
        Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SwitchListTile(title: const Text('رنگ پس‌زمینهٔ گوشی'), subtitle: const Text('رنگ هماهنگ با تصویر زمینه در اندروید ۱۲ و بالاتر'),
            value: settings.useWallpaper, onChanged: (value) async {
              if (!await settings.selectWallpaper(value) && context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('رنگ سیستمی روی این گوشی در دسترس نیست.')));
              }
            }),
          const Text('رنگ برنامه'),
          const SizedBox(height: 10),
          Wrap(spacing: 12, runSpacing: 10, children: [
            for (var i = 0; i < palettes.length; i++)
              InkWell(
                customBorder: const CircleBorder(),
                onTap: () => settings.update(palette: i),
                child: CircleAvatar(radius: 20, backgroundColor: palettes[i],
                  child: i == settings.palette ? const Icon(Icons.check_rounded, color: Colors.white) : null)),
          ]),
          const SizedBox(height: 18),
          const Text('حالت نمایش'),
          const SizedBox(height: 10),
          SizedBox(width: double.infinity, child: SegmentedButton<ThemeMode>(
            segments: const [
              ButtonSegment(value: ThemeMode.system, label: Text('خودکار')),
              ButtonSegment(value: ThemeMode.light, label: Text('روشن')),
              ButtonSegment(value: ThemeMode.dark, label: Text('تاریک')),
            ],
            selected: {settings.mode},
            onSelectionChanged: (v) => settings.update(mode: v.first))),
          const SizedBox(height: 12),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('حالت شب هوشمند بر اساس ساعت'),
            subtitle: const Text('با رسیدن به ساعت مشخص، تم خودکار تغییر می‌کند؛ زمان‌بندی فقط روی گوشی است.'),
            secondary: const Icon(Icons.nights_stay_outlined),
            value: settings.autoNight,
            onChanged: (v) => settings.update(autoNight: v)),
          if (settings.autoNight) ...[
            ListTile(
              title: const Text('شروع حالت شب'),
              trailing: Text('${settings.nightStart ~/ 60}:${(settings.nightStart % 60).toString().padLeft(2, '0')}'),
              onTap: () async { final v = await _pickTime(context, settings.nightStart); if (v != null) settings.update(nightStart: v); }),
            ListTile(
              title: const Text('پایان حالت شب'),
              trailing: Text('${settings.nightEnd ~/ 60}:${(settings.nightEnd % 60).toString().padLeft(2, '0')}'),
              onTap: () async { final v = await _pickTime(context, settings.nightEnd); if (v != null) settings.update(nightEnd: v); }),
          ],
          const SizedBox(height: 16),
          const Text('قلم برنامه'),
          const SizedBox(height: 8),
          SizedBox(width: double.infinity, child: SegmentedButton<int>(
            segments: const [
              ButtonSegment(value: 0, label: Text('وزیرمتن')),
              ButtonSegment(value: 1, label: Text('قلم گوشی')),
              ButtonSegment(value: 2, label: Text('نسخ')),
            ],
            selected: {settings.fontChoice},
            onSelectionChanged: (value) => settings.update(fontChoice: value.first))),
          const SizedBox(height: 16),
          Text('اندازه متن برنامه: ${Jalali.digits((settings.scale * 100).round())}٪'),
          Slider(value: settings.scale, min: 1.0, max: 1.5, divisions: 10, onChanged: (v) => settings.update(scale: v)),
        ])),
      ]),
    ],
  );
}

// ───────────── notifications ─────────────

class NotificationSettingsPage extends StatelessWidget {
  final AppStore store;
  final AppSettings settings;
  const NotificationSettingsPage({super.key, required this.store, required this.settings});

  String _fmt(int minutes) => Jalali.digits('${(minutes ~/ 60).toString().padLeft(2, '0')}:${(minutes % 60).toString().padLeft(2, '0')}');

  Future<int?> _pick(BuildContext context, int minutes) async {
    final t = await showTimePicker(context: context, initialTime: TimeOfDay(hour: minutes ~/ 60, minute: minutes % 60),
      cancelText: 'انصراف', confirmText: 'تأیید');
    return t == null ? null : t.hour * 60 + t.minute;
  }

  @override
  Widget build(BuildContext context) => _Page(
    title: 'اعلان‌ها و صدا',
    listenable: settings,
    children: (context) {
      final scheme = Theme.of(context).colorScheme;
      return [
        SettingsGroup(title: 'پیام‌های دریافتی', children: [
          SwitchListTile(
            secondary: Icon(Icons.mark_chat_unread_outlined, color: scheme.primary),
            title: const Text('اعلان دریافت پیامک'),
            value: settings.notifyIncoming, onChanged: (v) => settings.update(notifyIncoming: v)),
          SwitchListTile(
            secondary: Icon(Icons.short_text_rounded, color: scheme.primary),
            title: const Text('نمایش متن پیام در اعلان'),
            value: settings.notifyPreview, onChanged: (v) => settings.update(notifyPreview: v)),
          ListTile(leading: Icon(Icons.music_note_outlined, color: scheme.primary),
            title: const Text('صدا و لرزش پیام دریافتی'), subtitle: const Text('انتخاب آهنگ دلخواه در تنظیمات اندروید'),
            trailing: const Icon(Icons.chevron_left_rounded), onTap: () => SmsBridge.openNotificationChannel('incoming')),
          ListTile(leading: Icon(Icons.auto_awesome_outlined, color: scheme.primary),
            title: const Text('ظاهر اعلان شیشه‌ای و پاسخ سریع'),
            subtitle: const Text('کارت بالای صفحه، رنگ و پاسخ‌های آماده'),
            trailing: const Icon(Icons.chevron_left_rounded),
            onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (_) => NotificationStyleScreen(settings: settings)))),
        ]),
        SettingsGroup(title: 'ساعت سکوت', children: [
          SwitchListTile(
            secondary: Icon(Icons.bedtime_outlined, color: scheme.primary),
            title: const Text('بی‌صدا در ساعات استراحت'),
            subtitle: Text('${_fmt(settings.quietStart)} تا ${_fmt(settings.quietEnd)} — اعلان‌ها بی‌صدا نمایش داده می‌شوند'),
            value: settings.quietHours, onChanged: (v) => settings.update(quietHours: v)),
          if (settings.quietHours) ...[
            ListTile(leading: const Icon(Icons.nights_stay_outlined), title: const Text('شروع'),
              trailing: Text(_fmt(settings.quietStart)),
              onTap: () async { final m = await _pick(context, settings.quietStart); if (m != null) settings.update(quietStart: m); }),
            ListTile(leading: const Icon(Icons.wb_sunny_outlined), title: const Text('پایان'),
              trailing: Text(_fmt(settings.quietEnd)),
              onTap: () async { final m = await _pick(context, settings.quietEnd); if (m != null) settings.update(quietEnd: m); }),
          ],
        ]),
        SettingsGroup(title: 'دسترسی اعلان', children: [
          ListTile(leading: Icon(Icons.settings_applications_outlined, color: scheme.primary),
            title: const Text('تنظیمات اعلان اندروید'), trailing: const Icon(Icons.chevron_left_rounded),
            onTap: SmsBridge.openNotificationSettings),
          ListTile(
            leading: Icon(Icons.phone_android_outlined, color: scheme.primary),
            title: const Text('راهنمای باتری و پس‌زمینهٔ این گوشی'),
            subtitle: const Text('شیائومی، هواوی، آنر، سامسونگ و دیگر گوشی‌ها'),
            trailing: const Icon(Icons.chevron_left_rounded),
            onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (_) => BatteryGuideScreen(store: store)))),
        ]),
      ];
    },
  );
}

// ───────────── privacy ─────────────

class PrivacySettingsPage extends StatelessWidget {
  final AppStore store;
  final AppSettings settings;
  const PrivacySettingsPage({super.key, required this.store, required this.settings});
  @override
  Widget build(BuildContext context) => _Page(
    title: 'حریم خصوصی و امنیت',
    listenable: Listenable.merge([store, settings]),
    children: (context) {
      final scheme = Theme.of(context).colorScheme;
      return [
        SettingsGroup(title: 'شفافیت داده‌ها', children: [
          SettingsTile(icon: Icons.policy_outlined, color: scheme.primary,
            title: 'توضیح دسترسی‌ها و حریم خصوصی',
            subtitle: 'پیامک، مخاطبین، اعلان‌ها، ملی‌پیامک و محل نگهداری داده‌ها',
            onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (_) => const PrivacyDisclosurePage()))),
        ]),
        SettingsGroup(title: 'نمایش', children: [
          SwitchListTile(
            secondary: Icon(Icons.visibility_off_outlined, color: scheme.primary),
            title: const Text('مخفی کردن متن پیام در فهرست و مبالغ'),
            value: settings.hidePreview, onChanged: (v) => settings.update(hidePreview: v)),
        ]),
        if (SmsBridge.supported)
          SettingsGroup(title: 'دسترسی‌ها', children: [
            SettingsTile(icon: Icons.lock_open_rounded, color: scheme.primary, title: 'دسترسی‌های برنامه',
              subtitle: store.permissions.contacts ? 'پیامک، مخاطبان و اعلان' : 'دسترسی مخاطبان داده نشده؛ نام‌ها نمایش داده نمی‌شوند',
              onTap: () async {
                final state = await store.requestPermissions(optional: true);
                if (state.canRead && state.contacts) {
                  store.onNotice?.call('همه دسترسی‌ها فعال است.');
                } else {
                  await SmsBridge.openAppSettings();
                }
              }),
            SettingsTile(icon: Icons.bolt_rounded, color: store.access.complete ? Colors.green : scheme.primary,
              title: 'دسترسی‌های ویژه',
              subtitle: store.access.complete ? 'اعلان، باتری و زمان‌بندی دقیق فعال است' : 'برای دریافت مطمئن پیام‌ها در پس‌زمینه کامل کنید',
              onTap: () => showSpecialAccessSheet(context, store)),
            SettingsTile(icon: Icons.block_rounded, color: scheme.error, title: 'شماره‌های مسدود',
              onTap: SmsBridge.manageBlocked),
          ]),
        const Padding(padding: EdgeInsets.all(12), child: Text(
          'پیام‌یار پیامک‌ها و مخاطبان را خودکار به پشتیبانی نمی‌فرستد. متن گزارش و تصویر اختیاری که تأیید می‌کنید در سایت هنر مردمی ذخیره می‌شوند. بررسی به‌روزرسانی و در صورت استفاده از پنل پیامکی، ارتباط با سرویس ملی‌پیامک نیز به اینترنت نیاز دارد.',
          style: TextStyle(fontSize: 12.5, height: 1.8))),
      ];
    },
  );
}

// ───────────── backup ─────────────

class BackupPage extends StatelessWidget {
  final AppStore store;
  final AppSettings settings;
  const BackupPage({super.key, required this.store, required this.settings});
  @override
  Widget build(BuildContext context) => _Page(
    title: 'پشتیبان پیامک‌ها و تنظیمات',
    listenable: settings,
    children: (context) {
      final scheme = Theme.of(context).colorScheme;
      return [
        SmsBackupSection(store: store),
        const Padding(padding: EdgeInsets.fromLTRB(8, 16, 8, 4), child: Text(
          'پشتیبان تنظیمات جداست و شامل تنظیمات، امضا و پیام‌های آماده شماست؛ متن پیامک‌ها و مخاطبان در آن نیست. '
          'پیش از حذف برنامه یا تعویض گوشی آن را برای خودتان بفرستید و بعد با «بازیابی» برگردانید.',
          style: TextStyle(height: 1.8))),
        SettingsGroup(children: [
          SettingsTile(icon: Icons.ios_share_rounded, color: scheme.primary, title: 'ارسال پشتیبان',
            subtitle: 'از طریق پیام‌رسان یا ایمیل برای خودتان',
            onTap: () async {
              final text = store.exportBackup(settings);
              final shared = await SmsBridge.shareText(text, subject: 'پشتیبان پیام‌یار', title: 'ارسال پشتیبان');
              if (!shared) {
                await Clipboard.setData(ClipboardData(text: text));
                store.onNotice?.call('پشتیبان در حافظه موقت کپی شد.');
              }
            }),
          SettingsTile(icon: Icons.settings_backup_restore_rounded, color: scheme.primary, title: 'بازیابی از متن کپی‌شده',
            subtitle: 'ابتدا متن پشتیبان را کپی کنید',
            onTap: () async {
              final data = await Clipboard.getData('text/plain');
              final ok = await store.importBackup(data?.text ?? '', settings);
              store.onNotice?.call(ok ? 'تنظیمات بازیابی شد.' : 'متن کپی‌شده پشتیبان معتبر پیام‌یار نیست.');
            }),
        ]),
      ];
    },
  );
}
