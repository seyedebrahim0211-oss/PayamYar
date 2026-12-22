import 'bank_catalog.dart';
import 'jalali.dart';
import 'message_logic.dart';

enum FinanceKind { deposit, withdrawal }

class FinanceEntry {
  final FinanceKind kind;
  final int amountTomans;
  final String sender;
  final DateTime date;
  final String? bankName;
  const FinanceEntry(this.kind, this.amountTomans, this.sender, this.date, {this.bankName});
  String get bank => bankName ?? FinanceLogic.bankOf(sender, '');
  int get signed => kind == FinanceKind.deposit ? amountTomans : -amountTomans;
}

/// Latest balance of one account, as stated by the bank in an SMS.
class AccountBalance {
  final String sender;
  final String bank;
  final String? lastFour;
  /// The balance written in the SMS itself.
  final int amountTomans;
  final DateTime updatedAt;
  /// Newer transactions of this account whose SMS did not state a balance.
  final int laterCount;
  final int laterDelta;
  /// False for a balance that cannot be tied to one of several known accounts of the
  /// bank; adding it to the total could count the same money twice.
  final bool certain;
  /// Text of the SMS the balance was read from; shown only as a masked sample.
  final String body;
  const AccountBalance(this.sender, this.lastFour, this.amountTomans, this.updatedAt,
      {String? bank, this.laterCount = 0, this.laterDelta = 0, this.certain = true, this.body = ''}) : bank = bank ?? sender;

  String get label => lastFour == null ? 'حساب نامشخص' : 'حساب / کارت ••••$lastFour';
  String get key => '$bank|${lastFour ?? 'unknown'}';
  /// Stated balance plus the newer transactions.
  int get currentTomans => amountTomans + laterDelta;
}

/// A bank SMS that mentions a balance the app could not read.
class BankSample {
  final String bank;
  final String sender;
  final String body;
  const BankSample(this.bank, this.sender, this.body);
}

/// Everything read from one bank SMS.
class _BankSms {
  final MessageRecord message;
  final String bank;
  final String? account;
  final int? balance;
  final FinanceEntry? entry;
  final DateTime at;
  const _BankSms(this.message, this.bank, this.account, this.balance, this.entry, this.at);

  bool isAfter(_BankSms other) {
    if (at != other.at) return at.isAfter(other.at);
    if (message.date != other.message.date) return message.date.isAfter(other.message.date);
    return (message.id ?? 0) > (other.message.id ?? 0);
  }
}

class FinanceLogic {
  static const bankNames = <String>[
    'ملی', 'ملت', 'صادرات', 'تجارت', 'سپه', 'کشاورزی',
    'مسکن', 'رفاه', 'پاسارگاد', 'پارسیان', 'سامان', 'اقتصاد نوین',
    'آینده', 'شهر', 'دی', 'سینا', 'گردشگری', 'ایران زمین',
    'سرمایه', 'خاورمیانه', 'کارآفرین', 'توسعه تعاون', 'توسعه صادرات',
    'صنعت و معدن', 'رسالت', 'مهر ایران', 'انصار', 'قوامین',
  ];

  /// A balance not confirmed by any SMS for this long is not counted by default:
  /// the account is often closed or its SMS service switched off.
  static const staleAfter = Duration(days: 90);

  // The trailing guard stops «بانک دی» matching «بانک دیگر».
  static final _bankInText = RegExp('بانک\\s+(?:قرض\\s+الحسنه\\s+)?(${bankNames.join('|')})(?![آ-ی])');
  static final _bareBank = RegExp('^(${bankNames.join('|')})(?:\\s|\$)');
  static final _otherBank = RegExp(r'پست\s*بانک|بلو\s*بانک');

  static String? _bankInside(String text) {
    final hit = _bankInText.firstMatch(text);
    if (hit != null) return 'بانک ${hit[1]}';
    final other = _otherBank.firstMatch(text)?[0];
    return other == null ? null : other.startsWith('پست') ? 'پست بانک' : 'بلوبانک';
  }

