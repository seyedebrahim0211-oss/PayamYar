import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../app_channel.dart';
import '../app_store.dart';
import '../brand_mark.dart';
import '../sms_bridge.dart';
import 'home_screen.dart' show UpdateBanner;
import 'privacy_disclosure_screen.dart';

/// First-run activation follows the system role request with SMS permissions.
class OnboardingScreen extends StatefulWidget {
  final AppStore store;
  const OnboardingScreen({super.key, required this.store});
  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> with WidgetsBindingObserver {
  bool busy = false;
  bool denied = false;
  bool roleDenied = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    store.resumePendingUpdate();
    if (!busy) _checkActivation();
  }

  Future<void> _checkActivation() async {
    await store.checkPermissions();
    if (!mounted) return;
    final permissions = store.permissions;
    if (permissions.isDefault && permissions.canRead && permissions.canSend) {
      await store.finishOnboarding();
      await store.refresh();
    }
  }

  AppStore get store => widget.store;
  // Google Play requires the default SMS role *before* requesting restricted SMS access.
  bool get permissionStep => store.permissions.isDefault && (!store.permissions.canRead || !store.permissions.canSend);

  Future<void> _grant() async {
    setState(() => busy = true);
    try {
      final state = await store.requestPermissions();
      if (mounted) setState(() => denied = !state.canRead || !state.canSend);
      if (state.canRead && state.canSend && state.isDefault) await store.finishOnboarding();
    } catch (_) {
      if (mounted) setState(() => denied = true);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _makeDefault() async {
    setState(() => busy = true);
    try {
      await store.requestDefault();
      await _checkActivation();
    } catch (_) {
      // Keep the system settings link available if the request could not open.
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
          roleDenied = !store.permissions.isDefault;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final String title, body, action;
    if (!store.available) {
      title = 'پیامک در این دستگاه در دسترس نیست';
      body = 'برای فعال‌سازی پیام‌یار، دستگاه باید قابلیت ارسال و دریافت پیامک داشته باشد.';
      action = 'بررسی دوباره';
    } else if (permissionStep) {
      title = denied ? 'دسترسی لازم است' : 'به پیام‌یار خوش آمدید';
      body = denied
          ? 'بدون دسترسی پیامک، پیام‌یار نمی‌تواند پیام‌های گوشی را نمایش دهد. دوباره «اجازه دادن» را بزنید یا از تنظیمات گوشی، دسترسی پیامک را برای پیام‌یار روشن کنید.'
          : 'دسترسی پیامک برای خواندن، دریافت و ارسال پیام‌ها و دسترسی تلفن برای انتخاب سیم‌کارت استفاده می‌شود. اعلان‌ها و مخاطبین را می‌توانید بعداً در تنظیمات پیام‌یار فعال کنید.';
      action = denied ? 'اجازه دادن دوباره' : 'اجازه دسترسی';
    } else {
      title = roleDenied ? 'نقش پیامک فعال نشد' : 'پیام‌یار را فعال کنید';
      body = roleDenied
          ? 'اندروید درخواست نقش پیامک را تأیید نکرد. از «برنامه‌های پیش‌فرض گوشی» وضعیت پیام‌یار را بررسی کنید. اگر سیستم نصب فعلی را محدود کرده است، نسخهٔ رسمی را از منبع انتشار پیام‌یار دریافت کنید.'
          : 'پیام‌یار را در پنجرهٔ اندروید به‌عنوان برنامهٔ پیش‌فرض پیامک انتخاب کنید تا دسترسی پیامک فعال شود.';
      action = 'انتخاب پیام‌رسان پیش‌فرض';
    }
    return Scaffold(
      // Scrollable so small phones and large text never overflow or push the
      // main button off screen; on tall screens the Spacers still fill the height.
      body: SafeArea(
        child: LayoutBuilder(builder: (context, box) => SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 12, 24, 16),
          child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: (box.maxHeight - 28).clamp(0.0, double.infinity).toDouble()),
          child: IntrinsicHeight(child: Column(children: [
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              _Dot(active: permissionStep, color: scheme.primary),
              const SizedBox(width: 6),
              _Dot(active: !permissionStep, color: scheme.primary),
            ]),
            const SizedBox(height: 18),
            const PayamYarLogotype(height: 48, tagline: true),
            const Spacer(),
            SizedBox(width: 260, height: 210, child: CustomPaint(painter: OnboardingArt(outlineColor: scheme.onSurface))),
            const SizedBox(height: 28),
            Text(title, textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
            const SizedBox(height: 14),
            Text(body, textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyLarge?.copyWith(color: scheme.onSurfaceVariant, height: 1.8)),
            const Spacer(),
            FilledButton(
              onPressed: busy ? null : !store.available ? _checkActivation
                  : permissionStep ? _grant : _makeDefault,
              child: busy
                  ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5))
                  : Text(action),
            ),
            TextButton.icon(
              onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => const PrivacyDisclosurePage())),
              icon: const Icon(Icons.privacy_tip_outlined),
              label: const Text('دسترسی‌ها و حریم خصوصی چگونه کار می‌کنند؟'),
            ),
            const SizedBox(height: 6),
            if (permissionStep && denied)
              TextButton(onPressed: SmsBridge.openAppSettings, child: const Text('باز کردن تنظیمات گوشی'))
            else if (!permissionStep && store.available)
              TextButton(
                onPressed: busy ? null : () async {
                  if (!await SmsBridge.openDefaultSmsSettings()) await SmsBridge.openAppSettings();
                },
                child: const Text('برنامه‌های پیش‌فرض گوشی'),
              )
            else
              const SizedBox(height: 48),
            if (AppChannel.inAppUpdates && store.update != null && !store.updateDismissed)
              UpdateBanner(store: store)
            else if (AppChannel.inAppUpdates)
              TextButton.icon(
                onPressed: busy ? null : () async {
                  final available = await store.checkForUpdate(manual: true);
                  if (!available && !store.updateCheckFailed && mounted) {
                    store.onNotice?.call('نسخهٔ جدیدی در دسترس نیست.');
                  }
                },
                icon: const Icon(Icons.system_update_rounded),
                label: const Text('بررسی به‌روزرسانی'),
              ),
          ])),
        ))),
      ),
    );
  }
}

