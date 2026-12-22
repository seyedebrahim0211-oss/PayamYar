import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:payamyar/city_report.dart';
import 'package:payamyar/conversation_logic.dart';
import 'package:payamyar/main.dart';
import 'package:payamyar/sms_bridge.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _report = CityReport(category: 'روشنایی', place: 'خیابان امام، روبه‌روی پارک',
  details: 'چراغ معبر خاموش است', phone: '۰۹۱۲ ۱۲۳ ۴۵۶۷');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('no receiver is guessed; the phone setting wins over the server number', () async {
    expect(await CityReportService.smsNumber(), '');
    await CityReportService.refreshConfig(client: MockClient((_) async =>
      http.Response(jsonEncode({'sms_number': '10001234'}), 200)));
    expect(await CityReportService.smsNumber(), '10001234');
    await CityReportService.saveSmsNumber('۰۹۱۲ ۱۲۳ ۴۵۶۷');
    expect(await CityReportService.smsNumber(), '09121234567');
    await CityReportService.saveSmsNumber('');
    expect(await CityReportService.smsNumber(), '10001234');
  });

  test('incomplete reports are refused and the text names the place', () {
    expect(_report.problem, isNull);
    expect(const CityReport(category: 'سایر', place: '', details: 'خراب است').problem, isNotNull);
    expect(_report.text, contains('خیابان امام'));
    expect(_report.text, isNot(contains('0912')));
    expect(_report.text, isNot(contains('نام:')));
    expect(_report.toJson().containsKey('name'), isFalse);
    const named = CityReport(category: 'سایر', place: 'خیابان امام', details: 'خراب است', name: ' علی\nرضایی ');
    expect(named.text, contains('\nنام: علی رضایی\nشرح: خراب است'));
    expect(named.toJson()['name'], 'علی رضایی');
    const located = CityReport(category: 'سایر', place: '', details: 'خراب است',
      location: CityLocation(35.699738, 51.338097));
    expect(located.problem, isNull);
    expect(located.text, contains('https://maps.google.com/?q=35.69974,51.33810'));
    expect(located.text, isNot(contains('محل:')));
    expect(located.toJson()['lat'], 35.699738);
  });

  test('submit sends the request id and returns the tracking code', () async {
    late Map<String, dynamic> sent;
    final receipt = await CityReportService.submit(_report, requestId: 'abc',
      client: MockClient((request) async {
        expect(request.url.toString(), 'https://honarmardomi.ir/wp-json/payamyar-137/v1/reports');
        sent = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response(jsonEncode({'code': '137-12', 'duplicate': true}), 201);
      }));
    expect(receipt.code, '137-12');
    expect(receipt.duplicate, isTrue);
    expect(sent['request_id'], 'abc');
    expect(sent['phone'], '09121234567');
  });

  test('an inactive server is distinguished from a network failure', () async {
    await expectLater(CityReportService.submit(_report, requestId: 'a',
      client: MockClient((_) async => http.Response('{}', 404))), throwsA(isA<CityServiceMissing>()));
    await expectLater(CityReportService.submit(_report, requestId: 'a',
      client: MockClient((_) async => http.Response('{}', 500))), throwsStateError);
  });

  test('the status is read with the private key and kept when offline', () async {
    await CityReportService.remember('137-12', 'روشنایی', 'ab' * 16);
    expect((await CityReportService.saved()).single.statusLabel, 'ثبت شد');
    final fresh = await CityReportService.refreshStatuses(client: MockClient((request) async {
      expect(request.url.path, endsWith('/reports/12'));
      expect(request.url.query, isEmpty);
      expect(request.headers['X-PayamYar-Report'], 'ab' * 16);
      return http.Response.bytes(utf8.encode(jsonEncode({'status': 'review', 'note': 'اکیپ اعزام شد'})), 200);
    }));
    expect(fresh.single.statusLabel, 'در حال بررسی');
    expect(fresh.single.note, 'اکیپ اعزام شد');
    final offline = await CityReportService.refreshStatuses(
      client: MockClient((_) async => throw http.ClientException('offline')));
    expect(offline.single.status, 'review');
  });

  test('invisible direction marks do not make a phone number invalid', () {
    expect(SmsBridge.normalizeNumber('\u202A+989121234567\u202C'), '+989121234567');
    expect(ConversationLogic.normalize('\u202A+98 912 123 4567\u202C'), '09121234567');
  });

  testWidgets('the pinned card opens the report form with both modes', (tester) async {
    await tester.pumpWidget(const PayamYar());
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('city-137-card')));
    await tester.pumpAndSettle();
    expect(find.text('پیامکی'), findsOneWidget);
    expect(find.text('ارسال دستی با بله یا ایتا'), findsNothing);
    await tester.tap(find.text('اینترنتی'));
    await tester.pumpAndSettle();
    final form = find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down).last;
    await tester.scrollUntilVisible(find.text('افزودن موقعیت من'), 150, scrollable: form);
    await tester.scrollUntilVisible(find.text('شماره تماس برای پیگیری (اختیاری)'), 150, scrollable: form);
    expect(find.text('افزودن عکس خرابی', skipOffstage: false), findsOneWidget);
  });
}