  static String? _knownBank(String sender, String normalizedBody) {
    final direct = BankCatalog.nameOf(sender);
    if (direct != null) return direct;
    final s = normalize(sender).trim();
    // The sender decides first: a transfer text may also name the other person's bank.
    final bare = _bareBank.firstMatch(s)?[1];
    return _bankInside(s) ?? (bare != null ? 'بانک $bare' : _bankInside(normalizedBody));
  }

  /// Use sender/provider evidence, never infer a financial account from message totals.
  static String bankOf(String sender, String body) =>
      _knownBank(sender, normalize(body)) ?? (sender.trim().isEmpty ? 'بانک نامشخص' : sender.trim());

  static final _localDigits = RegExp('[۰-۹٠-٩]');
  // Both digit blocks start at a multiple of 16.
  static String digits(String s) =>
      s.replaceAllMapped(_localDigits, (m) => '${m[0]!.codeUnitAt(0) & 0xF}');

  static final _invisible = RegExp('[\\u200B\\u200D-\\u200F\\u202A-\\u202E\\u2060-\\u2069\\uFEFF]');
  /// One spelling for the digits, letters, spaces and signs different banks use.
  static String normalize(String s) => digits(s)
      .replaceAll(_invisible, '')
      .replaceAll('ي', 'ی').replaceAll('ى', 'ی').replaceAll('ك', 'ک')
      .replaceAll('\u200c', ' ').replaceAll('\u00a0', ' ')
      .replaceAll('\u2212', '-').replaceAll('：', ':')
      .replaceAll('\r\n', '\n').replaceAll('\r', '\n');

  // Grouped with a separator, grouped with spaces (only before a currency), or plain. The
  // guards reject dates, times and half of a longer number.
  static const _num = r'(?:\d{1,3}(?:[,٬،./]\d{3})+|\d{1,3}(?: \d{3})+(?=\s*(?:ریال|تومان))|\d+)'
      r'(?![,٬،]?\d)(?![/:]\d)(?!-\d)(?:\.\d{1,2}(?!\d))?';
  static const _notMoney = r'(?![ \t]*(?:هزار|میلیون|میلیارد|قسط|روز|ماه|گیگ|مگ|دقیقه|پیامک|عدد|[%٪]))';

  // 1: text before the amount, 2: «باقی مانده», 3: minus sign, 4: amount, 5: trailing minus, 6: unit
  static final _balance = RegExp(
      r'((?:موجودی|(باقی\s*مانده)|مانده)'
      r'(?:[ \t]+(?:حساب|کارت|سپرده)[ \t]*[\d*xX×.\-]{4,30}[ \t]*(?=:|مبلغ|برابر|می))?'
      r'(?:[ \t]*(?:فعلی|جدید|حساب|کارت|سپرده|کل|نهایی|شما|واقعی|برابر|قابل[ \t]+(?:برداشت|استفاده)))*'
      r'(?:[ \t]*[:=]\s*(-[ \t]*)?|[ \t]*-?\s*)\+?(?:مبلغ[ \t]*:?[ \t]*)?)'
      '($_num)$_notMoney'
      r'([ \t]*-(?=\s|$))?(?:\s*(ریال|تومان))?');

  static const _id = r'((?:[\d*xX×]{4}[ \-]){3}[\d*xX×]{4}|[*xX×]{2,} ?\d{3,}|\d{2,6}[*xX×.]{2,}\d{2,4}'
      r'|IR\d{24}|\d[\d.\-]{2,28}\d)(?![\d,٬،/]|:\d)(?![ \t]*(?:ریال|تومان))';
  static final _account = RegExp(
      r'(از|به)?[ \t]*(?:شماره[ \t]*)?(حساب|کارت|سپرده|شبا)(?:[ \t]+(?:شما|شماره|بانکی))*[ \t]*[:#=]?[ \t]*' '$_id');
  // Some banks write the account alone on its own line, without any label.
  static final _accountLine = RegExp(r'^[ \t]*(\d[\d.]{6,26}\d)[ \t]*$', multiLine: true);
  static final _mobile = RegExp(r'^(?:\+98|0098|98|0)?9\d{9}$');

