import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter/material.dart';
import 'package:payamyar/screens/conversation_screen.dart' show ChatDialectHints;
import 'package:flutter_test/flutter_test.dart';
import 'package:payamyar/screens/dialect_card.dart';

void main() {
  testWidgets('Persian chat offers local spellings and edits only the chosen occurrence', (tester) async {
    // The full bundled dictionary decodes in a background isolate.
    final dictionary = await tester.runAsync(() => rootBundle.loadString('assets/dialect.json'));
    expect(dictionary, contains('اُو'));
    final input = TextEditingController();
    addTearDown(input.dispose);
    void type(String text, int cursor) {
      input.value = TextEditingValue(text: text, selection: TextSelection.collapsed(offset: cursor));
    }
    type('آب و آب', 7);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Directionality(
      textDirection: TextDirection.rtl, child: ChatDialectHints(controller: input),
    ))));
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
