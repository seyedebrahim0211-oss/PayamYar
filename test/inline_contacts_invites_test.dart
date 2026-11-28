import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:payamyar/app_store.dart';
import 'package:payamyar/screens/invite_friends_screen.dart';
import 'package:payamyar/screens/message_interactions.dart';

Offset _inlinePosition(WidgetTester tester, String token) {
  final paragraph = tester.renderObject<RenderParagraph>(find.descendant(
    of: find.byType(InteractiveMessageText), matching: find.byType(RichText),
  ));
  final text = paragraph.text.toPlainText(includeSemanticsLabels: false);
  final start = text.indexOf(token);
  expect(start, isNonNegative);
  final box = paragraph.getBoxesForSelection(
    TextSelection(baseOffset: start, extentOffset: start + token.length),
  ).first;
  return paragraph.localToGlobal(box.toRect().center);
}

void main() {
  testWidgets('bare domain opens a card with the HTTPS destination', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(
      body: InteractiveMessageText(text: 'سایت example.ir/page?id=1، امروز'))));
    await tester.tapAt(_inlinePosition(tester, 'example.ir/page?id=1'));
    await tester.pumpAndSettle();
    expect(find.text('https://example.ir/page?id=1'), findsOneWidget);
    expect(find.text('باز کردن در مرورگر'), findsOneWidget);
    expect(find.text('کپی آدرس'), findsOneWidget);
  });

  testWidgets('phone number in an SMS opens action card without sending', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(body: Center(
        child: InteractiveMessageText(text: 'شماره: 09100000000'),
      )),
    ));
    await tester.pumpAndSettle();
    await tester.tapAt(_inlinePosition(tester, '09100000000'));
    await tester.pumpAndSettle();
    expect(find.text('تماس'), findsOneWidget);
    expect(find.text('اطلاعات'), findsOneWidget);
    expect(find.text('کپی شماره'), findsOneWidget);
    // Tapping the number only opens the card, never places a call or SMS.
  });

  testWidgets('known contact card displays a name and the original number', (tester) async {
    await tester.pumpWidget(MaterialApp(home: Scaffold(
      body: Builder(builder: (context) => TextButton(
        onPressed: () => showPhoneActions(
          context, '09100000000', displayName: 'مخاطب آزمایشی'),
        child: const Text('نمایش کارت'),
      )),
    )));
    await tester.tap(find.text('نمایش کارت'));
    await tester.pumpAndSettle();
    expect(find.text('مخاطب آزمایشی'), findsOneWidget);
    expect(find.text('09100000000'), findsOneWidget);
    expect(find.text('پیام'), findsOneWidget);
  });

  testWidgets('invite friends page offers voluntary SMS and share actions', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: InviteFriendsScreen(store: AppStore(android: false)),
    ));
    expect(find.text('معرفی به دوستان'), findsOneWidget);
    expect(find.text('دعوت با پیامک'), findsOneWidget);
    expect(find.text('اشتراک‌گذاری در برنامه‌های دیگر'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('کپی لینک دانلود'), 160,
      scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    expect(find.text('کپی لینک دانلود'), findsOneWidget);
  });
}