  static final _carrier = RegExp(r'ایرانسل|همراه\s*اول|رایتل|شاتل|شارژ|بسته|irancell|hamrah|rightel|shatel|\bmci\b',
      caseSensitive: false);
  static final _movement = RegExp(r'واریز|برداشت|خرید|انتقال|پرداخت|کسر');
  static final _oneTimeCode = RegExp(r'رمز\s*(?:پویا|یکبار|یک بار|دوم|خرید)|رمز[\s:]*\d{4,}|کد\s*ت[اأ]یید|\botp\b',
      caseSensitive: false);
  static final _notDone = RegExp(r'ناموفق|انجام نشد|لغو شد');
  static final _request = RegExp(r'کنید|نمایید|فرمایید|سررسید|مهلت');

  static final _strictMove = RegExp(
      r'(واریز|برداشت|خرید|انتقال)\s*(?:شد\s*)?:?\s*(?:مبلغ\s*:?\s*)?([+\-]?)' '($_num)' r'([+\-]?)\s*(ریال|تومان)');
  static final _looseMove = RegExp(
      r'(واریز|برداشت|خرید|انتقال|پرداخت|کسر|برگشت)[^\d+\-]{0,40}([+\-]?)[ \t]*' '($_num)' r'([+\-]?)\s*(ریال|تومان)?');
  static final _amountFirst = RegExp(r'مبلغ[ \t]*:?[ \t]*([+\-]?)' '($_num)' r'([+\-]?)\s*(ریال|تومان)?');
  static final _signedAmount = RegExp(
      r'(?:^|[\s:])(?:([+\-])[ \t]*' '($_num)' '|($_num)' r'([+\-])(?=\s|$))\s*(ریال|تومان)?', multiLine: true);

  static final _fullDate = RegExp(
      r'(?<![\d/])(1[34]\d{2}|\d{2})[/\-.](\d{1,2})[/\-.](\d{1,2})[^\d]{1,12}(\d{1,2}):(\d{2})(?!\d)');
  static final _timeFirst = RegExp(
      r'(?<![\d:])(\d{1,2}):(\d{2})(?::\d{2})?[^\d]{1,12}(1[34]\d{2}|\d{2})[/\-.](\d{1,2})[/\-.](\d{1,2})(?!\d)');
  static final _monthDay = RegExp(r'(?<![\d/])(\d{1,2})/(\d{1,2})[^\d/]{1,8}(\d{1,2}):(\d{2})(?!\d)');
  static final _compactDate = RegExp(r'(?<!\d)(\d{2})(\d{2})-(\d{2}):(\d{2})(?!\d)');

  static int? _parseNumber(String text) {
    final whole = text.replaceFirst(RegExp(r'\.\d{1,2}$'), '');
    final value = int.tryParse(whole.replaceAll(RegExp(r'[^\d]'), ''));
    return value == null || value > 1000000000000000 ? null : value;
  }

  /// Iranian banks count in rials; the unit is taken as tomans only when the SMS says so.
  static int _toTomans(int value, String? unit, String text) =>
      (unit ?? (text.contains('تومان') && !text.contains('ریال') ? 'تومان' : 'ریال')) == 'ریال'
          ? value ~/ 10 : value;

