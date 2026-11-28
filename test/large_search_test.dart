import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:payamyar/message_logic.dart';
import 'package:payamyar/message_search.dart';

void main() {
  test('large cold search yields to input and discards a cancelled scan', () async {
    final rows = List.generate(18000, (i) => MessageRecord(
      sender: 'بانک', body: 'شناسهٔ واریز $i مبلغ ۱۲٬۳۴۵ ریال',
      date: DateTime(2026), read: true,
    ));
    var cancelled = false;
    Timer.run(() => cancelled = true);
    final discarded = await MessageSearch.scan(rows, ['واریز'],
      Stopwatch()..start(), () => cancelled);
    expect(cancelled, isTrue);
    expect(discarded, isEmpty);

    final result = await MessageSearch.scan(rows, ['17999', '12345'],
      Stopwatch()..start(), () => false);
    expect(result, [rows.last]);
  });

  test('direction filters constrain matches after Persian digit normalization', () async {
    final incoming = MessageRecord(sender: '09121234567',
      body: 'کد ۱۲۳۴۵', date: DateTime(2026));
    final outgoing = MessageRecord(sender: '09121234567',
      body: 'کد ۱۲۳۴۵', date: DateTime(2026), outgoing: true);
    final tokens = MessageSearch.terms('کد 12345');
    final rows = [incoming, outgoing];
    expect(await MessageSearch.scan(rows, tokens, Stopwatch()..start(),
      () => false, outgoing: true), [outgoing]);
    expect(await MessageSearch.scan(rows, tokens, Stopwatch()..start(),
      () => false, outgoing: false), [incoming]);
  });
}
