import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:payamyar/app_store.dart';
import 'package:payamyar/city_report.dart';
import 'package:payamyar/conversation_logic.dart';
import 'package:payamyar/design/tokens.dart';
import 'package:payamyar/main.dart';
import 'package:payamyar/message_logic.dart';
import 'package:payamyar/screens/city_report_screen.dart';
import 'package:payamyar/sms_bridge.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _report = CityReport(category: 'روشنایی', place: 'خیابان امام، روبه‌روی پارک',
  details: 'چراغ معبر خاموش است', phone: '۰۹۱۲ ۱۲۳ ۴۵۶۷');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test('city hints never force an unsupported category',(){
    expect(CityReportService.suggestCategory(['Unknown','Street light']),'روشنایی');
    expect(CityReportService.suggestCategory(['unknown']),isNull);
    expect(CityReportService.suggestCategory(['Tree']),'فضای سبز');
  });
  test('reopened reports refresh even after an approved repair photo',()async{
    await CityReportService.remember('137-976','روشنایی',CityReportService.newRequestId());
    final done=await CityReportService.refreshStatuses(client:MockClient((_)async=>http.Response('{"status":"done","after":true}',200)));
    expect(done.single.settled,isTrue);
    final open=await CityReportService.refreshStatuses(client:MockClient((_)async=>http.Response('{"status":"review","after":false}',200)));
    expect(open.single.status,'review');
    expect(open.single.after,isFalse);
  });


  test('the receiver comes only from the site; an older number typed on the phone is dropped', () async {
    SharedPreferences.setMockInitialValues({'city137_sms_number': '09121234567'});
    expect(await CityReportService.smsNumber(), '');
    expect(await CityReportService.onlineOpen(), isFalse);
    await CityReportService.refreshConfig(client: MockClient((_) async =>
      http.Response(jsonEncode({'enabled': true, 'sms_number': '10001234'}), 200)));
    expect(await CityReportService.smsNumber(), '10001234');
    expect(await CityReportService.onlineOpen(), isTrue);
    expect((await SharedPreferences.getInstance()).containsKey('city137_sms_number'), isFalse);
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

  test('a sent report is read back exactly, also from the older text', () {
    const report = CityReport(category: 'روشنایی', place: 'خیابان\nامام', details: 'خاموش است\nنام: ساختگی',
      name: 'علی', location: CityLocation(33.86775, 57.42466));
    expect(report.text, startsWith('گزارش ۱۳۷\nنوع: روشنایی\n'));
    final read = CityReportText(report.text);
    expect([read.field('نوع'), read.field('محل'), read.field('نام'), read.field('شرح')],
      ['روشنایی', 'خیابان امام', 'علی', 'خاموش است\nنام: ساختگی']);
    expect(read.mapLink, 'https://maps.google.com/?q=33.86775,57.42466');
    expect(CityReportText.isReport(report.text), isTrue);
    expect(CityReportText.isReport('گزارش ۱۳۷ (آزمایشی)\nنوع: سایر\nشرح: خراب'), isTrue);
    expect(CityReportText.isReport('گزارش ۱۳۷ رسید؟'), isFalse);
    expect(const CityReportText('گزارش ۱۳۷\nنوع: سایر\nنقشه: https://evil.example/?q=1,2\nشرح: خراب').mapLink, isNull);
    expect(const CityReportText('گزارش ۱۳۷\nنوع: سایر\nشرح: خراب\nنام: ساختگی').field('نام'), '');
    expect(const CityReport(category: '', place: 'خیابان امام', details: 'خراب است').problem, contains('نوع'));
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
    await CityReportService.remember('137-12', 'روشنایی', 'ab' * 16, text: _report.text);
    expect((await CityReportService.saved()).single.statusLabel, 'ثبت شد');
    final fresh = await CityReportService.refreshStatuses(client: MockClient((request) async {
      expect(request.url.path, endsWith('/reports/12'));
      expect(request.url.query, isEmpty);
      expect(request.headers['X-PayamYar-Report'], 'ab' * 16);
      return http.Response.bytes(utf8.encode(jsonEncode({'status': 'review', 'note': 'اکیپ اعزام شد'})), 200);
    }));
    expect(fresh.single.statusLabel, 'در حال بررسی');
    expect(fresh.single.note, 'اکیپ اعزام شد');
    expect(fresh.single.text, _report.text);
    final offline = await CityReportService.refreshStatuses(
      client: MockClient((_) async => throw http.ClientException('offline')));
    expect(offline.single.status, 'review');
  });

  test('the repair photo is announced, fetched with the private key and must be a JPEG', () async {
    await CityReportService.remember('137-14', 'روشنایی', 'cd' * 16, text: _report.text);
    final done = await CityReportService.refreshStatuses(client: MockClient((_) async =>
      http.Response(jsonEncode({'status': 'done', 'note': '', 'after': false}), 200)));
    expect(done.single.closed, isTrue);
    expect(done.single.settled, isFalse); // The photo may still come.
    final fresh = (await CityReportService.refreshStatuses(client: MockClient((_) async =>
      http.Response(jsonEncode({'status': 'done', 'note': '', 'after': true}), 200)))).single;
    expect([fresh.after, fresh.settled], [true, true]);
    expect((await CityReportService.saved()).single.after, isTrue);
    final photo = await CityReportService.afterPhoto(fresh, client: MockClient((request) async {
      expect(request.url.path, endsWith('/reports/14/after'));
      expect(request.url.query, isEmpty);
      expect(request.headers['X-PayamYar-Report'], 'cd' * 16);
      return http.Response.bytes([0xFF, 0xD8, 0xFF, 0xE0], 200);
    }));
    expect(photo, isNotNull);
    expect(await CityReportService.afterPhoto(fresh,
      client: MockClient((_) async => http.Response('<html>', 200))), isNull);
  });

  test('invisible direction marks do not make a phone number invalid', () {
    expect(SmsBridge.normalizeNumber('\u202A+989121234567\u202C'), '+989121234567');
    expect(ConversationLogic.normalize('\u202A+98 912 123 4567\u202C'), '09121234567');
  });

  testWidgets('the pinned card opens the form; internet mode follows the site', (tester) async {
    SharedPreferences.setMockInitialValues({'city137_online': true});
    await tester.pumpWidget(const PayamYar());
    await tester.pumpAndSettle();
    expect(find.text('سامانه ۱۳۷ شهرداری بشرویه'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('city-137-card')));
    await tester.pumpAndSettle();
    expect(find.text('پیامکی'), findsOneWidget);
    expect(find.text('افزودن عکس خرابی'), findsOneWidget);
    await tester.tap(find.text('پیامکی'));
    await tester.pumpAndSettle();
    expect(find.text('افزودن عکس خرابی'), findsNothing);
    await tester.tap(find.text('اینترنتی'));
    await tester.pumpAndSettle();
    expect(find.text('افزودن موقعیت من'), findsOneWidget);
    expect(find.text('شماره تماس برای پیگیری (اختیاری)'), findsOneWidget);
    expect(find.text('افزودن عکس خرابی'), findsOneWidget);
    expect(find.text('گرفتن عکس'), findsOneWidget);
    expect(find.byTooltip('شماره دریافت گزارش پیامکی'), findsNothing);
  });

  testWidgets('an SMS report is confirmed, sent to the site number and listed', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 1000);
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({'city137_server_number': '10001234'});
    final store = AppStore();
    addTearDown(store.dispose);
    await tester.pumpWidget(MaterialApp(home: Directionality(textDirection: TextDirection.rtl,
      child: CityReportScreen(store: store))));
    await tester.pumpAndSettle();
    // Both ways are always offered; without a server the user is told, not blocked.
    expect(find.text('پیامکی'), findsOneWidget);
    expect(find.text('اینترنتی'), findsOneWidget);
    await tester.tap(find.text('اینترنتی'));
    await tester.pumpAndSettle();
    expect(find.textContaining('می‌توانید امتحان کنید یا پیامک بفرستید'), findsOneWidget);
    await tester.tap(find.text('پیامکی'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ارسال گزارش با پیامک'));
    await tester.pumpAndSettle();
    expect(find.text('نوع خرابی را انتخاب کنید.'), findsOneWidget);
    await tester.tap(find.text('روشنایی'));
    // Three fields in order: place, description, optional name.
    await tester.enterText(find.byType(TextField).at(0), 'خیابان امام');
    await tester.enterText(find.byType(TextField).at(1), 'چراغ خاموش است');
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ارسال گزارش با پیامک'));
    await tester.pumpAndSettle();
    expect(find.textContaining('10001234'), findsOneWidget);
    await tester.tap(find.text('ارسال'));
    await tester.pumpAndSettle();
    expect(store.messages.first.sender, '10001234');
    final sent = store.messages.first.body;
    final proof = RegExp(r'^گزارش ۱۳۷ PY[a-f0-9]{64}\n');
    expect(sent, matches(proof));
    expect(sent.replaceFirst(proof, 'گزارش ۱۳۷\n'), 'گزارش ۱۳۷\nنوع: روشنایی\nمحل: خیابان امام\nشرح: چراغ خاموش است');
    expect(find.text('گزارش‌های من (۱)'), findsOneWidget);
    await tester.tap(find.text('روشنایی'));
    await tester.pumpAndSettle();
    expect(find.text('چراغ خاموش است'), findsOneWidget);
    expect(find.text('دیدن در گفتگو'), findsOneWidget);
  });

  for (final dark in [false, true]) {
    testWidgets('card and pages fit a small phone (${dark ? 'dark' : 'light'})', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 760);
      addTearDown(tester.view.reset);
      await tester.runAsync(() async {
        final fonts = FontLoader('Vazirmatn')..addFont(rootBundle.load('assets/fonts/Vazirmatn.ttf'));
        final icons = FontLoader('MaterialIcons')..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
        await Future.wait([fonts.load(), icons.load()]);
      });
      SharedPreferences.setMockInitialValues({'city137_server_number': '10001234'});
      final store = AppStore();
      addTearDown(store.dispose);
      final now = DateTime.now();
      String body(String kind, String place) => CityReport(category: kind, place: place, details: 'متن نمونه برای بررسی ظاهر',
        location: const CityLocation(33.86775, 57.42466)).text;
      store.messages = [
        MessageRecord(id: 1, sender: '10001234', body: body('آسفالت و چالهٔ معبر', 'خیابان نمونه، کوچه ۲'), date: now, outgoing: true, type: 2, delivery: 0),
        MessageRecord(id: 2, sender: '10001234', body: body('روشنایی', 'میدان نمونه، روبه‌روی پارک'), date: now.subtract(const Duration(hours: 5)), outgoing: true, type: 2),
        MessageRecord(id: 3, sender: '10001234', body: body('زباله و نظافت', ''), date: now.subtract(const Duration(days: 2)), outgoing: true, type: 5),
      ];
      final boundary = GlobalKey();
      Widget app(Widget home, {double scale = 1}) => RepaintBoundary(key: boundary, child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: STheme.build(brightness: dark ? Brightness.dark : Brightness.light, seed: SColor.teal, fontFamily: 'Vazirmatn'),
        builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
          child: Directionality(textDirection: TextDirection.rtl, child: child!)),
        home: home));
      Future<void> shot(String name) async {
        await tester.runAsync(() => precacheImage(const AssetImage('assets/boshruyeh-municipality.webp'), boundary.currentContext!));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final directory = Platform.environment['PAYAMYAR_PREVIEW_DIR'];
        if (directory == null) return;
        await tester.runAsync(() async {
          final image = await (boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage(pixelRatio: 2);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          image.dispose();
          await Directory(directory).create(recursive: true);
          await File('$directory/City137-$name-${dark ? 'dark' : 'light'}.png').writeAsBytes(bytes!.buffer.asUint8List());
        });
      }

      await tester.pumpWidget(app(Scaffold(body: SafeArea(child: Column(children: [CityReportCard(store: store)])))));
      await shot('card');
      expect(tester.getSize(find.byType(CityReportCard)).height, lessThan(72));
      await tester.pumpWidget(app(CityReportScreen(store: store)));
      await tester.pumpAndSettle();
      await tester.tap(find.text('روشنایی'));
      await shot('form');
      await tester.tap(find.text('گزارش‌های من (۳)'));
      await shot('reports');
      await tester.tap(find.text('آسفالت و چالهٔ معبر'));
      await shot('detail');
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(app(CityReportScreen(store: store), scale: 1.5));
      await shot('form-large-text');
    });
  }
}
