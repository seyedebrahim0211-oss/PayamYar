import 'staff_desk.dart';
import 'dart:async' show Timer, unawaited;
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData, PlatformException;
import 'package:url_launcher/url_launcher.dart';
import '../app_store.dart';
import '../security/vault.dart';
import '../city_report.dart';
import '../contacts/contacts_data.dart' show ContactsBridge;
import '../design/tokens.dart';
import '../jalali.dart';
import '../message_logic.dart';
import '../text_polish.dart';
import 'conversation_screen.dart';
import 'citizen_desk.dart';

const _title = 'سامانه ۱۳۷ شهرداری بشرویه';
// White text stays readable on every point of this gradient, in light and dark mode.
const _gradient = LinearGradient(begin: AlignmentDirectional.centerStart, end: AlignmentDirectional.centerEnd,
  colors: [SColor.tealDeep, SColor.teal]);

const _icons = <String, IconData>{
  'آسفالت و چالهٔ معبر': Icons.edit_road_rounded,
  'روشنایی': Icons.lightbulb_outline_rounded,
  'زباله و نظافت': Icons.delete_outline_rounded,
  'آب‌گرفتگی و جوی': Icons.water_drop_outlined,
  'فضای سبز': Icons.park_outlined,
  'تابلو و ترافیک': Icons.traffic_outlined,
  'سایر': Icons.more_horiz_rounded,
};

/// The municipality's black emblem, always on a white plate so it also reads in dark mode.
class CityLogo extends StatelessWidget {
  final double size;
  const CityLogo({super.key, required this.size});
  @override
  Widget build(BuildContext context) => Container(
    width: size, height: size, padding: EdgeInsets.all(size * .07),
    decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
    child: Image.asset('assets/boshruyeh-municipality.webp', filterQuality: FilterQuality.medium,
      excludeFromSemantics: true));
}

/// Fixed above the inbox; it does not scroll away and cannot be unpinned.
class CityReportCard extends StatefulWidget {
  final AppStore store;
  const CityReportCard({super.key, required this.store});
  @override
  State<CityReportCard> createState() => _CityReportCardState();
}

class _CityReportCardState extends State<CityReportCard> {
  static bool _refreshed = false;

  @override
  void initState() {
    super.initState();
    // Once per launch, so the first report can already be sent without internet.
    if (widget.store.android && !_refreshed) {
      _refreshed = true;
      unawaited(CityReportService.refreshConfig());
    }
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
    child: Material(
      color: SColor.tealDeep,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: Ink(
        decoration: const BoxDecoration(gradient: _gradient),
        child: InkWell(
          key: const ValueKey('city-137-card'),
          onTap: () {
            FocusManager.instance.primaryFocus?.unfocus();
            Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (_) => CityReportScreen(store: widget.store)));
          },
          child: const Padding(
            padding: EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            child: Row(children: [
              CityLogo(size: 44),
              SizedBox(width: 11),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                FittedBox(fit: BoxFit.scaleDown, child: Text(_title, maxLines: 1,
                  style: TextStyle(color: Colors.white, fontSize: 15.5, fontWeight: FontWeight.w800))),
                Text('خرابی شهر را در چند ثانیه گزارش دهید', maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: Colors.white, fontSize: 12)),
              ])),
              SizedBox(width: 8),
              CircleAvatar(radius: 15, backgroundColor: SColor.gold,
                child: Icon(Icons.arrow_forward_rounded, size: 18, color: SColor.tealNight)),
            ]),
          ),
        ),
      ),
    ),
  );
}

/// One row of «گزارش‌های من», from the internet service or from the phone's own sent SMS.
class _Filed {
  final DateTime date;
  final CityReportText text;
  final String category;
  final String status;
  final IconData icon;
  /// 0 waiting, 1 good, 2 bad.
  final int tone;
  final SavedCityReport? online;
  final PendingSend? pending;
  final String address;
  const _Filed({required this.date, required this.text, required this.category, required this.status,
    required this.icon, required this.tone, this.online, this.pending, this.address = ''});

  factory _Filed.fromOnline(SavedCityReport r, {String address = ''}) => _Filed(address: address, date: r.date, text: CityReportText(r.text),
    category: r.category, status: r.statusLabel, online: r,
    icon: switch (r.status) {
      'done' => Icons.check_circle_rounded, 'rejected' => Icons.cancel_rounded,
      'review' => Icons.engineering_rounded, _ => Icons.inbox_rounded,
    },
    tone: r.status == 'done' ? 1 : r.status == 'rejected' ? 2 : 0);

  factory _Filed.fromPending(PendingSend p) => _Filed(date: p.deadline, text: CityReportText(p.body),
    category: CityReportText(p.body).field('نوع'), status: 'در صف ارسال', icon: Icons.schedule_rounded,
    tone: 0, pending: p, address: p.to);

