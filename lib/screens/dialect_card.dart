import 'dart:async';
import '../sms_bridge.dart';

import '../jalali.dart';
import 'dart:convert';

import 'package:audioplayers/audioplayers.dart';
import '../dialect_store.dart';
import '../app_store.dart';
import 'compose_screen.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:flutter/material.dart';

import 'package:html/parser.dart' as html;

import 'package:shared_preferences/shared_preferences.dart';

const _source = 'https://honarmardomi.ir/gooyesh-boshruyeh/';

bool _officialAudio(String address) {
  final uri = Uri.tryParse(address);
  return uri != null &&
      uri.scheme == 'https' &&
      uri.host == 'honarmardomi.ir' &&
      uri.userInfo.isEmpty;
}

/// Preserve phrases and distinct meanings, including entries without recordings.
List<List<String>> dialectEntries(String body) {
  final entries = <List<String>>[];
  final seen = <String>{};
  for (final card
      in html.parse(body).querySelectorAll('article[data-kind="word"]')) {
    final word = card.querySelector('h3')?.text.trim() ?? '';
    final meaning = card.querySelector('.gy-mean')?.text.trim() ?? '';
    final url = card.querySelector('[data-au]')?.attributes['data-au'] ?? '';
    if (word.isNotEmpty &&
        seen.add(jsonEncode([word, meaning, _officialAudio(url) ? url : '']))) {
      final audio = _officialAudio(url) ? url : '';
      entries.add([word, meaning, audio]);
    }
  }
  return entries;
}

Future<void> contribute(BuildContext context, String mode,
    [String ref = '']) async {
  try {
    final uri = Uri.parse(_source).replace(queryParameters: {
      'py_contribute': mode,
      if (ref.isNotEmpty) 'ref': ref
    }, fragment: 'gy-contribution');
    if (await launchUrl(uri, mode: LaunchMode.inAppBrowserView)) return;
  } catch (_) {}
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('باز کردن فرم سایت ممکن نشد. اینترنت را بررسی کنید.')));
  }
}

class DialectCard extends StatefulWidget {
  const DialectCard({super.key, this.store});
  final AppStore? store;
  @override
  State<DialectCard> createState() => _Dialect();
}

class _Dialect extends State<DialectCard> with WidgetsBindingObserver {
  AudioPlayer? audio;
  Timer? delay;
  final favorites = <String>{};
  String query = '', filter = 'همه', letter = '', playing = '';
  int generation = 0;
  List<int> results = [];
  Lexicon? lex;
  String key(List<String> r) => r[3].isEmpty ? r[0] : r[3];
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    Dialects.signal.addListener(update);

