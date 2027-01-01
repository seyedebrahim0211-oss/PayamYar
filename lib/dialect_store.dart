import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

String dialectKey(String s) => s
    .replaceAll(_marks, '')
    .replaceAll('ك', 'ک')
    .replaceAll('ي', 'ی')
    .replaceAll('ى', 'ی')
    .replaceAll('أ', 'ا')
    .replaceAll('إ', 'ا')
    .trim()
    .replaceAll(_spaces, ' ');
final _marks = RegExp(r'[\u064B-\u065F\u0670\u0640\u200C\u200D]');
final _spaces = RegExp(r'\s+');
final _token = RegExp(r'^[آ-غف-یپچژگک]+$');
const _stop = {
  'برای',
  'این',
  'آن',
  'بودن',
  'شدن',
  'کردن',
  'کرد',
  'شده',
  'است',
  'شود',
  'باشد',
  'چیزی',
  'چیز',
  'کسی',
  'چند',
  'یک',
  'هست',
  'وقتی',
  'زمانی',
  'موقع',
  'معنی',
  'آوای',
  'حالت',
  'بعضی',
  'کار',
  'گویند',
  'مانند',
  'بسیار',
  'بیشتر',
  'دارد',
  'بدون',
  'کرده',
  'رفتن',
  'دارای',
  'مورد',
  'میشود',
  'میباشد',
  'شد',
  'کند',
  'مثال',
  'آمدن',
  'گفتن',
  'همان',
  'نشان',
  'کردند',
  'بوده',
  'شدند',
  'داشتن',
  'بود',
  'نام',
  'محل',
  'قرار',
  'میکند',
  'بکار',
  'گفته',
  'همراه',
  'روی',
  'میان',
  'داخل',
  'خود',
  'نوعی'
};

class Lexicon {
  Lexicon(this.rows, this.revision) {
    void add(Map<String, List<String>> dest, String k, String local) {
      if (k.length < 2 ||
          k.length > 48 ||
          k == dialectKey(local) ||
          _stop.contains(k)) {
        return;
      }
      final list = dest.putIfAbsent(k, () => []);
      if (!list.contains(local)) {
        if (dest == related && definitions[local]!.startsWith('آوای ')) {
          list.insert(0, local);
          if (list.length > 6) list.removeLast();
        } else if (list.length < 6) {
          list.add(local);
        }
      }
    }

    for (final row in rows) {
      search.add(dialectKey(row.join(' ')));
    }
    for (final row in (rows.toList()
      ..sort((a, b) => a[1].length.compareTo(b[1].length)))) {
      final local = row[0];

      if (local.isEmpty || local.length > 48) continue;
      definitions[local] = row[1];
      for (final meaning in row[1].split(RegExp(r'[،,؛;–—/\-]'))) {
        final k = dialectKey(meaning);
        final words = k.split(' ');
        if (words.length <= 3 && words.every(_token.hasMatch)) {
          add(exact, k, local);
        }
        for (final w in k.split(RegExp(r'[^آ-غف-یپچژگک]+'))) {
          if (w.length >= 4 || w == 'تاسف') add(related, w, local);
        }
      }
    }
    related.removeWhere(
        (k, v) => v.length > 5 && definitions[v.first]!.length > 36);
    for (final key in {...exact.keys, ...related.keys}) {
      if (key.length < 4 || key.length > 16 || key.contains(' ')) continue;
      for (var i = 0; i < key.length; i++) {
        final s = key.replaceRange(i, i + 1, '');
        (similar[s] ??= <String>{}).add(key);
      }
    }
  }
  final List<List<String>> rows;
  final String revision;
  final exact = <String, List<String>>{}, related = <String, List<String>>{};
  final similar = <String, Set<String>>{};
  final definitions = <String, String>{};
  final search = <String>[];
  static final verbs = RegExp(r' (?:کرد|کن|شد|شو)(?:ن|م|ی|یم|ید|ند|ه|د)?$');
  List<String>? lookup(String key) {
    final direct = exact[key];
    if (direct != null) return direct;
    final root = key.replaceFirst(verbs, '');
    final hit = exact[root] ?? related[root];
    if (hit != null) return hit;
    if (root.length < 5 ||
        root.length > 16 ||
        root.contains(' ') ||
        _stop.contains(root)) {
      return null;
    }
    final candidates = <String>{...?similar[root]};
    for (var i = 0; i < root.length; i++) {
      final s = root.replaceRange(i, i + 1, '');
      if (exact.containsKey(s) || related.containsKey(s)) candidates.add(s);
      for (final t in similar[s] ?? const <String>{}) {
        if (t.length == root.length && t.replaceRange(i, i + 1, '') == s) {
          candidates.add(t);
        }
      }
    }
    final dedup = root.replaceAllMapped(RegExp(r'(.)\1+'), (m) => m[1]!);
    if (dedup != root && (exact[dedup] ?? related[dedup]) != null) {
      return exact[dedup] ?? related[dedup];
    }
    if (candidates.length != 1) return null;
    return exact[candidates.first] ?? related[candidates.first];
  }
}