  factory _Filed.fromSms(MessageRecord m) {
    final (status, icon, tone) = m.type == 5 ? ('ارسال نشد', Icons.error_outline_rounded, 2)
        : m.sendUnconfirmed ? ('ارسال تأیید نشد', Icons.help_outline_rounded, 0)
        : m.type == 4 || m.type == 6 ? ('در حال ارسال', Icons.schedule_rounded, 0)
        : m.delivery == 0 ? ('تحویل شد', Icons.done_all_rounded, 1)
        : m.failedSendOrDelivery ? ('تحویل ناموفق', Icons.error_outline_rounded, 2)
        : ('ارسال شد', Icons.done_rounded, 1);
    return _Filed(date: m.date, text: CityReportText(m.body), category: CityReportText(m.body).field('نوع'),
      status: status, icon: icon, tone: tone, address: m.sender);
  }
}

class CityReportScreen extends StatefulWidget {
  final AppStore store;
  const CityReportScreen({super.key, required this.store});
  @override
  State<CityReportScreen> createState() => _CityReportScreenState();
}

class _CityReportScreenState extends State<CityReportScreen> with SingleTickerProviderStateMixin {
  late final tabs = TabController(length: 2, vsync: this)..addListener(_onTab);
  final place = TextEditingController();
  final details = TextEditingController();
  final phone = TextEditingController();
  final name = TextEditingController();
  String category = '';
  /// Whether the municipality's server accepted internet reports when last asked.
  bool onlineOpen = false;
  bool online = false, pickedMode=false;
  Future<void> offlineList()async{
   try{
    final slots=await CityReportService.pendingList();
    if(!mounted)return;
    await showDialog<void>(context:context,builder:(ctx)=>SimpleDialog(title:const Text('صف رمزدار گزارش‌ها'),children:[
     if(slots.isEmpty)const ListTile(title:Text('گزارش در انتظار ارسال ندارید.')),
     for(final e in slots.entries)ListTile(title:Text(e.value),trailing:IconButton(tooltip:'بررسی و لغو',icon:const Icon(Icons.delete_outline),onPressed:()async{
      final item=await CityReportService.pending(e.key);
      if(!ctx.mounted||item==null)return;
      final ok=await showDialog<bool>(context:ctx,builder:(d)=>AlertDialog(title:const Text('گزارش از صف حذف شود؟'),content:SingleChildScrollView(child:Text(item['details'])),actions:[
       TextButton(onPressed:()=>Navigator.pop(d),child:const Text('بازگشت')),
       FilledButton(onPressed:()=>Navigator.pop(d,true),child:const Text('حذف از صف'))]));
      if(ok==true&&ctx.mounted){Navigator.pop(ctx);final done=await CityReportService.cancel(e.key,item['secret']);if(mounted)_notice(done?'از صف حذف شد.':'ارسال آغاز شده یا صف تغییر کرده است.');}
     })),
     if(slots.isNotEmpty)SimpleDialogOption(onPressed:()async{Navigator.pop(ctx);await CityReportService.retryQueue();if(mounted)await _loadMine();},child:const Text('تلاش دوباره برای ارسال')),
     SimpleDialogOption(onPressed:()=>Navigator.pop(ctx),child:const Text('بستن'))
    ]));
   }catch(_){if(mounted)_notice('خواندن صف گزارش‌ها ممکن نشد.');}
  }
  bool anonymous = false;
  Future<void> services() async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>CitizenDesk(support:(kind){
      setState((){category=kind;online=true;});
      tabs.animateTo(0);
    })));
    if(mounted) await _loadMine();
  }
  Future<void> suggestPhoto() async {
    final bytes=photo;
    if(bytes==null)return;
    try{
      final tags=await CityReportService.native.invokeListMethod<String>('cityPhotoLabels',{'bytes':bytes});
      if(!mounted||photo!=bytes)return;
      final kind=CityReportService.suggestCategory(tags??[]);
      if(kind==null){_notice('موضوع مشخص نیست. دسته را دستی انتخاب کنید.');return;}
      final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
        title:const Text('موضوع پیشنهادی از روی عکس'),content:Text('$kind\nاین پیشنهاد نوع خرابی را قطعی تشخیص نمی‌دهد.'),
        actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('انصراف')),
          FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('انتخاب موضوع'))]));
      if(ok==true&&mounted&&photo==bytes)setState(()=>category=kind);
    }catch(_){_notice('تشخیص تصویر ممکن نشد. موضوع را دستی انتخاب کنید.');}
  }
  Future<void> dictate() async {
    try{
      final words=await CityReportService.native.invokeMethod<String>('dictate137');
      if(!mounted)return;
      if(words==null){_notice('تشخیص گفتار در دسترس نیست یا لغو شد.');return;}
      final value='${details.text} $words'.trim();
      details.text=value.substring(0,value.length.clamp(0,CityReport.maxDetails));
    }catch(_){_notice('تشخیص گفتار در دسترس نیست.');}
  }
  Future<void> saveOffline() async {
    final current=report;
    if(current.problem!=null){_notice(current.problem!);return;}
    final yes=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
      title:const Text('ذخیره رمزدار و ارسال خودکار'),
      content:const Text('این گزارش با عکس و اطلاعات واردشده در گوشی ذخیره می‌شود. در اولین فرصت هنگام اجرای برنامه به شهرداری ارسال می‌شود.'),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('لغو')),
        FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('ذخیره و ارسال خودکار'))]));
    if(yes!=true||!mounted)return;
    try{
      final fingerprint='${current.toJson().values.join('\n')}\n${photo == null ? 0 : identityHashCode(photo)}';
      await CityReportService.queue(current,_requestFor==fingerprint?_requestId:CityReportService.newRequestId(),photo);
      if(!mounted)return;
      setState(_clearForm);
      _notice('گزارش در صف ارسال قرار گرفت.');
      await CityReportService.retryQueue();
      if(mounted)await _loadMine();
    }catch(_){_notice('صف پنج‌تایی پر است یا ذخیره ممکن نیست. متن گزارش محفوظ است.');}
  }
  bool busy = false;
  bool locating = false;
  bool refreshing = false;
  final smsResults = <String, SavedCityReport>{};
  static final _proof = RegExp(r'^گزارش ۱۳۷ PY([a-f0-9]{64})\s');
  String? _tag(String body) => _proof.firstMatch(body)?.group(1);
  Timer? retry;
  int lastTab = 0;

  _Filed _smsRow(MessageRecord m) {
    final r = smsResults[_tag(m.body)];
    return r == null ? _Filed.fromSms(m) : _Filed.fromOnline(r, address: m.sender);
  }
  CityLocation? location;
  Uint8List? photo;
  List<SavedCityReport> mine = const [];
  String number = '';
  // One ID per distinct report, so a retry after a timeout is not filed twice.
  String _requestId = '';
  String _requestFor = '';

  CityReport get report => CityReport(category: category, place: place.text,
    details: details.text, phone: anonymous ? '' : phone.text, name: anonymous ? '' : name.text, location: location);

  @override
  void initState() {
    super.initState();
    unawaited(_loadConfig());
    unawaited(_loadMine());
  }

  void _onTab() {
    if (lastTab != tabs.index) {
      lastTab = tabs.index;
      if (lastTab == 1 && widget.store.android) unawaited(_refreshStatuses());
    }
    if (tabs.indexIsChanging) FocusManager.instance.primaryFocus?.unfocus();
    if (mounted) setState(() {});
  }

  Future<void> _loadConfig({bool fresh = true}) async {
    if (fresh && widget.store.android) {
      await _loadConfig(fresh: false);
      await CityReportService.refreshConfig();
    }
    final savedNumber = await CityReportService.smsNumber();
    final open = await CityReportService.onlineOpen();
    if (!mounted) return;
    setState(() {
      number = savedNumber;
      onlineOpen = open;
      if(!pickedMode&&!busy&&open)online=true;
    });
  }

  Future<void> _loadMine() async {
    final saved = await CityReportService.saved();
    if (!mounted) return;
    setState(() => mine = saved);
    if (widget.store.android && (saved.isNotEmpty || widget.store.messages.any((m) => m.outgoing && _tag(m.body) != null))) await _refreshStatuses();
  }

  Future<void> _refreshStatuses() async {
    if (refreshing) return;
    setState(() => refreshing = true);
    try {
      final rows = widget.store.messages.where((m) =>
        m.outgoing && m.type != 3 && m.type != 5 && _tag(m.body) != null).toList()
        ..sort((a, b) => b.date.compareTo(a.date));
      final updates = <String, SavedCityReport>{};
      await Future.wait(rows.take(30).map((m) async {
        final tag = _tag(m.body)!;
        final r = await CityReportService.smsStatus(tag, m.date, m.body);
        if (r != null) updates[tag] = r;
      }));
      if (!mounted) return;
      final changed=updates.entries.any((e)=>smsResults[e.key]!=null && smsResults[e.key]!.status!=e.value.status);
      smsResults.addAll(updates);
      final fresh = await CityReportService.refreshStatuses();
      if(changed||fresh.any((r)=>mine.any((old)=>old.code==r.code&&old.status!=r.status))){
        try{await CityReportService.native.invokeMethod<bool>('cityNotice');}catch(_){}
      }
      if (mounted) setState(() => mine = fresh);
    } finally {
      if (mounted) setState(() => refreshing = false);
    }
  }

  List<_Filed> _filed() {
    final store = widget.store;
    final now = DateTime.now();
    final sent = [for (final m in store.messages)
      if (m.outgoing && m.type != 3 && CityReportText.isReport(m.body)) m];
    return [
      for (final r in mine) _Filed.fromOnline(r),
      // A queued copy gives way to Android's own row as soon as that exists.
      for (final p in store.pendingSends)
        if (CityReportText.isReport(p.body) && (p.deadline.isAfter(now) || !sent.any((m) =>
            m.body.trim() == p.body.trim() && m.date.isAfter(p.deadline.subtract(const Duration(seconds: 20))))))
          _Filed.fromPending(p),
      for (final m in sent) _smsRow(m),
    ]..sort((a, b) => b.date.compareTo(a.date));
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

  Future<void> _pickPhoto(Future<Uint8List?> Function() source) async {
    try {
      // The native picker returns a small re-encoded JPEG, without the camera's hidden data.
      final bytes = await source();
      if (bytes == null || !mounted) return;
      if (!CityReportService.isJpeg(bytes) || bytes.length > CityReportService.maxPhotoBytes) {
        _notice('این عکس قابل استفاده نیست؛ عکس دیگری انتخاب کنید.');
        return;
      }
      setState(() => photo = bytes);
    } on PlatformException catch (e) {
      _notice(e.message ?? 'انتخاب عکس انجام نشد.');
    } catch (_) {
      _notice('انتخاب عکس انجام نشد.');
    }
  }

  @override
  void dispose() {
    retry?.cancel();
    tabs.dispose();
    place.dispose();
    details.dispose();
    phone.dispose();
    name.dispose();
    super.dispose();
  }

  void _notice(String text, {bool offerSms = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text),
        duration: Duration(seconds: offerSms ? 10 : 4),
        action: !offerSms ? null : SnackBarAction(label: 'با پیامک',
          onPressed: () { if (mounted) setState(() => online = false); })));
  }

  void _clearForm() {
    place.clear();
    details.clear();
    _requestFor = '';
    category = '';
    location = null;
    photo = null;
  }

  Future<void> _submit() async {
    if (busy) return;
    final problem = report.problem;
    if (problem != null) { _notice(problem); return; }
    FocusManager.instance.primaryFocus?.unfocus();
    await (online ? _whileBusy(_sendOnline) : _sendSms());
  }

  Future<T> _whileBusy<T>(Future<T> Function() work) async {
    setState(() => busy = true);
    try {
      return await work();
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _sendSms() async {
    if (number.isEmpty) await _whileBusy(_loadConfig);
    if (!mounted) return;
    if (number.isEmpty) {
      _notice('برای بار اول یک لحظه اینترنت را روشن کنید تا شماره سامانه دریافت شود؛ بعد از آن بدون اینترنت هم کار می‌کند.');
      return;
    }
    final secret = CityReportService.newRequestId();
    final proof = CityReportService.smsProof(secret);
    final text = report.text.replaceFirst(CityReportText.marker, '${CityReportText.marker} PY$proof');
    final to = number;
    final scheme = Theme.of(context).colorScheme;
    final confirmed = await showDialog<bool>(context: context, builder: (dialog) => AlertDialog(
      title: const Text('گزارش شما آماده است'),
      content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(width: double.infinity, padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: scheme.primaryContainer.withValues(alpha: .5),
              borderRadius: SRadius.all(SRadius.tile)),
            child: Text(text, style: const TextStyle(height: 1.7))),
          const SizedBox(height: 10),
          Text('گیرنده: سامانه ۱۳۷ (\u2066$to\u2069)\n'
            'هزینه: ${Jalali.digits(TextPolish.smsParts(text).parts)} پیامک از سیم‌کارت شما\n'
            'شماره سیم‌کارت شما برای پیگیری به مسئولان می‌رسد.',
            style: TextStyle(fontSize: SType.small, height: 1.7, color: scheme.onSurfaceVariant)),
        ])),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('ویرایش')),
        FilledButton(onPressed: () => Navigator.pop(dialog, true), child: const Text('ارسال')),
      ],
    ));
    if (confirmed != true || !mounted) return;
    // Nothing is being sent while the dialog waits for an answer, so it shows no spinner.
    if (widget.store.android) {
      try {
        await Vault.put(CityReportService.smsKey(proof), secret);
      } catch (_) {
        if (mounted) _notice('کلید پیگیری ذخیره نشد. پیامک ارسال نشد.');
        return;
      }
    }
    if (!mounted) return;
    final pending = await _whileBusy(() => widget.store.send(to, text, exactBody: true));
    if (!mounted || (pending == null && widget.store.android)) return; // The reason was already shown.
    // «گزارش‌های من» shows the undo window and the real sent/delivered state.
    retry?.cancel();
    if (widget.store.android) {
      retry = Timer(const Duration(seconds: 25), () {
        if (mounted && tabs.index == 1) unawaited(_refreshStatuses());
      });
    }
    setState(_clearForm);
    tabs.animateTo(1);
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
        await CityReportService.remember(receipt.code, current.category, _requestId, text: current.text);
      } catch (_) {
        _notice('گزارش ثبت شد ولی ذخیره پیگیری روی گوشی ممکن نشد. کد را یادداشت کنید.');
      }
      final saved = await CityReportService.saved();
      if (!mounted) return;
      setState(() { mine = saved; _clearForm(); });
      await showDialog<void>(context: context, builder: (dialog) => AlertDialog(
        icon: const Icon(Icons.check_circle_outline_rounded),
        title: const Text('گزارش ثبت شد'),
        content: SelectableText('کد پیگیری: \u2066${receipt.code}\u2069\n'
          '${receipt.duplicate ? 'این مورد قبلاً هم گزارش شده بود؛ گزارش شما به همان مورد اضافه شد.\n' : ''}'
          '${image==null?'':receipt.photoSaved?'تصویر ذخیره شد.\n':'ذخیره تصویر تأیید نشد.\n'}'
          'وضعیت رسیدگی را در «گزارش‌های من» ببینید.'),
        actions: [FilledButton(onPressed: () => Navigator.pop(dialog), child: const Text('باشه'))],
      ));
      if (mounted) tabs.animateTo(1);
    } on CityServiceMissing {
      if (mounted) setState(() => onlineOpen = false);
      _notice('سامانه الان گزارش اینترنتی نمی‌پذیرد. متن شما محفوظ است.', offerSms: true);
    } on StateError catch (e) {
      _notice(e.message);
    } catch (_) {
      _notice('اتصال اینترنت برقرار نشد. متن محفوظ است؛ دوباره تلاش کنید یا بدون اینترنت بفرستید.', offerSms: true);
    }
  }

  Color _tone(int tone) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return switch (tone) {
      1 => dark ? SColor.successNight : SColor.success,
      2 => dark ? SColor.dangerNight : SColor.danger,
      _ => dark ? SColor.warningNight : SColor.warning,
    };
  }

  InputDecoration _box({String? label, String? hint}) {
    final theme = Theme.of(context);
    OutlineInputBorder line(Color color, double width) => OutlineInputBorder(
      borderRadius: SRadius.all(SRadius.field), borderSide: BorderSide(color: color, width: width));
    return InputDecoration(labelText: label, hintText: hint, counterText: '', filled: true,
      fillColor: theme.scaffoldBackgroundColor,
      hintStyle: TextStyle(fontSize: SType.body, color: theme.colorScheme.onSurfaceVariant),
      labelStyle: TextStyle(fontSize: SType.body, color: theme.colorScheme.onSurfaceVariant),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      enabledBorder: line(theme.colorScheme.outline.withValues(alpha: .55), 1),
      focusedBorder: line(theme.colorScheme.primary, 1.8));
  }

  Widget _step(String number, String title, List<Widget> children) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: scheme.surface, borderRadius: SRadius.all(SRadius.card),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: .6))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          CircleAvatar(radius: 13, backgroundColor: scheme.primaryContainer, child: Text(number,
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: scheme.onPrimaryContainer))),
          const SizedBox(width: 9),
          Expanded(child: Text(title, style: const TextStyle(fontSize: SType.h3, fontWeight: FontWeight.w800))),
        ]),
        const SizedBox(height: 12),
        ...children,
      ]),
    );
  }

  Widget _categoryTile(String value) {
    final scheme = Theme.of(context).colorScheme;
    final selected = category == value;
    final color = selected ? Colors.white : scheme.onSurface;
    return Semantics(button: true, selected: selected, child: Material(
      color: selected ? SColor.teal : scheme.primaryContainer.withValues(alpha: .38),
      borderRadius: SRadius.all(SRadius.tile),
      child: InkWell(
        borderRadius: SRadius.all(SRadius.tile),
        onTap: busy ? null : () => setState(() => category = value),
        child: Padding(padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(_icons[value], size: 25, color: selected ? Colors.white : scheme.primary),
            const SizedBox(height: 5),
            Text(value, textAlign: TextAlign.center, maxLines: 3, overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11.5, height: 1.35, fontWeight: FontWeight.w700, color: color)),
          ])),
      ),
    ));
  }

  Widget _categories() {
    final columns = MediaQuery.textScalerOf(context).scale(10) > 12 ? 3 : 4;
    const all = CityReport.categories;
    return Column(children: [
      for (var i = 0; i < all.length; i += columns)
        Padding(padding: const EdgeInsets.only(bottom: 7), child: IntrinsicHeight(child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (var j = i; j < i + columns; j++) ...[
              if (j > i) const SizedBox(width: 7),
              Expanded(child: j < all.length ? _categoryTile(all[j]) : const SizedBox.shrink()),
            ],
          ]))),
    ]);
  }

  Widget _form() {
    final scheme = Theme.of(context).colorScheme;
    return SingleChildScrollView(
      key: const ValueKey('city-137-form'),
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SegmentedButton<bool>(
          segments: const [
            ButtonSegment(value: false, icon: Icon(Icons.sms_outlined), label: Text('پیامکی')),
            ButtonSegment(value: true, icon: Icon(Icons.wifi_rounded), label: Text('اینترنتی')),
          ],
          selected: {online},
          onSelectionChanged: busy ? null : (v) {
            setState(() {pickedMode=true;online = v.first;});
            // The admin may have opened the service since the page was loaded.
            if (online && !onlineOpen && widget.store.android) unawaited(_loadConfig());
          }),
        Padding(padding: const EdgeInsets.fromLTRB(6, 7, 6, 12), child: Text(
          !online ? 'بدون اینترنت هم ارسال می‌شود. پیامک عکس ندارد؛ برای عکس، روش دیگر را بزنید.'
              : onlineOpen ? 'با عکس؛ گزارش از سایت سامانه مستقیم به ربات بلهٔ مسئولان می‌رسد.'
              : 'سامانه هنوز گزارش اینترنتی را باز نکرده یا گوشی به اینترنت وصل نیست. '
                'می‌توانید امتحان کنید یا پیامک بفرستید.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: SType.small, height: 1.6,
            color: online && !onlineOpen ? _tone(0) : scheme.onSurfaceVariant))),
        if(widget.store.android) Wrap(spacing:6,children:[
          ActionChip(avatar:const Icon(Icons.history),label:const Text('بازیابی پیامکی و گزارش‌های اطراف'),onPressed:services),
          ActionChip(avatar:const Icon(Icons.camera_alt_outlined),label:const Text('گزارش فوری'),onPressed:busy||locating?null:()async{
            setState((){online=true;if(category.isEmpty)category='سایر';});
            await _pickPhoto(ContactsBridge.takePhoto);
            if(mounted&&photo!=null&&location==null)await _locate();
            if(mounted&&photo!=null)_notice('موضوع و توضیح را بررسی و سپس ارسال کنید.');
          })
        ]),
        _step('۱', 'چه مشکلی دیده‌اید؟', [_categories()]),
        _step('۲', 'کجاست؟', [
          if (location == null)
            FilledButton.tonalIcon(
              onPressed: busy || locating ? null : _locate,
              icon: locating
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.my_location_rounded),
              label: Text(locating ? 'در حال یافتن موقعیت…' : 'افزودن موقعیت من'))
          else
            Align(alignment: AlignmentDirectional.centerStart, child: InputChip(
              avatar: Icon(Icons.location_on_rounded, size: 18, color: _tone(1)),
              label: Text(location!.accuracy < 0 ? 'موقعیت اضافه شد'
                  : 'موقعیت اضافه شد (دقت ${Jalali.digits(location!.accuracy.round())} متر)'),
              onDeleted: busy ? null : () => setState(() => location = null))),
          const SizedBox(height: 10),
          TextField(controller: place, maxLength: CityReport.maxPlace, minLines: 1, maxLines: 3,
            decoration: _box(label: 'نشانی یا نزدیک‌ترین نشانه', hint: 'مثلاً خیابان امام، روبه‌روی پارک')),
        ]),
        _step('۳', 'کوتاه توضیح دهید', [
          TextField(controller: details, maxLength: CityReport.maxDetails, minLines: 2, maxLines: 6,
            decoration: _box(hint: 'مثلاً چراغ معبر از دیشب خاموش است')),
          const SizedBox(height: 10),
          if(widget.store.android) Wrap(children:[
            TextButton.icon(icon:const Icon(Icons.mic_none),onPressed:busy?null:dictate,label:const Text('گفتار فارسی با سرویس گوشی')),
            if(online) TextButton.icon(onPressed:busy?null:saveOffline,icon:const Icon(Icons.cloud_upload_outlined),label:const Text('ذخیره آفلاین و ارسال خودکار')),
          ]),
          if(widget.store.android) SwitchListTile(value:anonymous,title:const Text('بدون نام برای کارشناس'),subtitle:Text(online?'نام و شماره ارسال نمی‌شود.':'شماره سیم‌کارت در سامانه ثبت می‌شود.'),onChanged:busy?null:(v)=>setState(()=>anonymous=v)),
          if(!anonymous) TextField(controller: name, maxLength: CityReport.maxName,
            decoration: _box(label: 'نام شما (اختیاری)')),
          if (online) ...[
            const SizedBox(height: 10),
            if(!anonymous) TextField(controller: phone, keyboardType: TextInputType.phone, textDirection: TextDirection.ltr,
              decoration: _box(label: 'شماره تماس برای پیگیری (اختیاری)')),
            const SizedBox(height: 10),
            if(photo!=null&&widget.store.android) OutlinedButton.icon(icon:const Icon(Icons.image_search),label:const Text('پیشنهاد موضوع از عکس روی گوشی'),onPressed:busy?null:()=>_whileBusy(suggestPhoto)),
            Align(alignment: AlignmentDirectional.centerStart, child: photo == null
                ? Wrap(spacing: 8, runSpacing: 6, children: [
                    OutlinedButton.icon(onPressed: busy ? null : () => _pickPhoto(ContactsBridge.takePhoto),
                      icon: const Icon(Icons.photo_camera_outlined), label: const Text('گرفتن عکس')),
                    OutlinedButton.icon(onPressed: busy ? null : () => _pickPhoto(ContactsBridge.pickPhoto),
                      icon: const Icon(Icons.add_a_photo_outlined), label: const Text('افزودن عکس خرابی')),
                  ])
                : Stack(children: [
                    ClipRRect(borderRadius: BorderRadius.circular(14),
                      child: Image.memory(photo!, width: 130, height: 100, fit: BoxFit.cover)),
                    PositionedDirectional(top: 0, end: 0, child: IconButton.filledTonal(
                      tooltip: 'حذف عکس', iconSize: 18,
                      onPressed: busy ? null : () => setState(() => photo = null),
                      icon: const Icon(Icons.close_rounded))),
                  ])),
          ],
        ]),
        Text('در خطر فوری با ۱۱۰، ۱۱۵ یا ۱۲۵ تماس بگیرید.', textAlign: TextAlign.center,
          style: TextStyle(fontSize: SType.small, color: scheme.onSurfaceVariant)),
      ]),
    );
  }

  Widget _statusPill(_Filed f) {
    final color = _tone(f.tone);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: color.withValues(alpha: .13), borderRadius: SRadius.all(SRadius.pill)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(f.icon, size: 14, color: color),
        const SizedBox(width: 4),
        Text(f.status, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: color)),
      ]));
  }

  String _when(DateTime d) => '${Jalali.dayHeader(d)}، ساعت ${Jalali.time(d)}';

  Widget _reportCard(_Filed f) {
    final scheme = Theme.of(context).colorScheme;
    final muted = TextStyle(fontSize: SType.small, height: 1.6, color: scheme.onSurfaceVariant);
    final place = f.text.field('محل');
    final note = f.online?.note ?? '';
    return Padding(padding: const EdgeInsets.only(bottom: 10), child: Material(
      color: scheme.surface,
      shape: RoundedRectangleBorder(borderRadius: SRadius.all(SRadius.card),
        side: BorderSide(color: scheme.outlineVariant.withValues(alpha: .6))),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _showReport(f),
        child: Padding(padding: const EdgeInsets.all(12), child: Row(
          crossAxisAlignment: CrossAxisAlignment.start, children: [
            CircleAvatar(radius: 21, backgroundColor: scheme.primaryContainer,
              child: Icon(_icons[f.category] ?? Icons.more_horiz_rounded, color: scheme.primary)),
            const SizedBox(width: 11),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                Text(f.category, style: const TextStyle(fontSize: SType.body, fontWeight: FontWeight.w800)),
                _statusPill(f),
              ]),
              const SizedBox(height: 3),
              if (place.isNotEmpty || f.text.mapLink != null)
                Text(place.isEmpty ? 'موقعیت روی نقشه' : place, maxLines: 1, overflow: TextOverflow.ellipsis, style: muted),
              Text('${f.online == null || f.address.isNotEmpty ? 'پیامکی' : 'اینترنتی'} • ${_when(f.date)}', style: muted),
              if (f.online == null && f.pending == null)
                Text(_tag(f.text.raw) == null ? 'این پیامک کلید پیگیری ندارد.' :
                  'ثبت در شهرداری هنوز تأیید نشده. برای به‌روزرسانی با اینترنت صفحه را پایین بکشید.', style: muted),
              if (note.isNotEmpty) Text('پاسخ: $note', style: muted.copyWith(color: scheme.onSurface)),
              if (f.online?.after == true) Text('📷 عکس بعد از تعمیر رسیده است', style: muted.copyWith(color: scheme.primary)),
            ])),
            if (f.pending != null && f.pending!.deadline.isAfter(DateTime.now()))
              TextButton(onPressed: () => widget.store.undo(f.pending!), child: const Text('لغو')),
          ])),
      ),
    ));
  }

  Future<void> _showReport(_Filed f) async {
    final scheme = Theme.of(context).colorScheme;
    final link = f.text.mapLink;
    final after = f.online?.after == true ? CityReportService.afterPhoto(f.online!) : null;
    final rows = <(String, String)>[
      if (f.online != null) ('کد پیگیری', '\u2066${f.online!.code}\u2069'),
      ('زمان', _when(f.date)),
      ('روش', f.online == null || f.address.isNotEmpty ? 'پیامکی' : 'اینترنتی'),
      for (final label in const ['محل', 'نام', 'شرح'])
        if (f.text.field(label).isNotEmpty) (label, f.text.field(label)),
      if ((f.online?.note ?? '').isNotEmpty) ('پاسخ مسئول', f.online!.note),
    ];
    await showModalBottomSheet<void>(context: context, isScrollControlled: true, showDragHandle: true,
      builder: (sheet) => SafeArea(child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(child: Text(f.category, style: const TextStyle(fontSize: SType.h2, fontWeight: FontWeight.w800))),
            _statusPill(f),
          ]),
          const SizedBox(height: 12),
          for (final (label, value) in rows)
            Padding(padding: const EdgeInsets.only(bottom: 10), child: Row(
              crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(width: 86, child: Text(label,
                  style: TextStyle(fontSize: SType.small, color: scheme.onSurfaceVariant))),
                Expanded(child: SelectableText(value, style: const TextStyle(height: 1.6))),
              ])),
          if (after != null) ...[
            const Text('بعد از تعمیر', style: TextStyle(fontWeight: FontWeight.w800)),
            const SizedBox(height: 6),
            FutureBuilder<Uint8List?>(future: after, builder: (_, snap) {
              if (snap.connectionState != ConnectionState.done) {
                return const Padding(padding: EdgeInsets.all(20), child: Center(child: CircularProgressIndicator()));
              }
              return snap.data == null
                ? const Text('عکس الان باز نشد؛ اینترنت را بررسی و دوباره امتحان کنید.')
                : ClipRRect(borderRadius: BorderRadius.circular(14), child: ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 340),
                    child: Image.memory(snap.data!, fit: BoxFit.contain, cacheWidth: 1200,
                      semanticLabel: 'عکس محل بعد از تعمیر')));
            }),
            const SizedBox(height: 12),
          ],
          Wrap(spacing: 8, runSpacing: 4, children: [
            if(widget.store.android) FilledButton.icon(icon:const Icon(Icons.timeline),label:Text(f.online==null?'بازیابی با شماره':'مراحل، گفت‌وگو و امتیاز'),onPressed:()async{
              Navigator.pop(sheet);
              await Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>CitizenDesk(report:f.online)));
              if(mounted)await _loadMine();
            }),
            if (link != null) OutlinedButton.icon(icon: const Icon(Icons.map_outlined), label: const Text('دیدن روی نقشه'),
              onPressed: () => launchUrl(Uri.parse(link), mode: LaunchMode.externalApplication)),
            if (f.online != null) OutlinedButton.icon(icon: const Icon(Icons.copy_rounded), label: const Text('کپی کد پیگیری'),
              onPressed: () {
                Clipboard.setData(ClipboardData(text: f.online!.code));
                Navigator.pop(sheet);
                _notice('کد پیگیری کپی شد.');
              }),
            if (f.online == null || f.address.isNotEmpty) OutlinedButton.icon(icon: const Icon(Icons.chat_outlined), label: const Text('دیدن در گفتگو'),
              onPressed: () {
                Navigator.pop(sheet);
                Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => ConversationScreen(store: widget.store, address: f.address)));
              }),
          ]),
        ]))));
  }

  Widget _reports(List<_Filed> filed) {
    final scheme = Theme.of(context).colorScheme;
    if (filed.isEmpty) {
      return Center(child: SingleChildScrollView(padding: const EdgeInsets.all(28), child: Column(
        mainAxisSize: MainAxisSize.min, children: [
          const CityLogo(size: 92),
          const SizedBox(height: 16),
          const Text('هنوز گزارشی ثبت نکرده‌اید', style: TextStyle(fontSize: SType.h2, fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          Text('هر گزارشی که بفرستید با وضعیتش همین‌جا می‌ماند.', textAlign: TextAlign.center,
            style: TextStyle(color: scheme.onSurfaceVariant)),
          const SizedBox(height: 16),
          FilledButton(onPressed: () => tabs.animateTo(0), child: const Text('ثبت اولین گزارش')),
        ])));
    }
    return RefreshIndicator(
      onRefresh: widget.store.android ? _refreshStatuses : () async {},
      child: ListView.builder(
        key: const ValueKey('city-137-reports'),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(14, 14, 14, 14 + MediaQuery.paddingOf(context).bottom),
        itemCount: filed.length,
        itemBuilder: (_, i) => _reportCard(filed[i])));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: widget.store, builder: (context, _) {
    final filed = _filed();
    return Scaffold(
      appBar: AppBar(
        actions: [
          if(widget.store.android)IconButton(tooltip:'صف آفلاین',onPressed:offlineList,icon:const Icon(Icons.cloud_upload_outlined)),
          const StaffShortcut(),
        ],
        toolbarHeight: 72,
        titleSpacing: 0,
        foregroundColor: Colors.white,
        backgroundColor: SColor.tealDeep,
        surfaceTintColor: Colors.transparent,
        flexibleSpace: const DecoratedBox(
          decoration: BoxDecoration(gradient: _gradient), child: SizedBox.expand()),
        title: const Row(children: [
          CityLogo(size: 52),
          SizedBox(width: 11),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            FittedBox(fit: BoxFit.scaleDown, child: Text(_title,
              style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w800))),
            Text('گزارش خرابی‌های شهری', maxLines: 1, overflow: TextOverflow.ellipsis,
              style: TextStyle(color: Colors.white, fontSize: SType.small)),
          ])),
          SizedBox(width: 14),
        ]),
        bottom: TabBar(
          controller: tabs,
          labelColor: Colors.white,
          unselectedLabelColor: Colors.white.withValues(alpha: .85),
          indicatorColor: SColor.gold,
          indicatorWeight: 3,
          dividerColor: Colors.transparent,
          tabs: [
            const Tab(child: FittedBox(fit: BoxFit.scaleDown, child: Text('ثبت گزارش'))),
            Tab(child: FittedBox(fit: BoxFit.scaleDown, child: Text(
              filed.isEmpty ? 'گزارش‌های من' : 'گزارش‌های من (${Jalali.digits(filed.length)})'))),
          ]),
      ),
      body: TabBarView(controller: tabs, children: [_form(), _reports(filed)]),
      bottomNavigationBar: tabs.index != 0 ? null : SafeArea(
        minimum: const EdgeInsets.fromLTRB(14, 6, 14, 10),
        child: FilledButton.icon(
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52), backgroundColor: SColor.teal,
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(borderRadius: SRadius.all(SRadius.tile)),
            textStyle: TextStyle(fontFamily: Theme.of(context).textTheme.bodyMedium?.fontFamily,
              fontSize: 16, fontWeight: FontWeight.w800)),
          onPressed: busy ? null : _submit,
          icon: busy
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.send_rounded),
          label: Text(online ? 'ارسال اینترنتی گزارش' : 'ارسال گزارش با پیامک'))),
    );
  });
}
