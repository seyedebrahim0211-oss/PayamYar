import 'package:flutter/material.dart';
import '../jalali.dart';
import '../persian_sort.dart';
import '../recipient_suggestions.dart';

/// In-app contact list, without launching Android's external contact picker.
Future<Set<String>?> showContactPicker(
  BuildContext context, {
  required List<Map<String, String>> contacts,
  required Set<String> selected,
  int maxSelection = 500,
}) {
  return showModalBottomSheet<Set<String>>(
    context: context,
    showDragHandle: true,
    useSafeArea: true,
    isScrollControlled: true,
    builder: (_) => _ContactPicker(
      contacts: contacts,
      initial: selected,
      limit: maxSelection,
    ),
  );
}

class _ContactPicker extends StatefulWidget {
  final List<Map<String, String>> contacts;
  final Set<String> initial;
  final int limit;
  const _ContactPicker({
    required this.contacts,
    required this.initial,
    required this.limit,
  });

  @override
  State<_ContactPicker> createState() => _ContactPickerState();
}

class _ContactPickerState extends State<_ContactPicker> {
  final search = TextEditingController();
  late final Set<String> selected = {...widget.initial};

  @override
  void dispose() {
    scroll.dispose();
    search.dispose();
    super.dispose();
  }

  final scroll = ScrollController();
  late final _sorted = PersianSort.sorted(widget.contacts, (c) => c['name'] ?? '');
  String? _cachedFor;
  List<Map<String, String>> _filtered = const [];
  /// Section titles (String) and contacts, in display order.
  List<Object> _rows = const [];

  /// Rebuilt only when the search text changes, not on every tick of a checkbox.
  void _refilter() {
    final query = search.text.trim();
    if (query == _cachedFor) return;
    _cachedFor = query;
    if (query.isEmpty) {
      final starred = [for (final c in _sorted) if (c['starred'] == '1') c];
      _filtered = _sorted;
      _rows = [
        if (starred.isNotEmpty) ...['★ برگزیده‌ها', ...starred],
      ];
      String? letter;
      for (final c in _sorted) {
        if (c['starred'] == '1') continue;
        final section = PersianSort.section(c['name'] ?? '');
        if (section != letter) _rows.add(letter = section);
        _rows.add(c);
      }
    } else {
      final hits = RecipientSuggestions.rank(widget.contacts, const {}, query,
        limit: widget.contacts.length).toSet();
      _filtered = [for (final c in _sorted) if (hits.contains(c)) c];
      _rows = [..._filtered];
    }
  }

  /// Alphabetical like the list, then numbers that are not in the phone book.
  Set<String> get _result => {
    for (final c in _sorted) if (selected.contains(c['number'])) c['number']!,
    ...selected,
  };

  void _toggle(String number) {
    if (selected.contains(number)) {
      setState(() => selected.remove(number));
    } else if (selected.length < widget.limit) {
      setState(() => selected.add(number));
    } else {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('در هر نوبت حداکثر ${widget.limit} گیرنده انتخاب کنید.'),
      ));
    }
  }

  void _allVisible(List<Map<String, String>> visible) {
    final numbers = visible.map((c) => c['number']!).toSet();
    final allPicked = numbers.isNotEmpty && numbers.every(selected.contains);
    setState(() {
      if (allPicked) {
        selected.removeAll(numbers);
      } else {
        for (final number in numbers) {
          if (selected.length >= widget.limit) break;
          selected.add(number);
        }
      }
    });
    if (!allPicked && numbers.any((n) => !selected.contains(n))) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('حداکثر ${widget.limit} مخاطب انتخاب می‌شود؛ محدودیت‌های اپراتور ممکن است مستقل از این مقدار باشد.'),
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    _refilter();
    final visible = _filtered;
    final allPicked = visible.isNotEmpty &&
        visible.every((c) => selected.contains(c['number']));
    // Shrink above the keyboard so search results and the confirm button stay reachable.
    final mq = MediaQuery.of(context);
    final height = (mq.size.height - mq.viewInsets.bottom - mq.padding.top - 24)
        .clamp(240.0, mq.size.height * .83).toDouble();
    return Padding(
      padding: EdgeInsets.only(bottom: mq.viewInsets.bottom),
      child: SizedBox(
      height: height,
      child: Column(children: [
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(18, 2, 18, 8),
          child: Row(children: [
            const Icon(Icons.people_alt_outlined),
            const SizedBox(width: 8),
            Expanded(child: Text('انتخاب مخاطبان',
              style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800))),
            // Persian digits, consistent with the rest of the RTL UI.
            Text('${Jalali.digits(selected.length)} انتخاب‌شده',
              style: TextStyle(fontSize: 12, color: colors.primary, fontWeight: FontWeight.bold)),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: TextField(
            controller: search,
            autofocus: false,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              hintText: 'جستجوی نام یا شماره',
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: search.text.isEmpty ? null : IconButton(
                tooltip: 'پاک کردن جستجو',
                icon: const Icon(Icons.close_rounded),
                onPressed: () => setState(search.clear),
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          child: Row(children: [
            TextButton.icon(
              onPressed: visible.isEmpty ? null : () => _allVisible(visible),
              icon: Icon(allPicked ? Icons.deselect_rounded : Icons.select_all_rounded),
              label: Text(allPicked ? 'لغو انتخاب همه' : 'انتخاب همه نتایج'),
            ),
            const Spacer(),
            Text('${Jalali.digits(visible.length)} مخاطب',
              style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant)),
          ]),
        ),
        if (search.text.trim().isEmpty)
          const Padding(padding: EdgeInsets.fromLTRB(16, 0, 16, 7),
            child: Align(alignment: AlignmentDirectional.centerStart,
              child: Text('برگزیده‌ها، سپس به ترتیب حروف الفبا'))),
        const Divider(height: 1),
        Expanded(child: visible.isEmpty
          ? const Center(child: Text('مخاطبی پیدا نشد.'))
          : Scrollbar(controller: scroll, interactive: true, thickness: 7, child: ListView.builder(
              controller: scroll,
              itemCount: _rows.length,
              itemBuilder: (context, index) {
                final row = _rows[index];
                if (row is String) {
                  return Padding(padding: const EdgeInsets.fromLTRB(18, 12, 18, 4),
                    child: Text(row, style: TextStyle(color: colors.primary, fontWeight: FontWeight.w900)));
                }
                final c = row as Map<String, String>;
                final name = c['name'] ?? '';
                final number = c['number'] ?? '';
                final checked = selected.contains(number);
                return CheckboxListTile(
                  value: checked,
                  onChanged: (_) => _toggle(number),
                  controlAffinity: ListTileControlAffinity.leading,
                  secondary: CircleAvatar(
                    backgroundColor: colors.primaryContainer,
                    foregroundColor: colors.onPrimaryContainer,
                    // runes: never split an emoji or surrogate pair.
                    child: Text(name.isNotEmpty ? String.fromCharCode(name.runes.first) : '؟'),
                  ),
                  title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text(number, textDirection: TextDirection.ltr,
                    textAlign: TextAlign.right),
                );
              },
            ))),
        SafeArea(top: false, child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: FilledButton.icon(
            onPressed: () => Navigator.of(context).pop(_result),
            icon: const Icon(Icons.check_rounded),
            label: Text('تأیید ${Jalali.digits(selected.length)} مخاطب'),
          ),
        )),
      ]),
    ));
  }
}