  /// The transaction time printed by the bank. A delayed SMS can arrive after a newer one,
  /// so arrival order alone may pick an old balance. Null unless close to the arrival time.
  static DateTime? _printedTime(String text, DateTime arrived) {
    DateTime? build(int? year, int month, int day, int hour, int minute) {
      if (month < 1 || month > 12 || day < 1 || day > 31 || hour > 23 || minute > 59) return null;
      final latest = arrived.add(const Duration(minutes: 5));
      DateTime? at(int y) {
        final g = Jalali.toGregorian(y, month, day);
        final back = Jalali.fromGregorian(g[0], g[1], g[2]);
        if (back[0] != y || back[1] != month || back[2] != day) return null;
        return DateTime(g[0], g[1], g[2], hour, minute);
      }
      final now = Jalali.fromGregorian(arrived.year, arrived.month, arrived.day)[0];
      var value = at(year == null ? now : year < 100 ? year + 1400 : year);
      if (year == null && value != null && value.isAfter(latest)) value = at(now - 1);
      if (value == null || value.isAfter(latest) ||
          value.isBefore(arrived.subtract(const Duration(days: 7)))) {
        return null;
      }
      return value;
    }
    int n(RegExpMatch m, int i) => int.parse(m[i]!);
    var m = _fullDate.firstMatch(text);
    if (m != null) return build(n(m, 1), n(m, 2), n(m, 3), n(m, 4), n(m, 5));
    m = _timeFirst.firstMatch(text);
    if (m != null) return build(n(m, 3), n(m, 4), n(m, 5), n(m, 1), n(m, 2));
    m = _monthDay.firstMatch(text) ?? _compactDate.firstMatch(text);
    return m == null ? null : build(null, n(m, 1), n(m, 2), n(m, 3), n(m, 4));
  }

  static String? _accountOf(String text, bool deposit, bool bankKnown) {
    final found = _account.allMatches(text).toList();
    String? id;
    if (found.isNotEmpty) {
      // «واریز از کارت ۹۹۹۹ به حساب ۱۲۳۴»: the user's own side depends on the direction.
      final own = found.where((m) => m[1] == (deposit ? 'به' : 'از'));
      id = (own.isEmpty ? found.first : own.first)[3];
    } else if (bankKnown) {
      id = _accountLine.firstMatch(text)?[1];
      if (id != null && (_mobile.hasMatch(id) || RegExp(r'^1[34]\d\d\.\d{1,2}\.\d{1,2}$').hasMatch(id))) id = null;
    }
    final only = id?.replaceAll(RegExp(r'\D'), '') ?? '';
    if (only.length < 3) return null;
    return only.length <= 4 ? only : only.substring(only.length - 4);
  }

  static bool isPersonalMobile(String sender) =>
      _mobile.hasMatch(digits(sender).replaceAll(RegExp(r'[^\d+]'), ''));

  // The report needs each SMS for the cash flow and again for the balances.
  static final _cache = Expando<(_BankSms?,)>();
  static _BankSms? _read(MessageRecord m) => (_cache[m] ??= (_parseSms(m),)).$1;

  static _BankSms? _parseSms(MessageRecord m) {
    if (m.outgoing) return null;
    // A person's mobile number is never a bank; anyone could fake a balance that way.
    if (isPersonalMobile(m.sender)) return null;
    final text = normalize(m.body);
    final known = _knownBank(m.sender, text);
    final hasMove = _movement.hasMatch(text);
    final deposit = text.contains('واریز') ||
        (text.contains('انتقال') && RegExp(r'به\s*(?:حساب|کارت)\s*شما').hasMatch(text));

    int? balance;
    var rest = text;
    for (final hit in _balance.allMatches(text)) {
      final unit = hit[6];
      if (unit == null && (hit[2] != null || (known == null && !hasMove))) continue;
      final number = _parseNumber(hit[4]!);
      if (number == null) continue;
      final value = _toTomans(number, unit, text);
      balance ??= hit[3] != null || hit[5] != null ? -value : value;
      // Remove only the amount: «مانده حساب ۱۲۳۴:» still names the account.
      final start = hit.start + hit[1]!.length;
      rest = rest.replaceRange(start, hit.end, ' ' * (hit.end - start));
    }
    final account = _accountOf(rest, deposit, known != null);
    // Prepaid SIM credit and internet packages are not bank money.
    if (known == null && account == null && _carrier.hasMatch('${m.sender} $text')) return null;

    final bank = known ?? bankOf(m.sender, '');
    final entry = _move(m, rest, text, bank, deposit,
        hasBalance: balance != null, evidence: balance != null ||
            (known != null && account != null && !_request.hasMatch(text)));
    return _BankSms(m, bank, account, balance, entry, _printedTime(text, m.date) ?? m.date);
  }