class _Dot extends StatelessWidget {
  final bool active;
  final Color color;
  const _Dot({required this.active, required this.color});
  @override
  Widget build(BuildContext context) => AnimatedContainer(
    duration: const Duration(milliseconds: 250),
    width: active ? 22 : 8,
    height: 8,
    decoration: BoxDecoration(
      color: active ? color : color.withValues(alpha: .25),
      borderRadius: BorderRadius.circular(8)),
  );
}

/// PayamYar's own onboarding illustration: a phone with the message emblem, two cards and confetti.
class OnboardingArt extends CustomPainter {
  /// Outline ink; callers pass the theme's onSurface so the drawing stays
  /// visible on the dark background (a fixed near-black vanished in dark mode).
  final Color outlineColor;
  const OnboardingArt({this.outlineColor = const Color(0xFF1B2B30)});

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final cx = w / 2, cy = h / 2 + 6;
    final outline = Paint()
      ..color = outlineColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4
      ..strokeJoin = StrokeJoin.round;

    void card(double dx, double angle, Color color) {
      canvas.save();
      canvas.translate(cx + dx, cy - 6);
      canvas.rotate(angle);
      final r = RRect.fromRectAndRadius(const Rect.fromLTWH(-38, -58, 76, 112), const Radius.circular(12));
      canvas.drawRRect(r, Paint()..color = color);
      canvas.drawRRect(r, outline);
      canvas.restore();
    }

    card(-46, -0.32, const Color(0xFFF4B740));
    card(46, 0.28, const Color(0xFFE76F51));

