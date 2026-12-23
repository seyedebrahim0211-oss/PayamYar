import 'app_settings.dart';
import 'jalali.dart';
import 'text_polish.dart';

/// What one broadcast costs and how long it takes, worked out before anything is queued.
class SendPlan {
  final int recipients;
  /// SMS parts of one message, signature included.
  final int parts;
  /// Toman per part; 0 when the user has not entered a price.
  final double price;
  const SendPlan({required this.recipients, required this.parts, this.price = 0});

  factory SendPlan.of(String text, int recipients, AppSettings? settings) => SendPlan(
    recipients: recipients, price: settings?.smsPrice ?? 0,
    parts: TextPolish.smsParts(settings?.withSignature(text) ?? text).parts);

  int get totalParts => recipients * parts;
  /// Null when no price is known: the app never guesses a tariff.
  int? get cost => price <= 0 ? null : (totalParts * price).round();

  /// Same pace as BulkQueuePolicy.estimateMs on the Android side.
  Duration get duration => Duration(milliseconds: (recipients * (parts * 2.5 > 4 ? parts * 2.5 : 4) * 1000).round());

  String get partsText => '${Jalali.digits(parts)} بخش × ${Jalali.digits(recipients)} نفر = '
      '${Jalali.digits(grouped(totalParts))} پیامک';
  String? get costText => cost == null ? null : 'حدود ${Jalali.digits(grouped(cost!))} تومان';
  String get durationText {
    final minutes = (duration.inSeconds / 60).ceil();
    if (minutes < 60) return 'حدود ${Jalali.digits(minutes)} دقیقه';
    final rest = minutes % 60;
    return 'حدود ${Jalali.digits(minutes ~/ 60)} ساعت${rest == 0 ? '' : ' و ${Jalali.digits(rest)} دقیقه'}';
  }

  static String grouped(int value) =>
      value.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+$)'), (_) => '٬');

  /// Reads "۱۲٫۵", "12.5" or "12/5" as a price; null when it is not a number.
  static double? parsePrice(String raw) {
    const from = '۰۱۲۳۴۵۶۷۸۹٠١٢٣٤٥٦٧٨٩';
    final plain = raw.trim().split('').map((c) {
      final at = from.indexOf(c);
      return at < 0 ? c : '${at % 10}';
    }).join().replaceAll(RegExp('[٫/]'), '.').replaceAll(RegExp('[٬, ]'), '');
    if (plain.isEmpty) return 0;
    final value = double.tryParse(plain);
    return value == null || !value.isFinite || value < 0 ? null : value;
  }

  /// The end of the no-sending window that [at] falls into, or null when sending is allowed.
  static DateTime? quietUntil(DateTime at, AppSettings? settings) {
    if (settings == null || !settings.sendQuiet) return null;
    final minute = at.hour * 60 + at.minute;
    final start = settings.sendQuietStart, end = settings.sendQuietEnd;
    final quiet = start <= end ? minute >= start && minute < end : minute >= start || minute < end;
    if (!quiet) return null;
    return DateTime(at.year, at.month, at.day + (minute < end ? 0 : 1), end ~/ 60, end % 60);
  }

  static String clock(int minutes) => Jalali.digits(
    '${(minutes ~/ 60).toString().padLeft(2, '0')}:${(minutes % 60).toString().padLeft(2, '0')}');
  /// "امروز ساعت ۱۴:۰۵", "فردا ساعت ۰۸:۰۰" or a full date.
  static String when(DateTime at, {DateTime? now}) {
    final days = Jalali.dayDiff(at, now ?? DateTime.now());
    final day = days == 1 ? 'فردا' : Jalali.dayHeader(at, now: now);
    return '$day ساعت ${Jalali.time(at)}';
  }
}
