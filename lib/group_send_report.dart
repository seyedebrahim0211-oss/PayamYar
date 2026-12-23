import 'message_logic.dart';
import 'sms_groups.dart';

/// Real result of one group broadcast, read from the phone's own SMS rows.
class GroupSendSummary {
  final SmsGroup group;
  final DateTime date;
  final int total;
  final int sent;
  final int failed;
  const GroupSendSummary(this.group, this.date, {required this.total, required this.sent, required this.failed});

  /// Still queued, unanswered by the network, or no longer in the phone's messages.
  int get unknown => total - sent - failed;

  /// Newest first. Each SMS row is counted for one broadcast only.
  static List<GroupSendSummary> build(List<SmsGroup> groups, List<SmsGroupBatch> batches,
      List<MessageRecord> messages, {int limit = 10}) {
    final byId = {for (final g in groups) g.id: g};
    final shown = (batches.where((b) => byId.containsKey(b.groupId)).toList()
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
          var sent = 0, failed = 0;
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
            if (best.failedSendOrDelivery) {
              failed++;
            } else if (best.type == 2) {
              sent++;
            }
          }
          return GroupSendSummary(byId[batch.groupId]!, batch.createdAt,
            total: batch.acceptedAt.length, sent: sent, failed: failed);
        }(),
    ];
  }
}
