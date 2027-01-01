import 'package:url_launcher/url_launcher.dart';
import '../contacts/contacts_data.dart' show ContactsBridge;
import '../city_report.dart';
import 'dart:math' show Random;
import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import '../jalali.dart';
import '../security/app_lock.dart';
import '../security/vault.dart';

const _channel = MethodChannel('ir.honarmardomi.payamyar/sms');
const _key = 'staff_session_v5';
final _verified = ValueNotifier<bool>(false);
final _count = ValueNotifier<int>(0);

class _Denied implements Exception {
  final String message;
  final int status;
  _Denied(this.message, this.status);
}

Future<Map> staffRequest(String op,
    {String? token, Map<String, String> args = const {}}) async {
  final installation = token == null ? null : await Vault.get('staff_install5');
  final req = http.Request(
      'POST', Uri.https('honarmardomi.ir', '/wp-json/payamyar-137/v1/staff'))
    ..followRedirects = false
    ..headers.addAll({
      'User-Agent': 'PayamYarDesk/5 Android',
      'Content-Type': 'application/json; charset=utf-8',
      if (token != null) 'X-Payamyar-Session': token
    })
    ..bodyBytes = utf8.encode(jsonEncode({
      'op': op,
      'api': '51',
      if (installation != null) 'install': installation,
      ...args
    }));
  final response = await req
      .send()
      .then(http.Response.fromStream)
      .timeout(Duration(seconds: op == 'upload' ? 60 : 20));
  final result = jsonDecode(utf8.decode(response.bodyBytes)) as Map;
  if (response.statusCode != 200) {
    throw _Denied(
        result['message'] ?? 'سرویس در دسترس نیست', response.statusCode);
  }
  return result;
}

Future<void> openStaff(BuildContext context) async {
  await AppLock.instance.protectPage(true);
  try {
    if (context.mounted) {
      await Navigator.of(context)
          .push(MaterialPageRoute<void>(builder: (_) => const _StaffDesk()));
    }
  } finally {
    await AppLock.instance.protectPage(false);
  }
}

class StaffShortcut extends StatefulWidget {
  const StaffShortcut({super.key});
  @override
  State<StaffShortcut> createState() => _ShortcutState();
}

class _ShortcutState extends State<StaffShortcut> {
  @override
  void initState() {
    super.initState();
    check();
  }

  Timer? recheck;
  @override
  void dispose() {
    recheck?.cancel();
    super.dispose();
  }

  Future<void> check() async {
    try {
      final token = await Vault.get(_key);
      if (token == null) {
        _verified.value = false;
        return;
      }
      final info = await staffRequest('check', token: token);
      if (mounted && info['role'] != null) {
        _verified.value = true;
        _count.value = info['open'] ?? 0;
        recheck = Timer(const Duration(minutes: 2), check);
      }
    } catch (_) {
      _verified.value = false;
    }
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
      valueListenable: _verified,
      builder: (context, ok, _) => ok
          ? IconButton(
              tooltip: 'کارتابل من • همکاران ۱۳۷',
              icon: ValueListenableBuilder(
                  valueListenable: _count,
                  builder: (_, n, child) => Badge(
                      isLabelVisible: n > 0,
                      label: Text(Jalali.digits(n)),
                      child: child),
                  child: const Icon(Icons.assignment_ind_outlined)),
              onPressed: () => openStaff(context))
          : const SizedBox.shrink());
}

class _StaffDesk extends StatefulWidget {
  const _StaffDesk();
  @override
  State<_StaffDesk> createState() => _StaffState();
}

class _StaffState extends State<_StaffDesk> with WidgetsBindingObserver {
  final phone = TextEditingController(), pass = TextEditingController();
  String? token, challenge;
  Future<String> install() async {
    final saved = await Vault.get('staff_install5');
    if (saved != null) return saved;
    final random = Random.secure();
    final key = List.generate(
            32, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'))
        .join();
    await Vault.put('staff_install5', key);
    return key;
  }

  Map? data;
  bool busy = false, bio = false, picking = false;
  int days = 0;
  String? focusCase;
  String notice = '';
  Timer? idle, refresh;
  int generation = 0;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    act(() async {
      bio = await Vault.get(_key) != null;
    });
    refresh = Timer.periodic(const Duration(seconds: 45), (_) {
      if (data != null && !busy) act(() => load(poll: true), foreground: false);
    });
  }

