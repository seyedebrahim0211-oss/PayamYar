import 'finance_logic.dart';

/// Turns a bank SMS into a sample that shows only its layout: every digit becomes 9 and every
/// word outside a fixed list of banking terms (names, shops, links…) becomes «…».
class BankTemplate {
  static const maxLength = 900;
  static final _digit = RegExp('[0-9۰-۹٠-٩]');
  static final _word = RegExp('[A-Za-z\u0621-\u065F\u066E-\u06D3]+');
  static final _mask = RegExp(r'^[xX]+$');

  static const _terms = 'بانک پست بلو بلوبانک قرض الحسنه موسسه اعتباری مشتری گرامی محترم شما '
      'حساب سپرده کارت شبا شماره کوتاه مدت بلند جاری پس انداز '
      'واریز برداشت خرید انتقال پرداخت کسر برگشت تراکنش مبلغ کارمزد سود قسط اقساط وام تسهیلات بدهی قبض چک پایا ساتنا پل '
      'موجودی مانده باقی باقیمانده فعلی جدید قبلی قابل استفاده کل نهایی واقعی اعتبار بستانکار بدهکار '
      'ریال تومان هزار میلیون میلیارد '
      'تاریخ ساعت زمان روز ماه سال مورخ سررسید مهلت '
      'فروردین اردیبهشت خرداد تیر مرداد شهریور مهر آبان آذر دی بهمن اسفند '
      'شنبه یکشنبه دوشنبه سه چهارشنبه پنجشنبه جمعه '
      'از به در با و تا را برای شد شده است می باشد گردید انجام موفق ناموفق '
      'اینترنتی اینترنت همراه موبایل خودپرداز پایانه فروشگاهی فروش درگاه شعبه پوز دستگاه خودکار الکترونیک '
      'کد پیگیری ارجاع سند رمز پویا شرح بابت نوع عملیات '
      'IR IRR ATM POS SMS PIN CARD BANK ACCOUNT BALANCE';

  static final Set<String> _known = {
    for (final word in _terms.split(' ')) word.toUpperCase(),
    for (final bank in FinanceLogic.bankNames) ...bank.split(' '),
  };

  static String redact(String body) {
    final layout = body.replaceAll(_digit, '9').replaceAllMapped(_word, (m) {
      final word = m[0]!;
      final plain = word.replaceAll('ي', 'ی').replaceAll('ى', 'ی').replaceAll('ك', 'ک')
          .replaceAll('أ', 'ا').toUpperCase();
      return _mask.hasMatch(word) || _known.contains(plain) ? word : '…';
    });
    return layout.length <= maxLength ? layout : layout.substring(0, maxLength);
  }
}
