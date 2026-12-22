import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'bill_logic.dart';
import 'budget_logic.dart';
import 'jalali.dart';
import 'report_logic.dart';
import 'sms_bridge.dart';

/// Saved choices for bills and the monthly budget. Everything stays on the phone.
class FinanceAlerts {
  static const _budgetKey = 'finance_month_budget';
  static const _budgetAlertKey = 'finance_budget_alerted';
  static const _unusualKey = 'finance_unusual_alerted';
  static const _doneKey = 'bills_done';
  static const _remindKey = 'bills_remind';
  static const _nativeKey = 'bills_v1'; // read by Bills.kt
  static bool _armed = false;

  static Future<int> budget() async => (await SharedPreferences.getInstance()).getInt(_budgetKey) ?? 0;
  static Future<void> setBudget(int tomans) async {
    final p = await SharedPreferences.getInstance();
    if (tomans > 0) {
      await p.setInt(_budgetKey, tomans);
    } else {
      await p.remove(_budgetKey);
    }
  }

  static Future<Set<String>> doneBills() async =>
      ((await SharedPreferences.getInstance()).getStringList(_doneKey) ?? const <String>[]).toSet();
  static Future<bool> remind() async => (await SharedPreferences.getInstance()).getBool(_remindKey) ?? true;

  static Future<void> setDone(Bill bill, bool done, List<Bill> all) async {
    final p = await SharedPreferences.getInstance();
    final ids = (p.getStringList(_doneKey) ?? const <String>[]).where((id) => id != bill.id).toList();
    if (done) ids.add(bill.id);
    await p.setStringList(_doneKey, ids.length > 200 ? ids.sublist(ids.length - 200) : ids);
    await syncBills(all);
  }

  static Future<void> setRemind(bool on, List<Bill> all) async {
    await (await SharedPreferences.getInstance()).setBool(_remindKey, on);
    await syncBills(all);
  }

  /// Hands the unpaid bills to Android, which reminds even when the app is closed.
  static Future<void> syncBills(List<Bill> bills) async {
    final p = await SharedPreferences.getInstance();
    final done = await doneBills();
    final data = jsonEncode(!await remind() ? const <Object>[] : [
      for (final b in bills) if (!done.contains(b.id)) {'id': b.id, 'title': b.title, 'due': b.dueKey},
    ]);
    if (_armed && p.getString(_nativeKey) == data) return;
    await p.setString(_nativeKey, data);
    await SmsBridge.billsChanged();
    _armed = true;
  }

  /// A new budget or unusual-spending warning, each shown once; null when there is none.
  /// Amounts and bank names are left out because the text can appear on any screen.
  static Future<String?> check(ReportResult report, DateTime now) async {
    final limit = await budget();
    if (limit <= 0 || report.months.isEmpty) return null;
    final p = await SharedPreferences.getInstance();
    final status = BudgetLogic.status(limit, report.months.last.withdrawals, now);
    final j = Jalali.fromGregorian(now.year, now.month, now.day);
    final month = '${j[0]}-${j[1]}-$limit:';
    final saved = p.getString(_budgetAlertKey) ?? '';
    final before = saved.startsWith(month) ? int.tryParse(saved.substring(month.length)) ?? 0 : 0;
    String? notice;
    if (status.level > before) {
      await p.setString(_budgetAlertKey, '$month${status.level}');
      notice = status.level == 100
          ? 'هزینهٔ این ماه از بودجه‌ای که تعیین کرده‌اید گذشت؛ جزئیات در «گزارش‌ها».'
          : 'بیش از ۸۰٪ بودجهٔ این ماه خرج شده است؛ جزئیات در «گزارش‌ها».';
    }
    final seen = p.getStringList(_unusualKey) ?? const <String>[];
    final fresh = [
      for (final e in BudgetLogic.unusual(report.periods[ReportPeriod.quarter]?.transactions ?? const [], now))
        if (!seen.contains(BudgetLogic.id(e))) BudgetLogic.id(e),
    ];
    if (fresh.isNotEmpty) {
      final all = [...seen, ...fresh];
      await p.setStringList(_unusualKey, all.length > 60 ? all.sublist(all.length - 60) : all);
      notice ??= 'یک خرج غیرعادی در حساب شما دیده شد؛ جزئیات در «گزارش‌ها».';
    }
    return notice;
  }
}
