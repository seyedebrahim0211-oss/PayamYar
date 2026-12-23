import 'dart:async' show unawaited;
import 'dart:ui' show PlatformDispatcher;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Keeps the last few technical errors on this phone, for the report the user chooses to send.
///
/// Errors can quote what the user typed or received. Only the kind of error and the place in
/// the app's own code are kept; message text, names and numbers never enter this list.
class ErrorLog {
  static const _key = 'error_log_v1';
  static const _max = 8;
  static Future<void> _writing = Future.value();

  static void install() {
    final previous = FlutterError.onError;
    FlutterError.onError = (details) {
      (previous ?? FlutterError.presentError)(details);
      record(details.exception, details.stack);
    };
    PlatformDispatcher.instance.onError = (error, stack) {
      record(error, stack);
      return false; // Still reported the usual way.
    };
  }

  static void record(Object error, StackTrace? stack) {
    final line = describe(error, stack);
    // One after another: two errors at once must not overwrite each other.
    _writing = _writing.then((_) => _add(line)).catchError((_) {});
    unawaited(_writing);
  }

  static Future<void> _add(String line) async {
    final p = await SharedPreferences.getInstance();
    final old = p.getStringList(_key) ?? const <String>[];
    // The same error on every frame is one entry.
    if (old.isNotEmpty && old.first.split('|').skip(1).join('|') == line) return;
    await p.setStringList(_key, ['${DateTime.now().millisecondsSinceEpoch}|$line', ...old.take(_max - 1)]);
  }

  /// Newest first, as (time, description).
  static Future<List<(DateTime, String)>> recent() async {
    await _writing;
    final p = await SharedPreferences.getInstance();
    return [
      for (final row in p.getStringList(_key) ?? const <String>[])
        if (int.tryParse(row.split('|').first) case final int at)
          (DateTime.fromMillisecondsSinceEpoch(at), row.substring(row.indexOf('|') + 1)),
    ];
  }

  static Future<void> clear() async => (await SharedPreferences.getInstance()).remove(_key);

  static final _frame = RegExp(r'package:payamyar/([\w/]+\.dart):(\d+)');

  static String describe(Object error, StackTrace? stack) {
    final kind = switch (error) {
      PlatformException(:final code) => 'PlatformException(${_plain(code)})',
      MissingPluginException() => 'MissingPluginException',
      _ => _plain(error.runtimeType.toString()),
    };
    final places = _frame.allMatches(stack?.toString() ?? '').take(4)
        .map((m) => '${m.group(1)}:${m.group(2)}').join(' < ');
    return places.isEmpty ? kind : '$kind @ $places';
  }

  static String _plain(String value) {
    final safe = value.replaceAll(RegExp(r'[^A-Za-z_<>, ]'), '');
    return safe.length > 60 ? safe.substring(0, 60) : safe;
  }
}
