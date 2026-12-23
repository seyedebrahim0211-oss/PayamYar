import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:payamyar/app_store.dart';
import 'package:payamyar/battery_guide.dart';
import 'package:payamyar/device_report.dart';
import 'package:payamyar/error_log.dart';
import 'package:payamyar/main.dart';
import 'package:payamyar/screens/compose_screen.dart';
import 'package:payamyar/send_plan.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('cost is parts times recipients and never guessed', () async {
    final settings = AppSettings();
    final long = 'سلام ' * 20; // 99 characters after trimming: two parts.
    expect(SendPlan.of(long, 200, settings).cost, isNull);
    await settings.update(smsPrice: 12.5);
    final plan = SendPlan.of(long, 200, settings);
    expect([plan.parts, plan.totalParts, plan.cost], [2, 400, 5000]);
    expect(plan.costText, 'حدود ۵٬۰۰۰ تومان');
    expect(const SendPlan(recipients: 200, parts: 1).durationText, 'حدود ۱۴ دقیقه');
    expect(const SendPlan(recipients: 500, parts: 5).durationText, 'حدود ۱ ساعت و ۴۵ دقیقه');
  });

  test('prices are read the way people type them', () {
    expect([for (final raw in ['۱۲٫۵', '12.5', '۱٬۲۰۰', '', '-3', 'abc']) SendPlan.parsePrice(raw)],
      [12.5, 12.5, 1200, 0, null, null]);
  });

  test('quiet hours end in the morning, also after midnight', () async {
    final settings = AppSettings();
    final night = DateTime(2026, 12, 23, 23, 15);
    expect(SendPlan.quietUntil(night, settings), isNull);
    await settings.update(sendQuiet: true);
    expect(SendPlan.quietUntil(night, settings), DateTime(2026, 12, 24, 8));
    expect(SendPlan.quietUntil(DateTime(2026, 12, 24, 2), settings), DateTime(2026, 12, 24, 8));
    expect(SendPlan.quietUntil(DateTime(2026, 12, 24, 8), settings), isNull);
  });

  test('new settings survive a restart and a backup', () async {
    final settings = AppSettings();
    await settings.update(sendQuiet: true, sendQuietStart: 1300, smsPrice: 20, simpleMode: true);
    final again = AppSettings();
    await again.load();
    expect([again.sendQuiet, again.sendQuietStart, again.smsPrice, again.simpleMode], [true, 1300, 20.0, true]);
    expect(again.textScale, 1.3);
  });

  test('an error record keeps the kind and place, never the text', () async {
    final stack = StackTrace.fromString('#0  a (package:payamyar/app_store.dart:12:3)\n#1  b (dart:core/x.dart:1:1)\n'
      '#2  c (package:payamyar/screens/home_screen.dart:40:1)');
    expect(ErrorLog.describe(const FormatException('پیام به 09121234567'), stack),
      'FormatException @ app_store.dart:12 < screens/home_screen.dart:40');
    expect(ErrorLog.describe(PlatformException(code: 'sms', message: '09121234567'), null), 'PlatformException(sms)');
    ErrorLog.record(StateError('09121234567'), stack);
    ErrorLog.record(StateError('09121234567'), stack);
    final saved = await ErrorLog.recent();
    expect(saved.length, 1);
    expect(saved.single.$2, isNot(contains('0912')));
  });

  test('the error report has the phone and version but no number', () {
    final text = DeviceReport.compose(version: '3.3.0 (68)',
      device: {'maker': 'Xiaomi', 'model': 'M2101', 'android': '13', 'sdk': 33, 'exits': ['1000|crash']},
      queue: {'queued': 5, 'reason': ''}, reasons: ['خطا برای +98 912 123 4567', 'خطا برای 09123334444'],
      errors: const [], state: {'پیام‌رسان پیش‌فرض': true});
    expect(text, contains('Xiaomi M2101'));
    expect(text, contains('3.3.0 (68)'));
    expect(text, contains('ارسال ناموفق (2 بار)'));
    expect(text, isNot(contains('4567')));
    expect(text, isNot(contains('4444')));
  });

  test('each maker gets its own battery steps', () {
    expect(BatteryGuide.familyOf('Xiaomi', 'POCO'), 'xiaomi');
    expect(BatteryGuide.familyOf('HUAWEI', 'HONOR'), 'honor');
    expect(BatteryGuide.familyOf('OnePlus', 'OnePlus'), 'oppo');
    expect(BatteryGuide.familyOf('Nokia', 'Nokia'), '');
    expect(BatteryGuide.families.values.every((g) => g.steps.length >= 2), isTrue);
  });

  testWidgets('a broadcast shows its size and cost and can be planned', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 900);
    addTearDown(tester.view.reset);
    final settings = AppSettings();
    await settings.update(smsPrice: 10);
    final store = AppStore(android: false)..settings = settings;
    await tester.pumpWidget(MaterialApp(home: Directionality(textDirection: TextDirection.rtl,
      child: ComposeScreen(store: store, initialTo: '09121234567,09123334444', initialBody: 'دعوت'))));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('compose-send-control')));
    await tester.pumpAndSettle();
    expect(find.text('۱ بخش × ۲ نفر = ۲ پیامک'), findsOneWidget);
    expect(find.textContaining('حدود ۲۰ تومان'), findsWidgets);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('زمان‌بندی'));
    await tester.pumpAndSettle();
    expect(find.byType(DatePickerDialog), findsOneWidget);
    await tester.tap(find.text('انصراف'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('بازگشت'));
    await tester.pumpAndSettle();
    expect(store.messages.where((m) => m.body == 'دعوت'), isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
    store.dispose();
  });

  testWidgets('simple mode shows four large buttons and leads back', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 760);
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({'simpleMode': true});
    await tester.pumpWidget(const PayamYar());
    await tester.pumpAndSettle();
    for (final title in ['پیام‌ها', 'نوشتن پیام', 'مخاطبین', 'گزارش به ۱۳۷']) {
      expect(find.text(title), findsOneWidget);
    }
    expect(find.byType(NavigationBar), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('پیام‌ها'));
    await tester.pumpAndSettle();
    expect(find.text('هنر مردمی'), findsOneWidget);
    expect(find.byType(FilterChip), findsNothing);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('رفتن به حالت کامل'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('رفتن به حالت کامل'));
    await tester.pumpAndSettle();
    expect(find.byType(NavigationBar), findsOneWidget);
  });

  testWidgets('occasional things moved from the inbox to the tools page', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 2000);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const PayamYar());
    await tester.pumpAndSettle();
    expect(find.text('کدهای تأیید'), findsNothing);
    // The chips scroll sideways; the last ones can start outside a narrow screen.
    await tester.scrollUntilVisible(find.text('دسته‌ها'), 80, scrollable: find.descendant(
      of: find.byWidgetPredicate((w) => w is ListView && w.scrollDirection == Axis.horizontal),
      matching: find.byType(Scrollable)).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('دسته‌ها'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('همهٔ دسته‌ها'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ابزارها'));
    await tester.pumpAndSettle();
    for (final title in ['پیام‌های ارسال‌نشده', 'کدهای تأیید', 'بایگانی', 'واژه‌نامه و گویش بشرویه',
        'راهنمای باتری این گوشی', 'ارسال گزارش خطا', 'حالت ساده']) {
      expect(find.text(title), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
  });
}
