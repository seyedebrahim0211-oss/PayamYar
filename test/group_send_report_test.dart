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
