import 'message_logic.dart';
import 'sms_groups.dart';

enum SendOutcome {
  delivered('تحویل شد'), sent('ارسال شد'), failed('ارسال نشد'), undelivered('تحویل نشد'),
  unanswered('بدون پاسخ شبکه'), waiting('در صف ارسال'), planned('زمان‌بندی‌شده'), missing('پیدا نشد');
  const SendOutcome(this.title);
  final String title;
  bool get isFailure => this == failed || this == undelivered;
  bool get isSuccess => this == delivered || this == sent;
}

/// What happened to one recipient of a broadcast.
class SendResult {
  final String number;
  final SendOutcome outcome;
  final DateTime? date;
  final String reason;
  const SendResult(this.number, this.outcome, {this.date, this.reason = ''});
}

/// Real result of one group broadcast, read from the phone's own SMS rows.
class GroupSendSummary {
  final SmsGroup group;
  final SmsGroupBatch batch;
  final Map<String, MessageRecord> _rows;
  const GroupSendSummary._(this.group, this.batch, this._rows);

  bool get adhoc => batch.groupId == SmsGroupStore.adhocId;
  /// When it was (or will be) sent.
  DateTime get date => batch.acceptedAt.isEmpty ? batch.createdAt
      : DateTime.fromMillisecondsSinceEpoch(batch.acceptedAt.values.first);
  int get total => batch.acceptedAt.length;
  int get failed => _rows.values.where((m) => m.failedSendOrDelivery).length;
  int get sent => _rows.values.where((m) => !m.failedSendOrDelivery && m.type == 2).length;
  /// Still queued, unanswered by the network, or no longer in the phone's messages.
  int get unknown => total - sent - failed;

  /// One line per recipient. [queued] holds normalized numbers still waiting on this phone,
  /// [reasons] the known failure reason by SMS id.
  List<SendResult> results({Set<String> queued = const {}, Map<int, String> reasons = const {}, DateTime? now}) {
    final planned = date.isAfter((now ?? DateTime.now()).add(const Duration(seconds: 90)));
    return [
      for (final number in batch.acceptedAt.keys)
        () {
          final m = _rows[number];
          if (m == null) {
            if (queued.contains(number)) {
              return SendResult(number, planned ? SendOutcome.planned : SendOutcome.waiting, date: date);
            }
            return SendResult(number, SendOutcome.missing,
              reason: 'در پیامک‌های گوشی نیست؛ لغو یا حذف شده است.');
          }
          if (m.type == 5) {
            return SendResult(number, SendOutcome.failed, date: m.date,
              reason: reasons[m.id] ?? 'اندروید یا شبکه ارسال را نپذیرفت؛ علت دقیق ثبت نشده است.');
          }
          if (m.failedSendOrDelivery) {
            return SendResult(number, SendOutcome.undelivered, date: m.date,
              reason: 'شبکه پیام را پذیرفت ولی به گوشی گیرنده نرسید (خاموش، خارج از دسترس یا مسدود).');
          }
          if (m.type == 2) {
            return m.delivery == 0 ? SendResult(number, SendOutcome.delivered, date: m.date)
                : SendResult(number, SendOutcome.sent, date: m.date, reason: 'گزارش تحویل از اپراتور نرسیده است.');
          }
          return m.sendUnconfirmed
              ? SendResult(number, SendOutcome.unanswered, date: m.date,
                  reason: 'گوشی پیام را فرستاد ولی پاسخی از شبکه نیامد؛ شاید رسیده باشد.')
              : SendResult(number, SendOutcome.waiting, date: m.date);
        }(),
    ];
  }

  /// Newest first. Each SMS row is counted for one broadcast only.
  static List<GroupSendSummary> build(List<SmsGroup> groups, List<SmsGroupBatch> batches,
      List<MessageRecord> messages, {int limit = 10}) {
    final byId = {for (final g in groups) g.id: g};
    SmsGroup? groupOf(SmsGroupBatch b) => b.groupId == SmsGroupStore.adhocId
        ? SmsGroup(b.groupId, 'ارسال به چند مخاطب', b.acceptedAt.keys.toList(), b.createdAt) : byId[b.groupId];
    final shown = (batches.where((b) => groupOf(b) != null).toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt))).take(limit).toList();
    if (shown.isEmpty) return const [];
    var oldest = shown.first.createdAt.millisecondsSinceEpoch;
    for (final batch in shown) {
      for (final at in batch.acceptedAt.values) {
        if (at < oldest) oldest = at;
      }
    }
    final rows = <String, List<MessageRecord>>{};
    for (final m in messages) {
      if (!m.outgoing || m.type == 3 || m.date.millisecondsSinceEpoch < oldest - 30000) continue;
      (rows[SmsGroupStore.normalize(m.sender)] ??= []).add(m);
    }
    final used = <MessageRecord>{};
    return [
      for (final batch in shown)
        () {
          final matched = <String, MessageRecord>{};
          // The queue writes the batch's own time on every row; older logs were less exact.
          final before = batch.exactTime ? 5000 : 30000;
          final after = batch.exactTime ? 5000 : 600000;
          for (final entry in batch.acceptedAt.entries) {
            MessageRecord? best;
            var bestGap = after + 1;
            for (final m in rows[entry.key] ?? const <MessageRecord>[]) {
              final gap = m.date.millisecondsSinceEpoch - entry.value;
              if (gap < -before || gap > after || gap.abs() >= bestGap || used.contains(m)) continue;
              best = m;
              bestGap = gap.abs();
            }
            if (best == null) continue;
            used.add(best);
            matched[entry.key] = best;
          }
          return GroupSendSummary._(groupOf(batch)!, batch, matched);
        }(),
    ];
  }
}

/// Rows of the Excel file: who got it, who did not, and why. [when] formats a date.
List<List<String>> sendResultRows(List<SendResult> results, {required String Function(String) nameOf,
    required String Function(DateTime) when}) => [
  ['ردیف', 'نام', 'شماره', 'نتیجه', 'علت یا توضیح', 'زمان'],
  for (final (i, r) in results.indexed)
    ['${i + 1}', nameOf(r.number) == r.number ? '' : nameOf(r.number), r.number, r.outcome.title, r.reason,
      r.date == null ? '' : when(r.date!)],
];
