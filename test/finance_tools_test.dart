import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:payamyar/app_store.dart';
import 'package:payamyar/bank_template.dart';
import 'package:payamyar/bill_logic.dart';
import 'package:payamyar/budget_logic.dart';
import 'package:payamyar/finance_alerts.dart';
import 'package:payamyar/finance_logic.dart';
import 'package:payamyar/message_logic.dart';
import 'package:payamyar/report_logic.dart';
import 'package:payamyar/screens/city_report_screen.dart';
import 'package:payamyar/screens/finance_tools.dart';
import 'package:payamyar/screens/sms_backup_section.dart';
import 'package:shared_preferences/shared_preferences.dart';

// 2026-12-19 is 1405/09/28.
final now = DateTime(2026, 12, 19, 12);
MessageRecord sms(String sender, String body, {DateTime? at}) => MessageRecord(sender: sender, body: body, date: at ?? now);
List<Bill> bills(String body, {String sender = 'BankMellat', DateTime? at}) => BillLogic.extract([sms(sender, body, at: at)], now);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('a bank sample keeps the layout and nothing personal', () {
    const body = 'علی رضایی گرامی\nحساب۱۲۳۴۵۶ برداشت:500,000-\nمانده:1,234,567\n05/09/28-10:20\nفروشگاه کوروش bankmellat.ir/x?id=77';
    final sample = BankTemplate.redact(body);
    expect(sample, contains('حساب999999 برداشت:999,999-\nمانده:9,999,999\n99/99/99-99:99'));
    expect(sample, isNot(matches(RegExp('[0-8۰-۹]'))));
    for (final secret in ['علی', 'رضایی', 'کوروش', 'mellat']) {
      expect(sample, isNot(contains(secret)));
    }
    expect(BankTemplate.redact('کارت 6037xxxx1234 موجودي'), 'کارت 9999xxxx9999 موجودي');
  });

  test('a bank whose balance could not be read is offered for a sample', () {
    final odd = sms('BankMellat', 'مانده: 12 هزار تومان');
    final report = buildReportAt([odd, sms('BankMelli', 'حساب 7788\nمانده 4,000,000')], now.add(const Duration(minutes: 1)));
    expect(report.unread.map((u) => u.bank), ['بانک ملت']);
    expect(report.balances.single.body, contains('4,000,000'));
  });

  test('due dates in the usual layouts', () {
    for (final (body, title, due, amount) in [
      ('قسط وام شما به مبلغ 5,000,000 ریال سررسید 1405/10/05', 'قسط بانک ملت', DateTime(2026, 12, 26), 500000),
      ('مشتری گرامی، مهلت پرداخت قسط ۵ دی ماه ۱۴۰۵ است.', 'قسط بانک ملت', DateTime(2026, 12, 26), null),
      ('قبض برق دوره 1405/07/01 تا 1405/09/01 مبلغ 850,000 ریال مهلت پرداخت: 05/10/05', 'قبض برق', DateTime(2026, 12, 26), 85000),
      ('سررسید قسط شما فردا است. مبلغ: 300,000 تومان', 'قسط بانک ملت', DateTime(2026, 12, 20), 300000),
    ]) {
      final bill = bills(body).single;
      expect((bill.title, bill.due, bill.amountTomans), (title, due, amount), reason: body);
    }
  });

  test('a month without a year rolls into the next year', () {
    final late = DateTime(2027, 3, 10);
    final found = BillLogic.extract([sms('BankMellat', 'سررسید قسط: 5 فروردین', at: late)], late);
    expect(found.single.due, DateTime(2027, 3, 25));
  });

  test('paid, advertising, personal and old messages give no reminder', () {
    expect(bills('قسط شما به مبلغ 5,000,000 ریال در 1405/09/28 پرداخت شد'), isEmpty);
    expect(bills('فروش قسطی با تخفیف تا 1405/10/05', sender: 'Shop'), isEmpty);
    expect(bills('سررسید قسط شما 1405/10/05', sender: '09121234567'), isEmpty);
    expect(bills('قبض برق مهلت پرداخت 1405/06/05', at: DateTime(2026, 8, 20)), isEmpty);
    expect(bills('قسط شما ثبت شد. تاریخ 1405/13/40'), isEmpty);
  });

  test('repeated reminders are one bill and a later payment removes it', () {
    const text = 'قسط وام مبلغ 5,000,000 ریال سررسید 1405/10/05';
    final rows = [
      sms('BankMellat', text, at: now.subtract(const Duration(days: 3))),
      sms('BankMellat', 'یادآوری: قسط سررسید 1405/10/05', at: now.subtract(const Duration(days: 1))),
    ];
    expect(BillLogic.extract(rows, now).single.amountTomans, 500000);
    expect(BillLogic.extract([...rows, sms('BankMellat', 'قسط مبلغ 5,000,000 ریال پرداخت شد')], now), isEmpty);
  });

  test('budget counts the Jalali month', () {
    final s = BudgetLogic.status(1000000, 850000, now);
    expect((s.level, s.daysLeft, s.remaining, s.projected), (80, 2, 150000, 910714));
    expect(BudgetLogic.status(1000000, 1000000, now).level, 100);
    expect(BudgetLogic.status(1000000, 100, DateTime(2026, 12, 22)).projected, isNull);
  });

  test('only spending far above the usual is unusual', () {
    FinanceEntry out(int tomans, int daysAgo) => FinanceEntry(FinanceKind.withdrawal, tomans, 'BankMellat', now.subtract(Duration(days: daysAgo)));
    final usual = [for (var d = 10; d < 30; d++) out(100000 + d, d)];
    expect(BudgetLogic.unusual([...usual, out(900000, 1)], now), hasLength(1));
    expect(BudgetLogic.unusual([...usual, out(300000, 1)], now), isEmpty);
    // Rent is large but comes every month.
    expect(BudgetLogic.unusual([...usual, out(5000000, 31), out(5000000, 1)], now), isEmpty);
    expect(BudgetLogic.unusual([out(900000, 1)], now), isEmpty);
  });

  test('each budget warning is shown once and never without a budget', () async {
    final report = buildReportAt([sms('BankMellat', 'حساب 5566\nبرداشت 9,000,000\nمانده 2,000,000')], now.add(const Duration(minutes: 1)));
    expect(await FinanceAlerts.check(report, now), isNull);
    await FinanceAlerts.setBudget(1000000);
    expect(await FinanceAlerts.check(report, now), contains('۸۰٪'));
    expect(await FinanceAlerts.check(report, now), isNull);
    await FinanceAlerts.setBudget(500000);
    expect(await FinanceAlerts.check(report, now), contains('گذشت'));
  });

  test('paid bills and a switched-off reminder leave Android nothing to show', () async {
    final all = bills('قسط وام مبلغ 5,000,000 ریال سررسید 1405/10/05');
    Future<String?> stored() async => (await SharedPreferences.getInstance()).getString('bills_v1');
    await FinanceAlerts.syncBills(all);
    expect(await stored(), contains('"due":"2026-12-26"'));
    await FinanceAlerts.setDone(all.single, true, all);
    expect(await stored(), '[]');
    await FinanceAlerts.setDone(all.single, false, all);
    await FinanceAlerts.setRemind(false, all);
    expect(await stored(), '[]');
  });

  Widget page(Widget child) => MaterialApp(home: Directionality(textDirection: TextDirection.rtl,
    child: Scaffold(body: SingleChildScrollView(child: child))));

  testWidgets('budget and bills cards work', (tester) async {
    final store = AppStore();
    final report = buildReportAt([
      sms('BankMellat', 'حساب 5566\nبرداشت 9,000,000\nمانده 2,000,000'),
      sms('BankMellat', 'قسط وام مبلغ 5,000,000 ریال سررسید 1405/10/05'),
    ], now.add(const Duration(minutes: 1)));
    await tester.pumpWidget(page(Column(children: [
      BudgetCard(report: report, money: FinanceLogic.formatTomans),
      BillsCard(store: store, bills: report.bills, money: FinanceLogic.formatTomans),
    ])));
    await tester.pumpAndSettle();
    await tester.tap(find.text('تعیین بودجه'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '۱٬۰۰۰٬۰۰۰');
    await tester.tap(find.text('ذخیره'));
    await tester.pumpAndSettle();
    expect(await FinanceAlerts.budget(), 1000000);
    expect(find.textContaining('۹۰٪ خرج شده'), findsOneWidget);
    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();
    expect(await FinanceAlerts.doneBills(), {report.bills.single.id});
    expect(tester.takeException(), isNull);
    store.dispose();
  });

  testWidgets('the sample is shown before it is sent', (tester) async {
    final store = AppStore();
    await tester.pumpWidget(page(Builder(builder: (context) => TextButton(
      onPressed: () => reportBankSample(context, store, bank: 'بانک ملت', sender: 'BankMellat', body: 'علی مانده 1,234'),
      child: const Text('open')))));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('… مانده 9,999'), findsOneWidget);
    await tester.tap(find.text('انصراف'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    store.dispose();
  });

  testWidgets('a backup password is long, repeated and the same on every keyboard', (tester) async {
    String? password;
    await tester.pumpWidget(page(Builder(builder: (context) => TextButton(
      onPressed: () async => password = await showDialog<String>(context: context,
        builder: (_) => const BackupPasswordDialog(create: true)),
      child: const Text('open')))));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '1234567');
    await tester.tap(find.text('ادامه'));
    await tester.pumpAndSettle();
    expect(find.text('رمز باید دست‌کم ۸ نویسه باشد.'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, '۱۲۳۴۵۶۷۸');
    await tester.tap(find.text('ادامه'));
    await tester.pumpAndSettle();
    expect(find.text('دو رمز یکسان نیستند.'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, '12345678');
    await tester.tap(find.text('ادامه'));
    await tester.pumpAndSettle();
    expect(password, '12345678');
  });

  testWidgets('the 137 page itself says it is a trial', (tester) async {
    final store = AppStore();
    await tester.pumpWidget(MaterialApp(home: CityReportScreen(store: store)));
    await tester.pump();
    expect(find.text('سامانه ۱۳۷ شهرداری (آزمایشی)'), findsOneWidget);
    store.dispose();
  });
}