    final phone = RRect.fromRectAndRadius(
      Rect.fromCenter(center: Offset(cx, cy + 10), width: 96, height: 150), const Radius.circular(16));
    canvas.drawRRect(phone, Paint()..color = Colors.white);
    canvas.drawRRect(phone, outline);
    final screen = RRect.fromRectAndRadius(
      Rect.fromCenter(center: Offset(cx, cy + 4), width: 76, height: 104), const Radius.circular(8));
    canvas.drawRRect(screen, Paint()..color = const Color(0xFF14B3B0));
    canvas.drawLine(Offset(cx - 12, cy + 74), Offset(cx + 12, cy + 74), outline..strokeWidth = 3);

    canvas.drawCircle(Offset(cx, cy + 4), 27, Paint()..color = Colors.white);
    final bubble = Paint()
      ..color = const Color(0xFF087F81)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.2
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;
    final b = Path()
      ..moveTo(cx - 14, cy - 6)
      ..quadraticBezierTo(cx - 14, cy - 11, cx - 9, cy - 11)
      ..lineTo(cx + 9, cy - 11)
      ..quadraticBezierTo(cx + 14, cy - 11, cx + 14, cy - 6)
      ..lineTo(cx + 14, cy + 6)
      ..quadraticBezierTo(cx + 14, cy + 11, cx + 9, cy + 11)
      ..lineTo(cx - 3, cy + 11)
      ..lineTo(cx - 9, cy + 18)
      ..lineTo(cx - 9, cy + 11)
      ..quadraticBezierTo(cx - 14, cy + 11, cx - 14, cy + 6)
      ..close();
    canvas.drawPath(b, bubble);
    final gold = Paint()
      ..color = const Color(0xFFE0A526)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(cx - 6, cy + 5), Offset(cx + 9, cy - 7), gold);

    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.4
      ..strokeCap = StrokeCap.round;
    void triangle(Offset c, double s, Color color) {
      final p = Path()
        ..moveTo(c.dx, c.dy - s)
        ..lineTo(c.dx + s, c.dy + s * .8)
        ..lineTo(c.dx - s, c.dy + s * .8)
        ..close();
      canvas.drawPath(p, stroke..color = color);
    }
    void cross(Offset c, double s, Color color, {bool plus = false}) {
      stroke.color = color;
      if (plus) {
        canvas.drawLine(c.translate(-s, 0), c.translate(s, 0), stroke);
        canvas.drawLine(c.translate(0, -s), c.translate(0, s), stroke);
      } else {
        canvas.drawLine(c.translate(-s, -s), c.translate(s, s), stroke);
        canvas.drawLine(c.translate(s, -s), c.translate(-s, s), stroke);
      }
    }

    cross(Offset(w * .18, h * .14), 6, const Color(0xFF1B2B30));
    cross(Offset(w * .45, h * .07), 7, const Color(0xFF1B2B30), plus: true);
    canvas.drawCircle(Offset(w * .62, h * .1), 5, stroke..color = const Color(0xFF1B2B30));
    triangle(Offset(w * .84, h * .17), 8, const Color(0xFFF4B740));
    triangle(Offset(w * .06, h * .5), 7, const Color(0xFF14B3B0));
    triangle(Offset(w * .95, h * .66), 6, const Color(0xFF1B2B30));
    canvas.drawCircle(Offset(w * .4, h * .2), 6, stroke..color = const Color(0xFF14B3B0));
    canvas.drawArc(Rect.fromCircle(center: Offset(w * .93, h * .33), radius: 12), -math.pi * .9, math.pi * .5, false,
      stroke..color = const Color(0xFF14B3B0));
    canvas.drawArc(Rect.fromCircle(center: Offset(w * .1, h * .78), radius: 12), math.pi * .1, math.pi * .5, false,
      stroke..color = const Color(0xFFF4B740));
  }

  @override
  bool shouldRepaint(covariant OnboardingArt oldDelegate) => oldDelegate.outlineColor != outlineColor;
}
