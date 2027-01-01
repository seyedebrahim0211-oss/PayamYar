import 'package:flutter/material.dart';
import 'package:payamyar/screens/conversation_screen.dart' show ChatDialectHints;
import 'package:flutter_test/flutter_test.dart';
import 'package:payamyar/screens/dialect_card.dart';

void main() {
  testWidgets('Persian chat offers local spellings and edits only the chosen occurrence', (tester) async {
    // The full bundled dictionary decodes in a background isolate.
    final dictionary = await tester.runAsync(() => ChatDialectHints.suggestionsFor('آب'));
    expect(dictionary, contains('اُو'));
    for(final term in ['تعجب','تعجب کردن','تعجب کردم','تأسف','تاسف','تعجبب']){
      expect(await ChatDialectHints.suggestionsFor(term),contains('اِ اِ اِ'),reason:term);
    }
    final input = TextEditingController();
    addTearDown(input.dispose);
    void type(String text, int cursor) {
      input.value = TextEditingValue(text: text, selection: TextSelection.collapsed(offset: cursor));
    }
    type('تعجب کردم', 9);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Directionality(
      textDirection: TextDirection.rtl, child: ChatDialectHints(controller: input),
    ))));
    await tester.pumpAndSettle();
    expect(find.text('اِ اِ اِ'),findsOneWidget);
    expect(find.text('پیش‌نمایش'),findsNothing);
    await tester.tap(find.text('اِ اِ اِ'));
    await tester.pumpAndSettle();
    expect(find.text('آوای تأسف یا تعجب از کار کسی'),findsOneWidget);
    await tester.tap(find.text('انصراف'));
    await tester.pumpAndSettle();
    expect(input.text,'تعجب کردم');
    type('آب و آب',7);
    await tester.pumpAndSettle();
    expect(input.text, 'آب و آب');
    await tester.tap(find.text('اُو'));
    await tester.pumpAndSettle();
    expect(input.text, 'آب و اُو');
    expect(input.selection.baseOffset, input.text.length);
    type('كفش ', 4);
    await tester.pumpAndSettle();
    expect(find.text('کَوش'), findsOneWidget);
    type('مادر', 4);
    await tester.pumpAndSettle();
    expect(find.text('میر'), findsOneWidget);
    expect(find.text('ننَه'), findsOneWidget);
    type('آباد', 2);
    await tester.pumpAndSettle();
    expect(find.text('اُو'), findsNothing);
    type('آب، مادر؟\n', 10);
    await tester.pumpAndSettle();
    expect(find.text('اُو'), findsOneWidget);
    expect(find.text('پیش‌نمایش'), findsOneWidget);
    await tester.tap(find.text('پیش‌نمایش'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('جایگزینی همه'));
    await tester.pumpAndSettle();
    expect(input.text, startsWith('اُو، '));
    expect(input.text, endsWith('؟\n'));
    await tester.tap(find.byTooltip('بازگردانی'));
    await tester.pumpAndSettle();
    expect(input.text, 'آب، مادر؟\n');
    type('#آب', 3);
    await tester.pumpAndSettle();
    expect(find.text('اُو'), findsNothing);
  });

  test('dictionary retains silent entries and accepts only first-party audio', () {
    String card(String kind, String url) => '<article data-kind="$kind"><h3>اَغال</h3>'
      '<p class="gy-mean">آغل</p><button data-au="$url"></button></article>';
    const sound = 'https://honarmardomi.ir/static/u/example.mp3';
    expect(dialectEntries(card('word', sound) + card('word', 'https://example.com/a.mp3') +
      card('word', '') + card('proverb', sound)), [['اَغال', 'آغل', sound], ['اَغال', 'آغل', '']]);
  });
}
