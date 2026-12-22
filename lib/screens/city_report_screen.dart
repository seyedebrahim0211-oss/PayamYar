import 'dart:async' show unawaited;
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PlatformException;
import '../app_store.dart';
import '../city_report.dart';
import '../contacts/contacts_data.dart' show ContactsBridge;
import '../jalali.dart';
import '../sms_bridge.dart';
import '../text_polish.dart';
import 'conversation_screen.dart';

const _title = 'سامانه ۱۳۷ شهرداری';

/// Contact-like card fixed above the inbox; it does not scroll away and cannot be unpinned.
class CityReportCard extends StatelessWidget {
  final AppStore store;
  const CityReportCard({super.key, required this.store});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
      child: Material(
        color: scheme.primaryContainer.withValues(alpha: .55),
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          key: const ValueKey('city-137-card'),
          borderRadius: BorderRadius.circular(20),
          onTap: () {
            FocusManager.instance.primaryFocus?.unfocus();
            Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (_) => CityReportScreen(store: store)));
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Row(children: [
              CircleAvatar(radius: 20, backgroundColor: scheme.primary,
                child: Icon(Icons.location_city_rounded, color: scheme.onPrimary, size: 22)),
              const SizedBox(width: 12),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  const Flexible(child: Text(_title, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800))),
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
                    decoration: BoxDecoration(color: scheme.tertiaryContainer,
                      borderRadius: BorderRadius.circular(9)),
                    child: Text('آزمایشی', style: TextStyle(fontSize: 10,
                      fontWeight: FontWeight.w700, color: scheme.onTertiaryContainer))),
                ]),
                Text('گزارش خرابی شهری؛ پیامکی یا اینترنتی', maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
              ])),
              Icon(Icons.push_pin_outlined, size: 16, color: scheme.primary),
            ]),
          ),
        ),
      ),
    );
  }
}

class CityReportScreen extends StatefulWidget {
  final AppStore store;
  const CityReportScreen({super.key, required this.store});
  @override
  State<CityReportScreen> createState() => _CityReportScreenState();
}

class _CityReportScreenState extends State<CityReportScreen> {
  final place = TextEditingController();
  final details = TextEditingController();
  final phone = TextEditingController();
  final name = TextEditingController();
  String category = CityReport.categories.first;
  bool online = false;
  bool busy = false;
  bool locating = false;
  bool refreshing = false;
  CityLocation? location;
  Uint8List? photo;
  List<SavedCityReport> mine = const [];
  String number = '';
  // One ID per distinct report, so a retry after a timeout is not filed twice.
  String _requestId = '';
  String _requestFor = '';

  CityReport get report => CityReport(category: category, place: place.text,
    details: details.text, phone: phone.text, name: name.text, location: location);

  @override
  void initState() {
    super.initState();
    unawaited(_loadNumber());
    unawaited(_loadMine());
  }

  Future<void> _loadNumber() async {
    final cached = await CityReportService.smsNumber();
    if (mounted) setState(() => number = cached);
    if (!widget.store.android) return;
    await CityReportService.refreshConfig();
    final fresh = await CityReportService.smsNumber();
    if (mounted && fresh != number) setState(() => number = fresh);
  }

  Future<void> _loadMine() async {
    final saved = await CityReportService.saved();
    if (!mounted) return;
    setState(() => mine = saved);
    if (widget.store.android && saved.any((r) => !r.closed)) await _refreshStatuses();
  }

  Future<void> _refreshStatuses() async {
    if (refreshing) return;
    setState(() => refreshing = true);
    try {
      final fresh = await CityReportService.refreshStatuses();
      if (mounted) setState(() => mine = fresh);
    } finally {
      if (mounted) setState(() => refreshing = false);
    }
  }

  Future<void> _locate() async {
    setState(() => locating = true);
    try {
      final found = await CityLocation.current();
      if (mounted && found != null) setState(() => location = found);
    } on PlatformException catch (e) {
      _notice(e.message ?? 'موقعیت پیدا نشد.');
    } catch (_) {
      _notice('خواندن موقعیت روی این دستگاه در دسترس نیست.');
    } finally {
      if (mounted) setState(() => locating = false);
    }
  }