Lexicon parseLexicon(String raw) {
  final data = jsonDecode(raw);
  final list = (data is List ? data : data['rows']) as List;
  if (list.isEmpty ||
      list.length > 40000 ||
      data is Map && data['count'] != list.length) {
    throw const FormatException();
  }
  final rows = <List<String>>[];
  for (final item in list) {
    final r = List<String>.from(item as List);
    if (r.length < 3 || r[0].trim().isEmpty) throw const FormatException();
    while (r.length < 8) {
      r.add('');
    }
    final u = Uri.tryParse(r[2]);
    if (u == null ||
        u.scheme != 'https' ||
        u.host != 'honarmardomi.ir' ||
        u.userInfo.isNotEmpty) {
      r[2] = '';
    }
    rows.add(r);
  }
  return Lexicon(rows, data is Map ? data['revision'] as String : '');
}

class Dialects {
  static final signal = ValueNotifier(0);
  static Lexicon? current;
  static int added = 0;
  static DateTime? checked;
  static bool busy = false;
  static String? error;
  static Future<Lexicon>? _loading;
  static Future<Lexicon> load() =>
      current != null ? Future.value(current) : _loading ??= _read();
  static Future<File> _file() async =>
      File('${(await getApplicationSupportDirectory()).path}/dialect51.json');
  static Future<Lexicon> _read() async {
    if (!kIsWeb && !Platform.environment.containsKey('FLUTTER_TEST')) {
      try {
        final prefs = await SharedPreferences.getInstance();
        checked = DateTime.fromMillisecondsSinceEpoch(
            prefs.getInt('dialect.checked') ?? 0);
        added = prefs.getInt('dialect.added') ?? 0;
        final f = await _file();
        if (await f.exists()) {
          current = await compute(parseLexicon, await f.readAsString());
          return current!;
        }
      } catch (_) {}
    }
    final raw = await rootBundle.loadString('assets/dialect.json');
    current = await compute(parseLexicon, raw);
    return current!;
  }

  static Future<void> seen() async {
    added = 0;
    (await SharedPreferences.getInstance()).setInt('dialect.added', 0);
    signal.value++;
  }

  static Future<void> refresh({bool force = false}) async {
    if (busy || kIsWeb || Platform.environment.containsKey('FLUTTER_TEST')) {
      return;
    }
    busy = true;
    try {
      final old = await load();
      if (!force &&
          checked != null &&
          DateTime.now().difference(checked!).inMinutes.abs() < 30) {
        return;
      }
      error = null;
      signal.value++;
      final url = Uri.https('honarmardomi.ir',
          '/wp-json/honar/v1/payamyar-dialect', {'revision': old.revision});
      final res = await http.get(url).timeout(const Duration(seconds: 25));
      if (res.statusCode != 200 || res.bodyBytes.length > 16000000) {
        throw const FormatException();
      }
      final raw = utf8.decode(res.bodyBytes);
      final prefs = await SharedPreferences.getInstance();
      if (res.bodyBytes.length > 300) {
        final next = await compute(parseLexicon, raw);
        if (next.revision.isEmpty) throw const FormatException();
        final f = await _file();
        await File('${f.path}.tmp').writeAsString(raw, flush: true);
        await File('${f.path}.tmp').rename(f.path);
        final known = old.rows.map((r) => dialectKey(r[0])).toSet();
        added +=
            next.rows.where((r) => !known.contains(dialectKey(r[0]))).length;
        current = next;
        await prefs.setInt('dialect.added', added);
      } else if (jsonDecode(raw)['revision'] != old.revision ||
          old.revision.isEmpty) {
        throw const FormatException();
      }
      checked = DateTime.now();
      await prefs.setInt('dialect.checked', checked!.millisecondsSinceEpoch);
    } catch (_) {
      error = 'بروزرسانی انجام نشد. واژه‌های ذخیره‌شده در دسترس‌اند.';
    } finally {
      busy = false;
      signal.value++;
    }
  }
}
