import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:payamyar/screens/message_interactions.dart';

void main() {
  testWidgets(
    'Persian numbers, USSD and links stay inline at large text sizes',
    (tester) async {
      const body =
          'ویژه ساعت ۱۲:۳۰ تا ۲۳:۴۵، کد *100*3512# و لینک https://example.org';
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Directionality(
              textDirection: TextDirection.rtl,
              child: MediaQuery(
                data: const MediaQueryData(textScaler: TextScaler.linear(2)),
                child: const Align(
                  alignment: Alignment.topRight,
                  child: SizedBox(
                    width: 235,
                    child: InteractiveMessageText(
                      text: body,
                      style: TextStyle(fontSize: 16, height: 1.55),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      final rendered = tester.widget<RichText>(
        find.descendant(
          of: find.byType(InteractiveMessageText),
          matching: find.byType(RichText),
        ),
      );
      final text = rendered.text.toPlainText(includeSemanticsLabels: false);
      expect(text.replaceAll(RegExp(r'[\u2066\u2069]'), ''), body);
      for (final token in [
        '۱۲:۳۰',
        '۲۳:۴۵',
        '*100*3512#',
        'https://example.org',
      ]) {
        expect(text, contains('\u2066$token\u2069'));
      }
      expect(
        find.descendant(
          of: find.byType(InteractiveMessageText),
          matching: find.byType(InkWell),
        ),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    },
  );
}
