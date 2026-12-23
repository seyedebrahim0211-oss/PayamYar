import 'package:flutter_test/flutter_test.dart';
import 'package:payamyar/group_send_report.dart';
import 'package:payamyar/message_logic.dart';
import 'package:payamyar/report_logic.dart';
import 'package:payamyar/sms_groups.dart';

void main() {
  final at = DateTime(2026, 12, 20, 10);
  MessageRecord sms(int id, String to, int type, {DateTime? date, int delivery = 32}) => MessageRecord(
    id: id, sender: to, body: 'دعوت', date: date ?? at, outgoing: true, type: type, delivery: delivery);

  test('a broadcast counts only its own phone rows', () {
    final group = SmsGroup('g', 'اعضا', const ['09120000001', '09120000002', '09120000003', '09120000004'], at);
    final batch = SmsGroupBatch('b', 'g', {
      for (final number in group.recipients) number: at.millisecondsSinceEpoch,
    }, at, exactTime: true);
    final gone = SmsGroupBatch('x', 'deleted', {'09120000001': at.millisecondsSinceEpoch}, at, exactTime: true);
    final result = GroupSendSummary.build([group], [batch, gone], [
      sms(1, '+989120000001', 2),
      sms(2, '09120000002', 5),
      sms(3, '09120000003', 4),
      sms(4, '09120000004', 2, date: at.add(const Duration(hours: 1))), // another message
    ]).single;
    expect([result.total, result.sent, result.failed, result.unknown], [4, 1, 1, 2]);
  });

  test('the Excel rows say who got it, who did not and why', () {
    final numbers = [for (var i = 1; i <= 6; i++) '0912000000$i'];
    final batch = SmsGroupBatch('b', SmsGroupStore.adhocId, {
      for (final number in numbers) number: at.millisecondsSinceEpoch,
    }, at, exactTime: true);
    final summary = GroupSendSummary.build(const [], [batch], [
      sms(1, numbers[0], 2, delivery: 0), sms(2, numbers[1], 2), sms(3, numbers[2], 5),
      sms(4, numbers[3], 2, delivery: 64), sms(5, numbers[4], 4, delivery: -1),
    ]).single;
    expect(summary.adhoc, isTrue);
    final results = summary.results(now: at, reasons: {3: 'سیم‌کارت در دسترس نیست'});
    expect([for (final r in results) r.outcome], [SendOutcome.delivered, SendOutcome.sent, SendOutcome.failed,
      SendOutcome.undelivered, SendOutcome.unanswered, SendOutcome.missing]);
    final rows = sendResultRows(results, nameOf: (n) => n == numbers[2] ? 'علی' : n, when: (_) => 'زمان');
    expect(rows.length, 7);
    expect(rows[3], ['3', 'علی', numbers[2], 'ارسال نشد', 'سیم‌کارت در دسترس نیست', 'زمان']);
    expect(rows[1][1], '');
    expect(rows.every((r) => r.length == rows.first.length), isTrue);
  });

  test('a planned broadcast is not reported as lost', () {
    final later = at.add(const Duration(days: 1));
    final batch = SmsGroupBatch('b', SmsGroupStore.adhocId, {'09120000001': later.millisecondsSinceEpoch,
      '09120000002': later.millisecondsSinceEpoch}, at, exactTime: true);
    final summary = GroupSendSummary.build(const [], [batch], const []).single;
    expect(summary.date, later);
    expect({for (final r in summary.results(now: at, queued: {'09120000001', '09120000002'})) r.outcome},
      {SendOutcome.planned});
  });

  test('failed and waiting sends are not counted as activity', () {
    final month = buildReportAt([
      sms(1, '09120000001', 2),
      sms(2, '09120000002', 5),
      sms(3, '09120000003', 4),
      sms(4, '09120000004', 4, delivery: -1),
    ], at.add(const Duration(hours: 2))).periods[ReportPeriod.month]!;
    expect([month.sent, month.failed, month.awaiting, month.unconfirmed], [1, 1, 1, 1]);
    expect(month.categories.values.fold<int>(0, (a, b) => a + b), month.total);
    expect(month.hours.fold<int>(0, (a, b) => a + b), month.total);
    expect(month.people, 1);
  });
}
