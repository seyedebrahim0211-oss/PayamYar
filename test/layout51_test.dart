import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:payamyar/main.dart';
import 'package:payamyar/dialect_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  for (final width in [320.0, 390.0, 600.0]) {
    testWidgets('Dictionary and compose on width $width', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, width < 350 ? 640 : 800);
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      await tester.runAsync(() async {
        final fonts = FontLoader('Vazirmatn')
          ..addFont(rootBundle.load('assets/fonts/Vazirmatn.ttf'));
        final icons = FontLoader('MaterialIcons')
          ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
        await Future.wait([fonts.load(), icons.load(), Dialects.load()]);
      });
      await tester.pumpWidget(const PayamYar());
      await tester.pumpAndSettle();
      await tester.tap(find.text('گویش'));
      await tester.pumpAndSettle();
      expect(find.text('گنجینه گویش بشرویه'), findsOneWidget);
      await tester.enterText(find.byType(TextField).last, 'تعجب');
      await tester.pumpAndSettle();
      expect(find.text('واژه‌ای پیدا نشد'), findsNothing);

      Navigator.of(tester.element(find.text('گنجینه گویش بشرویه'))).pop();
      await tester.pumpAndSettle();
      await tester.tap(find.text('پیام جدید'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'تعجب کردم');
      await tester.pumpAndSettle();
      expect(find.text('اِ اِ اِ'), findsOneWidget);

      expect(tester.takeException(), isNull);
    });
  }
}