  void touch() {
    idle?.cancel();
    if (token != null) idle = Timer(const Duration(minutes: 3), lock);
  }

  void lock() {
    if (!bio) _verified.value = false;
    generation++;
    idle?.cancel();
    token = null;
    data = null;
    challenge = null;
    pass.clear();
    if (mounted) {
      Navigator.of(context).popUntil(
          (route) => route == ModalRoute.of(context) || route.isFirst);
      setState(() {
        notice = 'برای ادامه دوباره وارد شوید.';
        busy = false;
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused && !picking && token != null) lock();
  }

  @override
  void dispose() {
    if (!bio) _verified.value = false;
    generation++;
    idle?.cancel();
    refresh?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    phone.dispose();
    pass.dispose();
    super.dispose();
  }

  Future<void> act(Future<void> Function() task,
      {bool foreground = true}) async {
    if (busy) return;
    final epoch = generation;
    setState(() {
      busy = true;
      if (foreground) notice = '';
    });
    try {
      await task();
    } on _Denied catch (e) {
      if (epoch != generation) return;
      if (e.status == 401 && token != null) {
        _verified.value = false;
        data = null;
        token = null;
        bio = false;
        await Vault.remove(_key);
      }
      notice = e.message;
    } catch (_) {
      notice =
          'ارتباط با کارتابل برقرار نشد. اینترنت و نسخه افزونه را بررسی کنید.';
    } finally {
      if (mounted && epoch == generation) setState(() => busy = false);
    }
  }

  Future<bool> authenticate() async =>
      await _channel.invokeMethod<bool>('authenticate') == true;
  Future<void> load({bool poll = false}) async {
    final current = token;
    if (current == null) return;
    final next = await staffRequest(poll ? 'poll' : 'desk', token: current);
    if (!mounted || token != current) return;
    if (data != null &&
        (next['reports'] as List).length > (data!['reports'] as List).length) {
      notice = 'ارجاع تازه دریافت شد.';
    }
    data = next;
    _verified.value = true;
    _count.value = (next['reports'] as List)
        .where((r) => !['done', 'rejected'].contains(r['status']))
        .length;
  }

  Future<void> login(bool fingerprint) async {
    final epoch = generation;
    String? next;
    if (fingerprint) {
      if (!await authenticate()) {
        notice = 'اثر انگشت تأیید نشد.';
        return;
      }
      next = await Vault.get(_key);
    } else {
      final model =
          await _channel.invokeMethod<String>('deviceName') ?? 'Android';
      if (!mounted || epoch != generation) return;
      final password = pass.text;
      pass.clear();
      final identity = await install();
      if (!mounted || epoch != generation) return;
      final result =
          await staffRequest(challenge == null ? 'login' : 'verify', args: {
        'phone': phone.text,
        'device': model,
        'install': identity,
        if (challenge == null) 'pass': password,
        if (challenge != null) ...{'challenge': challenge!, 'otp': password},
      });
      if (!mounted || epoch != generation) return;
      if (challenge == null) {
        challenge = result['challenge'] as String;
        notice = 'کد پیامکی را تا سه دقیقه وارد کنید.';
        return;
      }
      challenge = null;
      next = result['token'] as String;
      await Vault.remove(_key);
      bio = false;
    }
    if (!mounted || epoch != generation || next == null) return;
    challenge = null;
    token = next;
    touch();
    await load();
  }

  String date(int t) {
    if (t == 0) return 'بدون مهلت';
    final d = DateTime.fromMillisecondsSinceEpoch(t * 1000);
    return '${Jalali.dayHeader(d)} • ${Jalali.time(d)}';
  }

  Future<void> action(String op, String title,
      {Map<String, String> args = const {},
      bool admin = false,
      bool note = false}) async {
    final current = token;
    if (current == null || busy) return;
    String value = '', hours = '24', priority = 'عادی';
    final yes = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
                title: Text(title),
                content: SingleChildScrollView(
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                  if (op == 'freeze')
                    const Text(
                        'همه نشست‌ها بسته می‌شوند. فقط مدیرکل می‌تواند دوباره وارد شود و قفل را بردارد.'),
                  if (op == 'respond')
                    Wrap(children: [
                      for (final reply in [
                        'درخواست شما در حال بررسی است.',
                        'لطفاً نشانی دقیق را ارسال کنید.'
                      ])
                        TextButton(
                            onPressed: () {
                              value = reply;
                              Navigator.pop(ctx, true);
                            },
                            child: Text('ارسال • $reply')),
                    ]),
                  if (admin || note)
                    TextField(
                        obscureText: admin,
                        enableSuggestions: !admin,
                        autocorrect: !admin,
                        onChanged: (v) => value = v,
                        decoration: InputDecoration(
                            labelText:
                                admin ? 'تأیید با رمز مدیرکل' : 'توضیحات')),
                  if (op == 'assign')
                    DropdownButtonFormField<String>(
                        initialValue: priority,
                        items: [
                          for (final v in ['عادی', 'فوری', 'بحرانی'])
                            DropdownMenuItem(value: v, child: Text(v))
                        ],
                        onChanged: (v) => priority = v ?? priority,
                        decoration: const InputDecoration(labelText: 'اولویت')),
                  if (op == 'assign' || op == 'fix' || op == 'grant_time')
                    TextFormField(
                        initialValue: '24',
                        keyboardType: TextInputType.number,
                        onChanged: (v) => hours = v,
                        decoration:
                            const InputDecoration(labelText: 'مهلت به ساعت')),
                ])),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('انصراف')),
                  FilledButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      child: const Text('تأیید'))
                ]));
    if (!mounted || yes != true || current != token) return;
    if (op == 'respond') {
      if (value.trim().isEmpty) return;
      final send = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
                  title: const Text('ارسال به شهروند؟'),
                  content: Text(value),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(ctx),
                        child: const Text('انصراف')),
                    FilledButton(
                        onPressed: () => Navigator.pop(ctx, true),
                        child: const Text('ارسال'))
                  ]));
      if (!mounted || send != true || current != token) return;
    }
    await act(() async {
      await staffRequest(op, token: current, args: {
        ...args,
        if (admin) 'pass': value,
        if (note) 'note': value,
        if (op == 'assign' || op == 'fix' || op == 'grant_time') 'hours': hours,
        if (op == 'assign') 'priority': priority
      });
      if (!mounted || token != current) return;
      if (['freeze', 'resume', 'logout', 'all'].contains(op) ||
          op == 'revoke' && args['id'] == data?['id']) {
        await Vault.remove(_key);
        _verified.value = false;
        bio = false;
        lock();
        return;
      }
      await load();
    });
  }

  Future<void> upload(Map<String, String> args, String slot) async {
    if (busy || token == null) return;
    final key = token;
    final camera = await showDialog<bool>(
        context: context,
        builder: (ctx) => SimpleDialog(
                title: Text(slot == 'before' ? 'عکس قبل' : 'عکس بعد'),
                children: [
                  SimpleDialogOption(
                      onPressed: () => Navigator.pop(ctx, true),
                      child: const Text('دوربین')),
                  SimpleDialogOption(
                      onPressed: () => Navigator.pop(ctx, false),
                      child: const Text('انتخاب از گوشی'))
                ]));
    if (camera == null || !mounted || token != key) return;
    await act(() async {
      picking = true;
      Uint8List? bytes;
      try {
        bytes = await (camera
            ? ContactsBridge.takePhoto()
            : ContactsBridge.pickPhoto());
      } finally {
        picking = false;
      }
      final img = bytes;
      if (img == null || !mounted || key != token) return;
      if (!CityReportService.isJpeg(img) ||
          img.length > CityReportService.maxPhotoBytes) {
        notice = 'حجم یا نوع عکس نامعتبر است.';
        return;
      }
      if (!mounted || key != token) return;
      final ok = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
                  title: Text(slot == 'before'
                      ? 'ثبت عکس قبل'
                      : 'ثبت یا جایگزینی عکس بعد'),
                  content: Image.memory(img),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(ctx),
                        child: const Text('لغو')),
                    FilledButton(
                        onPressed: () => Navigator.pop(ctx, true),
                        child: const Text('ثبت تصویر'))
                  ]));
      if (!mounted || key != token || ok != true) return;
      await staffRequest('upload',
          token: key, args: {...args, 'slot': slot, 'jpeg': base64Encode(img)});
      if (mounted && key == token) {
        notice = 'تصویر ثبت شد.';
        await load();
      }
    });
  }

  Widget dashboard(List reports) {
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final list = reports
        .where((r) =>
            days == 0 || now - (r['created'] as int? ?? 0) < days * 86400)
        .toList();
    bool late(dynamic r) => r['late'] == true;
    final units = <String, List>{}, people = <String, int>{};
    final points = <Map>[];
    for (final r in list) {
      (units[r['unit'] ?? 'بدون ارجاع'] ??= []).add(r);
      if (late(r)) people.update(r['owner'], (v) => v + 1, ifAbsent: () => 1);
      if (double.tryParse(r['lat'].toString()) != null &&
          double.tryParse(r['lng'].toString()) != null) {
        points.add(r);
      }
    }
    final ranking = people.keys.toList()
      ..sort((a, b) => people[b]!.compareTo(people[a]!));
    return ExpansionTile(
        title: const Text('عملکرد و نقشه گزارش‌ها'),
        children: [
          Wrap(spacing: 4, children: [
            for (final period in [0, 1, 7, 30])
              ChoiceChip(
                  label: Text(
                      period == 0 ? 'همه' : '${Jalali.digits(period)} روز'),
                  selected: days == period,
                  onSelected: (_) => setState(() {
                        days = period;
                        focusCase = null;
                      }))
          ]),
          ListTile(
              title: Text(
                  'ورودی ${Jalali.digits(list.length)} • دارای تأخیر ${Jalali.digits(list.where(late).length)}')),
          for (final entry in units.entries)
            Builder(builder: (_) {
              final done =
                  entry.value.where((r) => r['status'] == 'done').length;
              return ListTile(
                  title: Text(
                      '${entry.key} • رفع ${Jalali.digits(done)} از ${Jalali.digits(entry.value.length)}'),
                  subtitle: LinearProgressIndicator(
                      value: done / entry.value.length));
            }),
          for (final name in ranking.take(5))
            ListTile(
                dense: true,
                title: Text(name),
                trailing: Text('${Jalali.digits(people[name]!)} با تأخیر')),
          if (points.isEmpty)
            const Text('گزارش دارای مختصات در این بازه وجود ندارد.')
          else ...[
            const Text(
                'پراکندگی نسبی • شمال بالا • برای دیدن پرونده روی نقطه بزنید'),
            LayoutBuilder(builder: (context, box) {
              double xy(Map r, String field) =>
                  double.parse(r[field].toString());
              double ratio(Map r, String field) {
                final v = points.map((e) => xy(e, field)).toList()..sort();
                return v.first == v.last
                    ? 0.5
                    : (xy(r, field) - v.first) / (v.last - v.first);
              }

              return Container(
                  height: 210,
                  color: Theme.of(context).colorScheme.surfaceContainerLow,
                  child: Stack(children: [
                    for (final r in points)
                      Positioned(
                          left: (box.maxWidth - 44).clamp(0, box.maxWidth) *
                              ratio(r, 'lng'),
                          top: 166 * (1 - ratio(r, 'lat')),
                          child: IconButton(
                              tooltip: r['title'],
                              onPressed: () => setState(
                                  () => focusCase = r['id'].toString()),
                              icon: Icon(Icons.location_on,
                                  color: late(r) ? Colors.red : Colors.teal)))
                  ]));
            }),
          ],
        ]);
  }

  Widget report(Map r, List users) {
    final args = {'id': r['id'].toString(), 'version': r['version'].toString()};
    return ExpansionTile(
        key: PageStorageKey('report-${r['id']}'),
        title: Text(r['title']),
        subtitle: Text([r['label'], r['owner'], date(r['due'])].join(' • ')),
        children: [
          ListTile(
              title: SelectableText(r['text']),
              subtitle: Text([
                r['priority'],
                r['unit'],
                if (r['late'] == true) 'با تأخیر'
              ].whereType<String>().join(' • '))),
          if (r['lat']?.toString().isNotEmpty == true &&
              r['lng']?.toString().isNotEmpty == true)
            TextButton.icon(
                icon: const Icon(Icons.directions),
                label: const Text('باز کردن موقعیت در نقشه'),
                onPressed: () => launchUrl(
                    Uri.https('maps.google.com', '/',
                        {'q': '${r['lat']},${r['lng']}'}),
                    mode: LaunchMode.externalApplication)),
          if (r['extension']?.toString().isNotEmpty == true)
            ListTile(
                title: const Text('درخواست تمدید'),
                subtitle: Text(r['extension']),
                trailing: r['grant'] == true
                    ? TextButton(
                        onPressed: () => action(
                            'grant_time', 'تمدید به ساعت • صفر برای رد',
                            args: args),
                        child: const Text('بررسی'))
                    : null),
          for (final msg in r['messages'] ?? [])
            ListTile(
                dense: true,
                title: Text(msg['who']),
                subtitle: Text(msg['text'])),
          Wrap(children: [
            for (final slot in ['before', 'after'])
              if (r[slot] == true)
                TextButton.icon(
                    icon: const Icon(Icons.image_outlined),
                    label: Text(slot == 'before' ? 'عکس قبل' : 'عکس بعد'),
                    onPressed: () => act(() async {
                          final key = token;
                          final result = await staffRequest('view_photo',
                              token: key, args: {...args, 'slot': slot});
                          if (!mounted || key != token) return;
                          await showDialog<void>(
                              context: context,
                              builder: (ctx) => Dialog(
                                  child: InteractiveViewer(
                                      child: Image.memory(
                                          base64Decode(result['jpeg'])))));
                        }))
          ]),
          Wrap(children: [
            if (r['reply'])
              TextButton(
                  onPressed: () => action('respond', 'پاسخ به شهروند',
                      note: true, args: args),
                  child: const Text('پاسخ')),
            if (r['work']) ...[
              if (!['ack', 'start'].contains(r['stage']))
                TextButton(
                    onPressed: () => action('ack', 'تأیید دریافت', args: args),
                    child: const Text('دریافت شد')),
              if (r['stage'] != 'start')
                TextButton(
                    onPressed: () => action('start', 'آغاز کار', args: args),
                    child: const Text('شروع کار')),
              if (r['before'] != true)
                TextButton(
                    onPressed: () => upload(args, 'before'),
                    child: const Text('ثبت عکس قبل')),
              TextButton(
                  onPressed: () => upload(args, 'after'),
                  child: const Text('ثبت عکس بعد')),
              if (r['extension'] == '')
                TextButton(
                    onPressed: () => action('extend', 'دلیل تمدید مهلت',
                        note: true, args: args),
                    child: const Text('درخواست تمدید')),
              if (r['photos'] == true)
                TextButton(
                    onPressed: () => action(
                        'check_work', 'شرح اقدام برای تأیید مدیر',
                        note: true, args: args),
                    child: const Text('درخواست تأیید')),
              TextButton(
                  onPressed: () => action('back', 'درخواست ارجاع مجدد',
                      note: true, args: args),
                  child: const Text('ارجاع مجدد')),
            ],
            if (r['work'] && r['photos'] != true)
              const Text('برای تأیید نهایی، هر دو عکس قبل و بعد را ثبت کنید.'),
            if (r['review']) ...[
              TextButton(
                  onPressed: () => action(
                      'done', 'تأیید نهایی و پاسخ قابل نمایش به شهروند',
                      note: true, args: args),
                  child: const Text('تأیید نهایی')),
              TextButton(
                  onPressed: () =>
                      action('fix', 'نیازمند اصلاح', note: true, args: args),
                  child: const Text('اصلاح')),
            ],
          ]),
          if (r['assign'] &&
              !users.any((u) =>
                  u['active'] == true &&
                  ['worker', 'lead'].contains(u['role'])))
            const ListTile(
                title: Text(
                    'هنوز مسئول واحد یا نیروی اجرایی فعال تعریف نشده است.')),
          if (r['assign'] &&
              users.any((u) =>
                  u['active'] == true &&
                  ['worker', 'lead'].contains(u['role'])))
            PopupMenuButton<String>(
                onSelected: (owner) => action('assign', 'ارجاع درخواست',
                    args: {...args, 'owner': owner}),
                itemBuilder: (_) => [
                      for (final u in users)
                        if (u['active'] == true &&
                            ['worker', 'lead'].contains(u['role']))
                          PopupMenuItem(
                              value: u['phone'] as String,
                              child: Text(u['name']))
                    ],
                child: const ListTile(
                    title: Text('ارجاع به همکار'),
                    trailing: Icon(Icons.person_add_alt))),
          if (r['first'] > 0)
            ListTile(title: Text('اولین پاسخ • ${date(r['first'])}')),
          for (final line in r['history'])
            ListTile(dense: true, title: Text(line)),
        ]);
  }

  @override
  Widget build(BuildContext context) {
    final d = data;
    final reports = d?['reports'] as List? ?? [];
    final count = reports
        .where((r) => !['done', 'rejected'].contains(r['status']))
        .length;
    return Listener(
        onPointerDown: (_) => touch(),
        onPointerMove: (_) => touch(),
        child: Scaffold(
            appBar: AppBar(
                title: Text(d == null
                    ? 'ورود کارکنان ۱۳۷'
                    : 'کارتابل • ${Jalali.digits(count)} باز'),
                actions: [
                  if (d != null)
                    IconButton(
                        icon: const Icon(Icons.refresh),
                        tooltip: 'تازه‌سازی',
                        onPressed: () => act(() => load())),
                ]),
            body: SafeArea(
                child: ListView(padding: const EdgeInsets.all(16), children: [
              if (busy) const LinearProgressIndicator(),
              if (notice.isNotEmpty) ListTile(title: Text(notice)),
              if (d == null) ...[
                if (bio)
                  OutlinedButton.icon(
                      onPressed: busy ? null : () => act(() => login(true)),
                      icon: const Icon(Icons.fingerprint),
                      label: const Text('ورود با اثر انگشت')),
                TextField(
                    controller: phone,
                    readOnly: challenge != null || busy,
                    keyboardType: TextInputType.phone,
                    decoration:
                        const InputDecoration(labelText: 'شماره همراه')),
                TextField(
                    controller: pass,
                    readOnly: busy,
                    obscureText: true,
                    autocorrect: false,
                    enableSuggestions: false,
                    keyboardType: challenge == null
                        ? TextInputType.visiblePassword
                        : TextInputType.number,
                    decoration: InputDecoration(
                        labelText: challenge == null
                            ? 'رمز کارکنان'
                            : 'کد شش‌رقمی پیامک')),
                const SizedBox(height: 16),
                FilledButton(
                    onPressed: busy ? null : () => act(() => login(false)),
                    child: Text(
                        challenge == null ? 'دریافت کد ورود' : 'تأیید و ورود')),
                if (challenge != null)
                  TextButton(
                      onPressed: busy
                          ? null
                          : () => setState(() {
                                challenge = null;
                                pass.clear();
                                notice = '';
                              }),
                      child: const Text('شروع دوباره')),
              ] else ...[
                ExpansionTile(
                    title: Text(d['name']),
                    subtitle: const Text('امنیت و دستگاه‌های متصل'),
                    children: [
                      SwitchListTile(
                          value: bio,
                          title: const Text('اثر انگشت برای این نشست'),
                          subtitle: const Text(
                              'تا پایان اعتبار نشست، حداکثر ۲ ساعت و ۳۰ دقیقه مهلت عدم فعالیت'),
                          onChanged: (v) => act(() async {
                                final current = token;
                                if (v) {
                                  if (!await authenticate() ||
                                      current == null ||
                                      token != current) {
                                    notice = 'اثر انگشت تأیید نشد.';
                                    return;
                                  }
                                  await Vault.put(_key, current);
                                } else {
                                  await Vault.remove(_key);
                                }
                                bio = v;
                              })),
                      for (final device in d['devices'])
                        ListTile(
                            title: Text(device['device'] +
                                (device['id'] == d['id']
                                    ? ' • همین دستگاه'
                                    : '')),
                            subtitle: Text(
                                '${device['phone']} • ${date(device['last'])}'),
                            trailing: TextButton(
                                onPressed: () => action(
                                        'revoke', 'قطع دسترسی این دستگاه؟',
                                        admin: device['phone'] != d['phone'],
                                        args: {
                                          'id': device['id'],
                                          'phone': device['phone']
                                        }),
                                child: Text(device['phone'] == d['phone'] &&
                                        device['id'] != d['id']
                                    ? 'من نبودم'
                                    : 'قطع دسترسی'))),
                      ExpansionTile(
                          title: const Text('تاریخچه ورود'),
                          children: [
                            for (final h in d['history'])
                              ListTile(
                                  title: Text(h['device']),
                                  subtitle: Text(date(h['at']) +
                                      (h['ok'] ? ' • موفق' : ' • ناموفق')))
                          ]),
                      TextButton(
                          onPressed: () =>
                              action('all', 'خروج از همه دستگاه‌ها؟'),
                          child: const Text('خروج از همه دستگاه‌ها')),
                      TextButton(
                          onPressed: () =>
                              action('logout', 'خروج از این دستگاه؟'),
                          child: const Text('خروج')),
                    ]),
                if (d['manager'])
                  ExpansionTile(
                      title: const Text('مدیریت دسترسی و عملکرد'),
                      children: [
                        for (final u in d['users'])
                          if (u['role'] != 'manager')
                            ListTile(
                                title: Text(u['name']),
                                subtitle: Text(u['unit']),
                                trailing: TextButton(
                                    onPressed: () => action(
                                        u['active'] ? 'suspend' : 'activate',
                                        u['name'],
                                        admin: true,
                                        args: {'phone': u['phone']}),
                                    child: Text(
                                        u['active'] ? 'تعلیق' : 'فعال‌سازی'))),
                        for (final s in d['stats'])
                          ListTile(
                              title: Text(s['name']),
                              subtitle: Text(
                                  'انجام‌شده ${Jalali.digits(s['done'])} از ${Jalali.digits(s['count'])}')),
                        ExpansionTile(
                            title: const Text('رویدادهای مدیریت'),
                            children: [
                              for (final row in d['log'])
                                ListTile(title: Text(row))
                            ]),
                        TextButton(
                            onPressed: () => action(
                                d['frozen'] ? 'resume' : 'freeze',
                                d['frozen'] ? 'رفع قفل' : 'قفل اضطراری',
                                admin: true),
                            child:
                                Text(d['frozen'] ? 'رفع قفل' : 'قفل اضطراری')),
                      ]),
                if (['mayor', 'manager', 'dispatch', 'audit', 'lead']
                    .contains(d['role']))
                  dashboard(reports),
                if (reports.isEmpty)
                  const ListTile(title: Text('درخواستی برای نمایش نیست.')),
                if (focusCase != null)
                  ActionChip(
                      label: const Text('نمایش همه پرونده‌ها'),
                      onPressed: () => setState(() => focusCase = null)),
                for (final r in reports)
                  if (focusCase == null || focusCase == r['id'].toString())
                    report(r, d['users']),
              ],
            ]))));
  }
}