    start();
  }

  Future<void> start() async {
    await Dialects.load();
    if (!mounted) return;
    update();
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    favorites.addAll(prefs.getStringList('dialect.favorites') ?? []);
    update();
    await Dialects.refresh(force: true);
    if (mounted) await Dialects.seen();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      generation++;
      audio?.stop();
      if (mounted) setState(() => playing = '');
    }
    if (state == AppLifecycleState.resumed) Dialects.refresh(force: true);
  }

  void update() {
    if (!mounted) return;
    final db = lex = Dialects.current;
    if (db == null) return;
    final ids = <int>[];
    for (int i = 0; i < db.rows.length; i++) {
      final r = db.rows[i];
      if (query.isNotEmpty && !db.search[i].contains(query)) continue;
      if (letter.isNotEmpty &&
          !dialectKey(r[0]).replaceFirst('آ', 'ا').startsWith(letter)) {
        continue;
      }
      if (filter == 'صوتی' && r[2].isEmpty ||
          filter == 'نشان‌شده' && !favorites.contains(key(r))) {
        continue;
      }
      ids.add(i);
    }
    if (filter == 'تازه‌ها') {
      ids.sort((a, b) => (int.tryParse(db.rows[b][3]) ?? 0)
          .compareTo(int.tryParse(db.rows[a][3]) ?? 0));
    } else {
      ids.sort((a, b) => db.search[a].compareTo(db.search[b]));
    }
    setState(() => results = ids);
  }

  Future<void> listen(String url) async {
    final cycle = ++generation;
    try {
      if (audio == null) {
        audio = AudioPlayer();
        audio!.onPlayerComplete.listen((_) {
          if (mounted) setState(() => playing = '');
        });
      }
      final player = audio!;
      await player.stop();
      if (!mounted || generation != cycle) return;
      setState(() => playing = playing == url ? '' : url);
      if (playing != '') {
        await player.play(UrlSource(url)).timeout(const Duration(seconds: 15));
      }
    } catch (_) {
      if (!mounted || generation != cycle) return;
      setState(() => playing = '');
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('پخش تلفظ ممکن نشد.')));
    }
  }

  @override
  void dispose() {
    generation++;
    delay?.cancel();
    Dialects.signal.removeListener(update);
    WidgetsBinding.instance.removeObserver(this);
    audio?.dispose();
    super.dispose();
  }

  Widget card(List<String> r) {
    final c = Theme.of(context).colorScheme;
    final id = key(r);
    final saved = favorites.contains(id);
    return Card(
        margin: const EdgeInsets.only(bottom: 12),
        elevation: 0,
        color: c.surface,
        shape: RoundedRectangleBorder(
            side: BorderSide(color: c.outlineVariant),
            borderRadius: BorderRadius.circular(22)),
        child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(children: [
                    Expanded(
                        child: Text(r[0],
                            style: TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.w900,
                                color: c.primary))),
                    IconButton(
                        tooltip: saved ? 'حذف نشان' : 'نشان کردن',
                        icon: Icon(
                            saved ? Icons.bookmark : Icons.bookmark_border,
                            color: c.primary),
                        onPressed: () async {
                          if (!favorites.remove(id)) favorites.add(id);
                          update();
                          (await SharedPreferences.getInstance()).setStringList(
                              'dialect.favorites', favorites.toList());
                        }),
                    IconButton(
                        tooltip: 'اشتراک‌گذاری',
                        onPressed: () => SmsBridge.shareText(
                            [
                              r[0],
                              r[1],
                              if (r[5] != '') r[5],
                              if (r[2] != '') r[2],
                              _source
                            ].join('\n'),
                            subject: 'گویش بشرویه'),
                        icon: const Icon(Icons.ios_share)),
                  ]),
                  if (r[4] != '')
                    Text(r[4], style: TextStyle(color: c.tertiary)),
                  Text(r[1],
                      style: const TextStyle(height: 1.75, fontSize: 16)),
                  if (r[5] != '')
                    Container(
                        margin: const EdgeInsets.only(top: 10),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                            color: c.surfaceContainerLow,
                            borderRadius: BorderRadius.circular(14)),
                        child: Text('«${r[5]}»')),
                  const Divider(height: 22),
                  Wrap(
                      spacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (r[2] != '')
                          FilledButton.tonalIcon(
                              onPressed: () => listen(r[2]),
                              icon: Icon(playing == r[2]
                                  ? Icons.stop_circle
                                  : Icons.play_circle_fill),
                              label: Text(playing == r[2] ? 'توقف' : 'تلفظ')),
                        TextButton.icon(
                            onPressed: () => contribute(context, 'audio', id),
                            icon: const Icon(Icons.mic_none),
                            label: const Text('صدای من')),
                        IconButton(
                            tooltip: 'پیشنهاد اصلاح',
                            onPressed: () => contribute(context, 'edit', id),
                            icon: const Icon(Icons.edit_outlined)),
                        if (widget.store != null)
                          IconButton(
                              tooltip: 'استفاده در پیام',
                              onPressed: () => Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                      builder: (_) => ComposeScreen(
                                          store: widget.store!,
                                          initialBody: r[0]))),
                              icon: const Icon(Icons.sms_outlined)),
                      ])
                ])));
  }

  @override
  Widget build(BuildContext context) {
    final db = lex;
    final c = Theme.of(context).colorScheme;
    final last = Dialects.checked;
    return Scaffold(
        appBar: AppBar(
            title: const FittedBox(child: Text('گنجینه گویش بشرویه')),
            actions: [
              IconButton(
                  tooltip: 'پیشنهادهای من',
                  onPressed: () => contribute(context, 'mine'),
                  icon: const Icon(Icons.history)),
              IconButton(
                  tooltip: 'بروزرسانی',
                  onPressed: Dialects.busy
                      ? null
                      : () => Dialects.refresh(force: true),
                  icon: const Icon(Icons.sync))
            ]),
        body: SafeArea(
            child: Center(
                child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 720),
                    child: db == null
                        ? const Center(child: CircularProgressIndicator())
                        : ListView.builder(
                            keyboardDismissBehavior:
                                ScrollViewKeyboardDismissBehavior.onDrag,
                            padding: const EdgeInsets.all(14),
                            itemCount: results.length + 1,
                            itemBuilder: (context, i) {
                              if (i > 0) return card(db.rows[results[i - 1]]);
                              return Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    DecoratedBox(
                                        decoration: BoxDecoration(
                                            gradient: const LinearGradient(
                                                colors: [
                                                  Color(0xff075b59),
                                                  Color(0xff087974)
                                                ]),
                                            borderRadius:
                                                BorderRadius.circular(24)),
                                        child: Padding(
                                            padding: const EdgeInsets.all(18),
                                            child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  Text(
                                                      '${Jalali.digits(db.rows.length)} واژه  •  ${Jalali.digits(db.rows.where((r) => r[2] != '').length)} تلفظ',
                                                      style: const TextStyle(
                                                          fontWeight:
                                                              FontWeight.w800,
                                                          color: Colors.white,
                                                          fontSize: 18)),
                                                  Text(
                                                      last == null ||
                                                              last.year < 2000
                                                          ? 'نسخه آفلاین'
                                                          : 'آخرین بررسی  ${Jalali.dayHeader(last)}  ${Jalali.time(last)}',
                                                      style: const TextStyle(
                                                          color: Colors.white)),
                                                  const SizedBox(height: 8),
                                                  Wrap(spacing: 8, children: [
                                                    FilledButton.tonalIcon(
                                                        onPressed: () =>
                                                            contribute(context,
                                                                'word'),
                                                        icon: const Icon(
                                                            Icons.add),
                                                        label: const Text(
                                                            'افزودن واژه')),
                                                    TextButton.icon(
                                                        onPressed: () =>
                                                            contribute(context,
                                                                'audio'),
                                                        style:
                                                            TextButton.styleFrom(
                                                                foregroundColor:
                                                                    Colors
                                                                        .white),
                                                        icon: const Icon(
                                                            Icons.mic_none),
                                                        label: const Text(
                                                            'ثبت تلفظ'))
                                                  ])
                                                ]))),
                                    if (Dialects.busy)
                                      const LinearProgressIndicator(),
                                    if (Dialects.error != null)
                                      Text(Dialects.error!,
                                          style: TextStyle(color: c.error)),
                                    const SizedBox(height: 14),
                                    TextField(
                                        onChanged: (value) {
                                          delay?.cancel();
                                          delay = Timer(
                                              const Duration(milliseconds: 160),
                                              () {
                                            query = dialectKey(value);
                                            update();
                                          });
                                        },
                                        decoration: const InputDecoration(
                                            prefixIcon: Icon(Icons.search),
                                            hintText: 'واژه، معنی یا تلفظ')),
                                    SingleChildScrollView(
                                        scrollDirection: Axis.horizontal,
                                        child: Row(children: [
                                          PopupMenuButton<String>(
                                              tooltip: 'حروف الفبا',
                                              onSelected: (v) {
                                                letter = v;
                                                update();
                                              },
                                              itemBuilder: (_) => [
                                                    for (final ch in [
                                                      '',
                                                      ...'ابپتثجچحخدذرزژسشصضطظعغفقکگلمنوهی'
                                                          .split('')
                                                    ])
                                                      PopupMenuItem(
                                                          value: ch,
                                                          child: Text(ch.isEmpty
                                                              ? 'همه حروف'
                                                              : ch))
                                                  ],
                                              child: Chip(
                                                  label: Text(letter.isEmpty
                                                      ? 'الفبا'
                                                      : letter),
                                                  avatar: const Icon(
                                                      Icons.expand_more))),
                                          for (final f in [
                                            'همه',
                                            'تازه‌ها',
                                            'صوتی',
                                            'نشان‌شده'
                                          ])
                                            Padding(
                                                padding:
                                                    const EdgeInsetsDirectional
                                                        .only(start: 6),
                                                child: ChoiceChip(
                                                    label: Text(f),
                                                    selected: filter == f,
                                                    onSelected: (_) {
                                                      filter = f;
                                                      update();
                                                    }))
                                        ])),
                                    Padding(
                                        padding: const EdgeInsets.symmetric(
                                            vertical: 10),
                                        child: Text(
                                            results.isEmpty
                                                ? 'واژه‌ای پیدا نشد'
                                                : '${Jalali.digits(results.length)} نتیجه',
                                            style:
                                                TextStyle(color: c.primary))),
                                  ]);
                            })))));
  }
}