  Future<void> _pickPhoto() async {
    try {
      // The native picker returns a small re-encoded JPEG, without the camera's hidden data.
      final bytes = await ContactsBridge.pickPhoto();
      if (bytes == null || !mounted) return;
      if (!CityReportService.isJpeg(bytes) || bytes.length > CityReportService.maxPhotoBytes) {
        _notice('این عکس قابل استفاده نیست؛ عکس دیگری انتخاب کنید.');
        return;
      }
      setState(() => photo = bytes);
    } catch (_) {
      _notice('انتخاب عکس انجام نشد.');
    }
  }

  @override
  void dispose() {
    place.dispose();
    details.dispose();
    phone.dispose();
    name.dispose();
    super.dispose();
  }

  void _notice(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _editNumber() async {
    var typed = number;
    final value = await showDialog<String>(context: context, builder: (dialog) => AlertDialog(
      title: const Text('شماره دریافت گزارش پیامکی'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        const Text('در نسخه آزمایشی، گزارش پیامکی به این شماره می‌رود. اگر خالی بماند، شماره‌ای که مدیر در سایت تعیین کرده استفاده می‌شود.'),
        const SizedBox(height: 12),
        TextFormField(initialValue: number, autofocus: true, keyboardType: TextInputType.phone,
          textDirection: TextDirection.ltr, onChanged: (v) => typed = v,
          decoration: const InputDecoration(labelText: 'شماره گیرنده')),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dialog), child: const Text('انصراف')),
        FilledButton(onPressed: () => Navigator.pop(dialog, typed), child: const Text('ذخیره')),
      ],
    ));
    if (value == null) return;
    if (value.trim().isNotEmpty && !CityReportService.isNumber(value)) {
      _notice('شماره معتبر نیست.');
      return;
    }
    await CityReportService.saveSmsNumber(value);
    final saved = await CityReportService.smsNumber();
    if (mounted) setState(() => number = saved);
  }

  Future<void> _submit() async {
    if (busy) return;
    final problem = report.problem;
    if (problem != null) { _notice(problem); return; }
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => busy = true);
    try {
      if (online) {
        await _sendOnline();
      } else {
        await _sendSms();
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _sendSms() async {
    if (number.isEmpty) await _editNumber();
    if (!mounted || number.isEmpty) return;
    final text = report.text;
    final to = number;
    final confirmed = await showDialog<bool>(context: context, builder: (dialog) => AlertDialog(
      title: const Text('ارسال گزارش با پیامک'),
      content: SingleChildScrollView(child: Text(
        'گیرنده: \u2066$to\u2069\n'
        'هزینه: ${Jalali.digits(TextPolish.smsParts(text).parts)} پیامک از سیم‌کارت شما\n\n$text')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('انصراف')),
        FilledButton(onPressed: () => Navigator.pop(dialog, true), child: const Text('ارسال')),
      ],
    ));
    if (confirmed != true || !mounted) return;
    final pending = await widget.store.send(to, text, exactBody: true);
    if (!mounted || (pending == null && widget.store.android)) return; // The reason was already shown.
    // The chat shows the undo window and the real sent/delivered state.
    Navigator.of(context).pushReplacement(MaterialPageRoute<void>(
      builder: (_) => ConversationScreen(store: widget.store, address: to)));
  }

  Future<void> _sendOnline() async {
    final current = report;
    final image = photo;
    final fingerprint = '${current.toJson().values.join('\n')}\n${image == null ? 0 : identityHashCode(image)}';
    if (_requestFor != fingerprint) {
      _requestFor = fingerprint;
      _requestId = CityReportService.newRequestId();
    }
    try {
      final receipt = await CityReportService.submit(current, requestId: _requestId, photo: image);
      try {
        await CityReportService.remember(receipt.code, current.category, _requestId);
      } catch (_) { /* The report is filed; only its tracking on this phone is lost. */ }
      final saved = await CityReportService.saved();
      if (!mounted) return;
      place.clear();
      details.clear();
      _requestFor = '';
      setState(() { mine = saved; location = null; photo = null; });
      await showDialog<void>(context: context, builder: (dialog) => AlertDialog(
        icon: const Icon(Icons.check_circle_outline_rounded),
        title: const Text('گزارش ثبت شد'),
        content: SelectableText('کد پیگیری: \u2066${receipt.code}\u2069\n'
          '${receipt.duplicate ? 'این مورد قبلاً هم گزارش شده بود؛ گزارش شما به همان مورد اضافه شد.\n' : ''}'
          'وضعیت رسیدگی را پایین همین صفحه در «گزارش‌های من» ببینید.'),
        actions: [FilledButton(onPressed: () => Navigator.pop(dialog), child: const Text('باشه'))],
      ));
    } on CityServiceMissing {
      _notice('ثبت خودکار هنوز روی سایت فعال نشده است؛ «ارسال دستی با بله یا ایتا» یا پیامک را انتخاب کنید.');
    } on StateError catch (e) {
      _notice(e.message);
    } catch (_) {
      _notice('اتصال اینترنت برقرار نشد. متن محفوظ است؛ دوباره تلاش کنید یا «پیامکی» را انتخاب کنید.');
    }
  }

  Future<void> _share() async {
    final problem = report.problem;
    if (problem != null) { _notice(problem); return; }
    var opened = false;
    try {
      opened = await SmsBridge.shareText(report.text, subject: 'گزارش ۱۳۷ (آزمایشی)', title: 'ارسال گزارش با بله، ایتا یا…');
    } catch (_) { /* Reported below. */ }
    if (!opened) _notice('اشتراک‌گذاری در دسترس نیست.');
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('$_title (آزمایشی)'), actions: [
        IconButton(tooltip: 'شماره دریافت گزارش پیامکی', icon: const Icon(Icons.tune_rounded),
          onPressed: busy ? null : _editNumber),
      ]),
      body: ListView(
        padding: EdgeInsets.fromLTRB(16, 4, 16, 24 + MediaQuery.paddingOf(context).bottom),
        children: [
          Card(color: scheme.tertiaryContainer, child: Padding(
            padding: const EdgeInsets.all(12),
            child: Text('نسخه آزمایشی است و هنوز جای تماس رسمی با شهرداری را نمی‌گیرد. در خطر فوری با ۱۱۰، ۱۱۵ یا ۱۲۵ تماس بگیرید.',
              style: TextStyle(color: scheme.onTertiaryContainer, fontSize: 12.5, height: 1.7)))),
          const SizedBox(height: 12),
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: false, icon: Icon(Icons.sms_outlined), label: Text('پیامکی')),
              ButtonSegment(value: true, icon: Icon(Icons.wifi_rounded), label: Text('اینترنتی')),
            ],
            selected: {online},
            onSelectionChanged: busy ? null : (v) => setState(() => online = v.first)),
          const SizedBox(height: 6),
          Text(online
              ? 'گزارش به سایت می‌رود و از آنجا در بله یا ایتا به مسئولان تعیین‌شده می‌رسد.'
              : number.isEmpty
                  ? 'بدون اینترنت کار می‌کند. شماره گیرنده هنوز تعیین نشده است.'
                  : 'بدون اینترنت کار می‌کند. گیرنده: \u2066$number\u2069',
            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
          const SizedBox(height: 16),
          Text('نوع خرابی', style: TextStyle(color: scheme.primary, fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Wrap(spacing: 8, runSpacing: 4, children: [
            for (final c in CityReport.categories)
              ChoiceChip(label: Text(c), selected: category == c,
                onSelected: (_) => setState(() => category = c)),
          ]),
          const SizedBox(height: 14),
          TextField(controller: place, maxLength: CityReport.maxPlace, minLines: 1, maxLines: 3,
            decoration: const InputDecoration(labelText: 'محل خرابی',
              hintText: 'خیابان، کوچه و نزدیک‌ترین نشانه')),
          const SizedBox(height: 4),
          Align(alignment: AlignmentDirectional.centerStart, child: location == null
              ? OutlinedButton.icon(
                  onPressed: busy || locating ? null : _locate,
                  icon: locating
                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.my_location_rounded),
                  label: Text(locating ? 'در حال یافتن موقعیت…' : 'افزودن موقعیت من'))
              : InputChip(
                  avatar: const Icon(Icons.location_on_rounded, size: 18),
                  label: Text(location!.accuracy < 0 ? 'موقعیت اضافه شد'
                      : 'موقعیت اضافه شد (دقت ${Jalali.digits(location!.accuracy.round())} متر)'),
                  onDeleted: busy ? null : () => setState(() => location = null))),
          const SizedBox(height: 10),
          const SizedBox(height: 6),
          TextField(controller: details, maxLength: CityReport.maxDetails, minLines: 3, maxLines: 6,
            decoration: const InputDecoration(labelText: 'شرح مشکل', alignLabelWithHint: true)),
          const SizedBox(height: 4),
          TextField(controller: name, maxLength: CityReport.maxName,
            decoration: InputDecoration(labelText: 'نام شما (اختیاری)', helperMaxLines: 2,
              helperText: online ? null : 'شماره سیم‌کارت و نام شما برای پیگیری به مسئولان می‌رسد.')),
          if (online) ...[
            const SizedBox(height: 6),
            Align(alignment: AlignmentDirectional.centerStart, child: photo == null
                ? OutlinedButton.icon(onPressed: busy ? null : _pickPhoto,
                    icon: const Icon(Icons.add_a_photo_outlined), label: const Text('افزودن عکس خرابی'))
                : Stack(children: [
                    ClipRRect(borderRadius: BorderRadius.circular(14),
                      child: Image.memory(photo!, width: 130, height: 100, fit: BoxFit.cover)),
                    PositionedDirectional(top: 0, end: 0, child: IconButton.filledTonal(
                      tooltip: 'حذف عکس', iconSize: 18,
                      onPressed: busy ? null : () => setState(() => photo = null),
                      icon: const Icon(Icons.close_rounded))),
                  ])),
            const SizedBox(height: 12),
            TextField(controller: phone, keyboardType: TextInputType.phone, textDirection: TextDirection.ltr,
              decoration: const InputDecoration(labelText: 'شماره تماس برای پیگیری (اختیاری)')),
          ],
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: busy ? null : _submit,
            icon: busy
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.send_rounded),
            label: Text(online ? 'ثبت گزارش اینترنتی' : 'ادامه و ارسال پیامک')),
          if (online) ...[
            const SizedBox(height: 8),
            OutlinedButton.icon(onPressed: busy ? null : _share,
              icon: const Icon(Icons.share_rounded), label: const Text('ارسال دستی با بله یا ایتا')),
          ],
          if (mine.isNotEmpty) ...[
            const SizedBox(height: 22),
            Row(children: [
              Expanded(child: Text('گزارش‌های من', style: TextStyle(color: scheme.primary, fontWeight: FontWeight.w700))),
              IconButton(tooltip: 'به‌روزرسانی وضعیت', onPressed: refreshing ? null : _refreshStatuses,
                icon: refreshing
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.refresh_rounded)),
            ]),
            for (final r in mine)
              Card(child: ListTile(
                title: Text(r.category),
                subtitle: Text('\u2066${r.code}\u2069 • ${Jalali.short(r.date)}${r.note.isEmpty ? '' : '\n${r.note}'}'),
                trailing: Text(r.statusLabel, style: TextStyle(fontWeight: FontWeight.w700,
                  color: r.status == 'done' ? const Color(0xFF2E9E6A)
                      : r.status == 'rejected' ? scheme.error : scheme.primary)))),
          ],
        ],
      ),
    );
  }
}