  static FinanceEntry? _move(MessageRecord m, String text, String fullText, String bank, bool deposit,
      {required bool hasBalance, required bool evidence}) {
    if (_notDone.hasMatch(text)) return null;
    // A purchase one-time password repeats the amount before anything was paid.
    if (!hasBalance && _oneTimeCode.hasMatch(text)) return null;
    FinanceEntry? make(String? verb, String? before, String number, String? after, String? unit) {
      final value = _parseNumber(number);
      if (value == null) return null;
      if (unit == null && value < 1000) return null;
      final tomans = _toTomans(value, unit, fullText);
      if (tomans <= 0) return null;
      final sign = after != null && after.isNotEmpty ? after : before ?? '';
      final incoming = sign.isNotEmpty ? sign == '+'
          : verb == 'واریز' || verb == 'برگشت' || (verb == 'انتقال' && deposit) || (verb == null && deposit);
      return FinanceEntry(incoming ? FinanceKind.deposit : FinanceKind.withdrawal, tomans, m.sender, m.date, bankName: bank);
    }
    var hit = _strictMove.firstMatch(text);
    if (hit != null) return make(hit[1], hit[2], hit[3]!, hit[4], hit[5]);
    if (!evidence) return null;
    // Without a currency next to the amount, account numbers and dates must go first.
    final clean = text.replaceAll(_account, ' ').replaceAll(_accountLine, ' ')
        .replaceAll(_fullDate, ' ').replaceAll(_timeFirst, ' ').replaceAll(_monthDay, ' ').replaceAll(_compactDate, ' ');
    hit = _looseMove.firstMatch(clean);
    if (hit != null) return make(hit[1], hit[2], hit[3]!, hit[4], hit[5]);
    hit = _signedAmount.firstMatch(clean);
    if (hit != null) return make(null, hit[1], (hit[2] ?? hit[3])!, hit[4], hit[5]);
    hit = _movement.hasMatch(clean) ? _amountFirst.firstMatch(clean) : null;
    return hit == null ? null : make(null, hit[1], hit[2]!, hit[3], hit[4]);
  }

  static FinanceEntry? parse(MessageRecord m) {
    if (MessageLogic.category(m) != MessageCategory.banking) return null;
    return parseBankMessage(m);
  }

  static FinanceEntry? parseBankMessage(MessageRecord m) => _read(m)?.entry;

  /// True when the text itself pins down one transaction (a stated balance or a printed
  /// time), so an identical second SMS is a repeat and not another equal purchase.
  static bool identifiesTransaction(MessageRecord m) {
    final sms = _read(m);
    return sms != null && (sms.balance != null || sms.at != m.date);
  }

  static List<FinanceEntry> extract(Iterable<MessageRecord> messages) =>
      messages.map(parse).whereType<FinanceEntry>().toList();

  static int total(Iterable<FinanceEntry> entries, FinanceKind kind) =>
      entries.where((e) => e.kind == kind).fold(0, (sum, e) => sum + e.amountTomans);

  static List<AccountBalance> latestBalances(Iterable<MessageRecord> messages) =>
      balancesFromIncomingBankMessages(messages.where((m) =>
          !m.outgoing && MessageLogic.category(m) == MessageCategory.banking));

