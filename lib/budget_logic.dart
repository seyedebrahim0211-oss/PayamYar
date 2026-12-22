import 'finance_logic.dart';
import 'jalali.dart';

/// Spending of the current Jalali month against the user's limit (tomans).
class BudgetStatus {
  final int limit;
  final int spent;
  final int daysLeft;
  /// Spending expected by the end of the month at the current pace; null early in the month.
  final int? projected;
  const BudgetStatus(this.limit, this.spent, this.daysLeft, this.projected);
  double get ratio => limit <= 0 ? 0 : spent / limit;
  int get remaining => limit - spent;
  /// 0, 80 or 100: the warning step already reached.
  int get level => ratio >= 1 ? 100 : ratio >= .8 ? 80 : 0;
}

class BudgetLogic {
  static BudgetStatus status(int limit, int spent, DateTime now) {
    final j = Jalali.fromGregorian(now.year, now.month, now.day);
    final first = Jalali.toGregorian(j[0], j[1], 1);
    final next = j[1] == 12 ? Jalali.toGregorian(j[0] + 1, 1, 1) : Jalali.toGregorian(j[0], j[1] + 1, 1);
    final days = Jalali.dayDiff(DateTime(next[0], next[1], next[2]), DateTime(first[0], first[1], first[2]));
    return BudgetStatus(limit, spent, days - j[2], j[2] < 5 ? null : (spent * days / j[2]).round());
  }

  static String id(FinanceEntry e) => '${e.date.millisecondsSinceEpoch}|${e.amountTomans}|${e.sender}';

  /// Withdrawals of the last week that are far above this person's usual ones. A payment of
  /// about the same size in the earlier weeks (rent, instalment) is not unusual.
  static List<FinanceEntry> unusual(Iterable<FinanceEntry> entries, DateTime now) {
    final out = [for (final e in entries) if (e.kind == FinanceKind.withdrawal) e];
    final since = now.subtract(const Duration(days: 7));
    final found = <FinanceEntry>[];
    for (final e in out.where((e) => e.date.isAfter(since))) {
      final before = [for (final o in out) if (o.date.isBefore(e.date)) o.amountTomans]..sort();
      if (before.length < 8) continue;
      final median = before[before.length ~/ 2];
      if (e.amountTomans < median * 4 || e.amountTomans < 200000) continue;
      if (before.any((a) => a >= e.amountTomans * .8)) continue;
      found.add(e);
    }
    return found..sort((a, b) => b.date.compareTo(a.date));
  }
}
