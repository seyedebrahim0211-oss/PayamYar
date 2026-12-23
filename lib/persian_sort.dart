/// Alphabetical order for names in a Persian phone book.
///
/// Plain string comparison follows Unicode, where پ چ ژ گ ک ی come after every other letter,
/// and the Arabic ي/ك typed by many keyboards would start sections of their own.
abstract final class PersianSort {
  static const _letters = 'آابپتثجچحخدذرزژسشصضطظعغفقکگلمنوهی';
  static const _same = {'ي': 'ی', 'ى': 'ی', 'ئ': 'ی', 'ك': 'ک', 'أ': 'ا', 'إ': 'ا', 'ٱ': 'ا',
    'ؤ': 'و', 'ة': 'ه', 'ۀ': 'ه', 'ہ': 'ه', 'ھ': 'ه'};
  static final _rank = {
    for (var i = 0; i < _letters.length; i++) _letters.codeUnitAt(i): 0x100 + i,
    for (final e in _same.entries) e.key.codeUnitAt(0): 0x100 + _letters.indexOf(e.value),
  };

  /// Compares with [String.compareTo]: Persian names, then Latin, then bare numbers.
  /// Emoji, punctuation, half-spaces and vowel marks do not affect the order.
  static String key(String name) {
    final out = StringBuffer();
    var letters = false;
    for (final c in name.trim().toLowerCase().runes) {
      final persian = _rank[c];
      if (persian != null) {
        letters = true;
        out.writeCharCode(persian);
      } else if (c >= 0x61 && c <= 0x7A) {
        letters = true;
        out.writeCharCode(0x200 + c);
      } else if (_digit(c) case final digit?) {
        out.writeCharCode(0x300 + digit);
      } else if (c == 0x20 && out.isNotEmpty) {
        out.writeCharCode(0x20);
      }
    }
    return letters ? out.toString() : '\u{FFFD}$out';
  }

  /// The heading a name belongs under: its first letter, or '#' for bare numbers.
  static String section(String name) {
    for (final c in name.trim().toLowerCase().runes) {
      final persian = _rank[c];
      if (persian != null) return _letters[persian - 0x100];
      if (c >= 0x61 && c <= 0x7A) return String.fromCharCode(c).toUpperCase();
    }
    return '#';
  }

  static List<T> sorted<T>(Iterable<T> items, String Function(T item) name) {
    final keyed = [for (final (i, item) in items.indexed) (key(name(item)), i, item)]
      ..sort((a, b) {
        final order = a.$1.compareTo(b.$1);
        return order != 0 ? order : a.$2.compareTo(b.$2); // Equal names keep their order.
      });
    return [for (final row in keyed) row.$3];
  }

  static int? _digit(int c) {
    if (c >= 0x30 && c <= 0x39) return c - 0x30;
    if (c >= 0x6F0 && c <= 0x6F9) return c - 0x6F0;
    if (c >= 0x660 && c <= 0x669) return c - 0x660;
    return null;
  }
}