  /// The newest stated balance of every account, newest first.
  static List<AccountBalance> balancesFromIncomingBankMessages(Iterable<MessageRecord> messages) {
    // bank → account (null = the SMS named no account) → newest SMS stating a balance
    final latest = <String, Map<String?, _BankSms>>{};
    final moves = <_BankSms>[];
    for (final m in messages) {
      final sms = _read(m);
      if (sms == null || MessageLogic.suspicious(m.body)) continue;
      if (sms.balance == null) {
        if (sms.entry != null) moves.add(sms);
        continue;
      }
      final accounts = latest[sms.bank] ??= {};
      final seen = accounts[sms.account];
      if (seen == null || sms.isAfter(seen)) accounts[sms.account] = sms;
    }
    final out = <AccountBalance>[];
    latest.forEach((bank, accounts) {
      final unknown = accounts[null];
      final known = accounts.keys.whereType<String>().toList();
      // With one known account, an SMS without a number is about that same account.
      if (unknown != null && known.length == 1) {
        if (unknown.isAfter(accounts[known.single]!)) accounts[known.single] = unknown;
        accounts.remove(null);
      } else if (unknown != null && known.any((k) => !unknown.isAfter(accounts[k]!))) {
        accounts.remove(null); // Older than a known account: stale noise.
      }
      final single = accounts.length == 1;
      accounts.forEach((account, sms) {
        var count = 0, delta = 0;
        for (final move in moves) {
          if (move.bank != bank || !move.isAfter(sms)) continue;
          if (move.account == null ? !single : move.account != account && !(single && account == null)) continue;
          final entry = move.entry!, own = sms.entry;
          // Some banks send a second SMS about the very same transaction.
          if (own != null && own.kind == entry.kind && own.amountTomans == entry.amountTomans &&
              move.at.difference(sms.at) <= const Duration(minutes: 10)) {
            continue;
          }
          count++;
          delta += entry.signed;
        }
        out.add(AccountBalance(sms.message.sender, account, sms.balance!, sms.at, bank: bank,
            laterCount: count, laterDelta: delta, certain: account != null || single, body: sms.message.body));
      });
    });
    return out..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
  }

  static final _mentionsBalance = RegExp(r'(?:مانده|موجودی)[^\n\d]{0,20}\d');

  /// The newest unreadable SMS of each known bank that has no balance at all.
  static List<BankSample> unreadSamples(Iterable<MessageRecord> messages, List<AccountBalance> balances, DateTime now) {
    final read = {for (final b in balances) b.bank};
    final since = now.subtract(const Duration(days: 60));
    final newest = <String, MessageRecord>{};
    for (final m in messages) {
      if (m.outgoing || !m.date.isAfter(since)) continue;
      final bank = BankCatalog.nameOf(m.sender);
      if (bank == null || read.contains(bank) || !_mentionsBalance.hasMatch(normalize(m.body))) continue;
      final seen = newest[bank];
      if (seen == null || m.date.isAfter(seen.date)) newest[bank] = m;
    }
    return [for (final e in newest.entries) BankSample(e.key, e.value.sender, e.value.body)];
  }

  /// Whether an account belongs in the total. [choices] holds the user's own decisions as
  /// "+key" (always count) or "-key" (never count).
  static bool counts(AccountBalance b, DateTime now, [Set<String> choices = const {}]) {
    if (choices.contains('-${b.key}')) return false;
    if (choices.contains('+${b.key}')) return true;
    return b.certain && now.difference(b.updatedAt) <= staleAfter;
  }

  /// Sum of the current balance of every given account.
  static int totalBalance(Iterable<AccountBalance> balances) =>
      balances.fold(0, (sum, b) => sum + b.currentTomans);

  static String formatTomans(int amount) {
    final digits = amount.abs().toString();
    final parts = <String>[];
    for (var i = digits.length; i > 0; i -= 3) {
      final start = i - 3 < 0 ? 0 : i - 3;
      parts.insert(0, digits.substring(start, i));
    }
    return '${amount < 0 ? '-' : ''}${parts.join(',')} تومان';
  }
}
