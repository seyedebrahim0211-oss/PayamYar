import 'finance_logic.dart';
import 'jalali.dart';
import 'message_logic.dart';

/// One instalment or bill whose due date is written in an SMS.
class Bill {
  final String title;
  final String sender;
  final int? amountTomans;
  /// Midnight of the due day.
  final DateTime due;
  final DateTime received;
  const Bill({required this.title, required this.sender, required this.amountTomans,
    required this.due, required this.received});

  String get dueKey => '${due.year}-${due.month.toString().padLeft(2, '0')}-${due.day.toString().padLeft(2, '0')}';
  String get id => '$sender|$title|$dueKey|${amountTomans ?? ''}';
  int daysLeft(DateTime now) => Jalali.dayDiff(due, now);
}

/// Runs inside the report isolate; must stay free of Flutter APIs.
class BillLogic {
  static final _cue = RegExp(r'قسط(?!ی)|اقساط|قبض|صورت ?حساب|سررسید|(?:مهلت|موعد)\s+پرداخت');
  static final _paid = RegExp(r'(?:پرداخت|وصول|تسویه|کسر|برداشت|واریز)\s+(?:شد|گردید)(?![آ-ی])|با موفقیت');
  static final _deadline = RegExp(r'(?:سررسید|مهلت|موعد|حداکثر|لغایت|تا(?![آ-ی]))[^\d]{0,30}$');

  static final _numeric = RegExp(r'(?<![\d/.,\-])(1[34]\d{2}|\d{2})([/\-.])(\d{1,2})\2(\d{1,2})(?![\d/])');
  static final _named = RegExp('(?<!\\d)(\\d{1,2})\\s*(?:ام|م)?\\s+(${Jalali.months.join('|')})(?:\\s*ماه)?(?![آ-ی])'
      '(?:\\s*(?:سال\\s*)?(1[34]\\d{2})(?!\\d))?');
  static final _relative = RegExp(r'(پس ?فردا|فردا|امروز)');

  static const _num = r'(\d{1,3}(?:[,٬،./]\d{3})+|\d{4,})';
  static final _labelled = RegExp(r'(?:مبلغ|قابل پرداخت)[^\d\n]{0,25}' '$_num' r'\s*(ریال|تومان)?');
  static final _withUnit = RegExp('$_num' r'\s*(ریال|تومان)');

  static DateTime? _date(int year, int month, int day) {
    if (month < 1 || month > 12 || day < 1 || day > 31) return null;
    final g = Jalali.toGregorian(year, month, day);
    final back = Jalali.fromGregorian(g[0], g[1], g[2]);
    if (back[0] != year || back[1] != month || back[2] != day) return null;
    return DateTime(g[0], g[1], g[2]);
  }

  static DateTime? _due(String text, DateTime received) {
    final day = DateTime(received.year, received.month, received.day);
    final year = Jalali.fromGregorian(day.year, day.month, day.day)[0];
    bool sane(DateTime? d) {
      if (d == null) return false;
      final ahead = Jalali.dayDiff(d, day);
      return ahead >= 0 && ahead <= 75;
    }
    final all = <DateTime>[], marked = <DateTime>[];
    void add(DateTime? date, int start) {
      if (!sane(date)) return;
      all.add(date!);
      if (_deadline.hasMatch(text.substring(0, start))) marked.add(date);
    }
    for (final m in _numeric.allMatches(text)) {
      final y = int.parse(m[1]!);
      add(_date(y < 100 ? y + 1400 : y, int.parse(m[3]!), int.parse(m[4]!)), m.start);
    }
    for (final m in _named.allMatches(text)) {
      final month = Jalali.months.indexOf(m[2]!) + 1, d = int.parse(m[1]!);
      var date = _date(m[3] == null ? year : int.parse(m[3]!), month, d);
      // «۵ فروردین» in an SMS from Esfand means next year.
      if (m[3] == null && !sane(date)) date = _date(year + 1, month, d);
      add(date, m.start);
    }
    // A billing period also has dates; the deadline is the marked one, or else the last one.
    final dates = marked.isNotEmpty ? marked : all;
    if (dates.isNotEmpty) return dates.reduce((a, b) => a.isAfter(b) ? a : b);
    final word = _relative.firstMatch(text)?[1];
    if (word == null) return null;
    return DateTime(day.year, day.month, day.day + (word == 'امروز' ? 0 : word == 'فردا' ? 1 : 2));
  }

  static int? _amount(String text) {
    final hit = _labelled.firstMatch(text) ?? _withUnit.firstMatch(text);
    if (hit == null) return null;
    final value = int.tryParse(hit[1]!.replaceAll(RegExp(r'\D'), ''));
    if (value == null || value < 1000 || value > 1000000000000) return null;
    return hit[2] == 'تومان' ? value : value ~/ 10;
  }

  static String _title(String text, String sender) {
    final utility = RegExp(r'قبض\s+(برق|آب|گاز|تلفن|موبایل|همراه)').firstMatch(text)?[1];
    if (utility != null) return 'قبض $utility';
    final kind = RegExp(r'قسط|اقساط').hasMatch(text) ? 'قسط'
        : text.contains('قبض') ? 'قبض' : 'سررسید پرداخت';
    return '$kind ${FinanceLogic.bankOf(sender, text)}';
  }

  /// Unpaid bills due from a week ago onwards, nearest first.
  static List<Bill> extract(Iterable<MessageRecord> messages, DateTime now) {
    final oldest = now.subtract(const Duration(days: 90));
    final found = <Bill>[];
    final paid = <(String, int, DateTime)>[];
    for (final m in messages) {
      // Fake bills usually come from personal numbers; those never create a reminder.
      if (m.outgoing || !m.date.isAfter(oldest) || FinanceLogic.isPersonalMobile(m.sender)) continue;
      final text = FinanceLogic.normalize(m.body);
      if (!_cue.hasMatch(text)) continue;
      final amount = _amount(text);
      if (_paid.hasMatch(text)) {
        if (amount != null) paid.add((m.sender, amount, m.date));
        continue;
      }
      if (MessageLogic.category(m) == MessageCategory.advertising ||
          MessageLogic.risk(m.body, sender: m.sender).suspicious) {
        continue;
      }
      final due = _due(text, m.date);
      if (due == null || Jalali.dayDiff(due, now) < -7) continue;
      found.add(Bill(title: _title(text, m.sender), sender: m.sender,
        amountTomans: amount, due: due, received: m.date));
    }
    found.sort((a, b) => b.received.compareTo(a.received));
    final out = <Bill>[];
    for (final bill in found) {
      // Banks repeat the same reminder several times, sometimes without the amount.
      final again = out.indexWhere((o) => o.sender == bill.sender && o.title == bill.title && o.due == bill.due &&
          (o.amountTomans == bill.amountTomans || o.amountTomans == null || bill.amountTomans == null));
      if (again < 0) {
        out.add(bill);
      } else if (out[again].amountTomans == null) {
        out[again] = bill;
      }
    }
    out.removeWhere((bill) => paid.any((p) =>
        p.$1 == bill.sender && p.$2 == bill.amountTomans && !p.$3.isBefore(bill.received)));
    return out..sort((a, b) => a.due.compareTo(b.due));
  }
}
