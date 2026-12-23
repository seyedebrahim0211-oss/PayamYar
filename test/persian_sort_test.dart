import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:payamyar/persian_sort.dart';
import 'package:payamyar/screens/contact_picker.dart';

void main() {
  test('names follow the Persian alphabet, then Latin, then numbers', () {
    final names = ['09121234567', 'Zahra', 'یاسر', 'گلناز', 'پریسا', 'كاظم', 'آرش', 'بهار', 'چنار', 'Ali', 'ژاله', 'زهرا'];
    expect(PersianSort.sorted(names, (n) => n),
      ['آرش', 'بهار', 'پریسا', 'چنار', 'زهرا', 'ژاله', 'كاظم', 'گلناز', 'یاسر', 'Ali', 'Zahra', '09121234567']);
  });

  test('Arabic letters and emoji do not open sections of their own', () {
    expect(PersianSort.section('ياسر'), 'ی');
    expect(PersianSort.section('كاظم'), 'ک');
    expect(PersianSort.section('🌹 مریم'), 'م');
    expect(PersianSort.section('ali'), 'A');
    expect(PersianSort.section('0912'), '#');
  });

  testWidgets('the picker lists favourites first, then the alphabet', (tester) async {
    // A phone-sized screen: at the default 600 px the last row lies under the confirm button.
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 900);
    addTearDown(tester.view.reset);
    Set<String>? picked;
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) => TextButton(
      onPressed: () async => picked = await showContactPicker(context, selected: {}, contacts: const [
        {'name': 'یاسر', 'number': '09120000003'},
        {'name': 'پریسا', 'number': '09120000002'},
        {'name': 'مریم', 'number': '09120000004', 'starred': '1'},
        {'name': 'بهار', 'number': '09120000001'},
      ]),
      child: const Text('open')))));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    double top(String text) => tester.getTopLeft(find.text(text)).dy;
    expect(find.text('★ برگزیده‌ها'), findsOneWidget);
    expect(top('مریم'), lessThan(top('بهار')));
    expect(top('بهار'), lessThan(top('پریسا')));
    await tester.tap(find.text('پریسا'));
    await tester.tap(find.text('بهار'));
    await tester.pump();
    await tester.tap(find.text('تأیید ۲ مخاطب'));
    await tester.pumpAndSettle();
    expect(picked!.toList(), ['09120000001', '09120000002']);
  });
}
