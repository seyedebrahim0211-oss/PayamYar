part of 'conversation_screen.dart';

typedef _Hit = ({int start, int end, String key, List<String> words});

class _Hints extends State<ChatDialectHints> {
  String? lastText;
  Lexicon? source;
  Object? hidden;
  List<_Hit> cached = [];
  bool expanded = true;
  String? dismissed;
  TextEditingValue? before;
  String? after;
  final choices = <String, String>{};
  @override
  void initState() {
    super.initState();
    widget.controller.addListener(onChange);
  }

  void onChange() {
    if (widget.controller.text.isEmpty) {
      dismissed = null;
      before = null;
      after = null;
      choices.clear();
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(onChange);
    super.dispose();
  }

  static final invalid = RegExp(r'[a-zA-Z0-9۰-۹٠-٩@#/_]');
  static final gap = RegExp(r'^[ \t]+$');
  List<_Hit> find(String s, Lexicon index) {
    final tokens = ChatDialectHints._word.allMatches(s).toList();
    final hits = <_Hit>[];
    for (int i = 0; i < tokens.length; i++) {
      final a = tokens[i].start;
      if (a > 0 && invalid.hasMatch(s[a - 1])) continue;
      _Hit? best;
      for (int j = i; j < tokens.length && j < i + 3; j++) {
        if (j > i &&
            !gap.hasMatch(s.substring(tokens[j - 1].end, tokens[j].start))) {
          break;
        }
        final b = tokens[j].end;
        if (b < s.length && invalid.hasMatch(s[b])) continue;
        final key = ChatDialectHints._key(s.substring(a, b));
        final words = index.lookup(key);
        if (words != null && !DialectPrefs.hidden.contains(key)) {
          best = (start: a, end: b, key: key, words: words);
        }
      }
      if (best != null) {
        hits.add(best);
        while (i + 1 < tokens.length && tokens[i + 1].start < best.end) {
          i++;
        }
      }
    }
    return hits;
  }

  TextEditingValue replace(TextEditingValue v, List<_Hit> hits) {
    String word(_Hit h) => choices[h.key] ?? h.words.first;
    int map(int pos) {
      var d = 0;
      for (final h in hits) {
        if (pos <= h.start) break;
        if (pos < h.end) return h.start + d + word(h).length;
        d += word(h).length - (h.end - h.start);
      }
      return pos + d;
    }

    final s = StringBuffer();
    var from = 0;
    for (final h in hits) {
      s.write(v.text.substring(from, h.start));
      s.write(word(h));
      from = h.end;
    }
    s.write(v.text.substring(from));
    return TextEditingValue(
        text: s.toString(),
        selection: v.selection.copyWith(
            baseOffset: map(v.selection.baseOffset),
            extentOffset: map(v.selection.extentOffset)));
  }

  void apply(TextEditingValue v, List<_Hit> hits) {
    if (widget.controller.text != v.text) return;
    final current = widget.controller.value;
    final next = replace(current, hits);
    if (next.text.length > 2000) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('متن جایگزین بیش از ۲۰۰۰ نویسه است.')));
      return;
    }
    before = current;
    after = next.text;
    widget.controller.value = next;
    widget.onEdit?.call();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: Listenable.merge([DialectPrefs.signal, Dialects.signal]),
      builder: (context, _) => ValueListenableBuilder(
          valueListenable: widget.controller,
          builder: (context, v, _) => FutureBuilder(
              future: Dialects.load(),
              initialData: Dialects.current,
              builder: (context, snap) {
                if (!DialectPrefs.enabled ||
                    v.text.isEmpty ||
                    snap.data == null ||
                    dismissed == v.text) {
                  return const SizedBox.shrink();
                }
                if (lastText != v.text ||
                    source != snap.data ||
                    hidden != DialectPrefs.signal.value) {
                  lastText = v.text;
                  source = snap.data;
                  hidden = DialectPrefs.signal.value;
                  cached = find(v.text, snap.data!);
                }
                final hits = cached;
                final precise = hits
                    .where((h) => snap.data!.exact.containsKey(h.key))
                    .toList();
                final undo = after == v.text && before != null;
                if (hits.isEmpty && !undo) return const SizedBox.shrink();
                final unique = <String, _Hit>{for (final h in hits) h.key: h};
                for (final h in hits) {
                  if (v.selection.extentOffset >= h.start &&
                      v.selection.extentOffset <= h.end) {
                    unique[h.key] = h;
                  }
                }
                final theme = Theme.of(context);
                return Card(
                    margin:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    color: theme.colorScheme.secondaryContainer,
                    child: AnimatedSize(
                        duration: const Duration(milliseconds: 160),
                        child:
                            Column(mainAxisSize: MainAxisSize.min, children: [
                          Row(children: [
                            Expanded(
                                child: InkWell(
                                    onTap: () =>
                                        setState(() => expanded = !expanded),
                                    child: Padding(
                                        padding: const EdgeInsets.all(8),
                                        child: Text(
                                            hits.isEmpty
                                                ? 'جایگزین شد'
                                                : 'بشرویگی بگو • ${Jalali.digits(unique.length)} واژه ${expanded ? '⌃' : '⌄'}',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style:
                                                theme.textTheme.labelLarge)))),
                            if (undo)
                              IconButton(
                                  tooltip: 'بازگردانی',
                                  icon: const Icon(Icons.undo),
                                  onPressed: () {
                                    if (widget.controller.text != after) return;
                                    after = null;
                                    widget.controller.value = before!;
                                    widget.onEdit?.call();
                                  }),
                            if (precise.isNotEmpty)
                              TextButton(
                                  child: const Text('پیش‌نمایش'),
                                  onPressed: () async {
                                    final ok = await showDialog<bool>(
                                        context: context,
                                        builder: (ctx) => AlertDialog(
                                                title: const Text(
                                                    'به گویش خودمون'),
                                                content: SingleChildScrollView(
                                                    child: Text(
                                                        replace(v, precise)
                                                            .text)),
                                                actions: [
                                                  TextButton(
                                                      onPressed: () =>
                                                          Navigator.pop(ctx),
                                                      child: const Text(
                                                          'فعلاً نه')),
                                                  FilledButton(
                                                      onPressed: () =>
                                                          Navigator.pop(
                                                              ctx, true),
                                                      child: const Text(
                                                          'جایگزینی همه'))
                                                ]));
                                    if (ok == true && mounted) {
                                      apply(v, precise);
                                    }
                                  }),
                            IconButton(
                                tooltip: 'بستن',
                                icon: const Icon(Icons.close, size: 18),
                                onPressed: () =>
                                    setState(() => dismissed = v.text)),
                          ]),
                          if (expanded && hits.isNotEmpty)
                            SizedBox(
                                height: 52,
                                child: ListView.builder(
                                    scrollDirection: Axis.horizontal,
                                    itemCount: unique.length,
                                    itemBuilder: (context, i) {
                                      final h = unique.values.elementAt(i);
                                      return Row(children: [
                                        PopupMenuButton<String>(
                                            tooltip: 'گزینه‌های واژه',
                                            onSelected: (action) {
                                              DialectPrefs.toggle(
                                                  h.key, action == 'hide');
                                            },
                                            itemBuilder: (_) => [
                                                  PopupMenuItem(
                                                      value: 'star',
                                                      child: Text(DialectPrefs
                                                              .stars
                                                              .contains(h.key)
                                                          ? 'حذف از علاقه‌مندی‌ها'
                                                          : 'افزودن به علاقه‌مندی‌ها')),
                                                  const PopupMenuItem(
                                                      value: 'hide',
                                                      child: Text(
                                                          'دیگر پیشنهاد نده'))
                                                ],
                                            child: Padding(
                                                padding:
                                                    const EdgeInsets.all(8),
                                                child: Text('${h.key} ‹',
                                                    style: theme.textTheme
                                                        .labelMedium))),
                                        for (final w in h.words)
                                          Padding(
                                              padding:
                                                  const EdgeInsetsDirectional
                                                      .only(end: 5),
                                              child: ActionChip(
                                                  label: Text(w),
                                                  tooltip:
                                                      snap.data!.definitions[w],
                                                  onPressed: () async {
                                                    if (!snap.data!.exact
                                                        .containsKey(h.key)) {
                                                      final yes = await showDialog<
                                                              bool>(
                                                          context: context,
                                                          builder: (ctx) =>
                                                              AlertDialog(
                                                                  title:
                                                                      Text(w),
                                                                  content: Text(snap
                                                                          .data!
                                                                          .definitions[w] ??
                                                                      ''),
                                                                  actions: [
                                                                    TextButton(
                                                                        onPressed: () =>
                                                                            Navigator.pop(
                                                                                ctx),
                                                                        child: const Text(
                                                                            'انصراف')),
                                                                    FilledButton(
                                                                        onPressed: () => Navigator.pop(
                                                                            ctx,
                                                                            true),
                                                                        child: Text(
                                                                            'جایگزین «${h.key}» شود'))
                                                                  ]));
                                                      if (!mounted ||
                                                          yes != true) {
                                                        return;
                                                      }
                                                    }
                                                    choices[h.key] = w;
                                                    apply(v, [h]);
                                                  })),
                                      ]);
                                    })),
                        ])));
              })));
}
