import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import '../city_report.dart';
import '../security/vault.dart';
import '../jalali.dart';

class CitizenDesk extends StatefulWidget {
  final SavedCityReport? report;
  final ValueChanged<String>? support;
  const CitizenDesk({super.key, this.report, this.support});
  @override
  State<CitizenDesk> createState() => _CitizenState();
}

class _CitizenState extends State<CitizenDesk> {
  final phone = TextEditingController(), pin = TextEditingController(), message = TextEditingController();
  bool busy = false, requested = false;
  String notice = '';
  Map data = {}, groups = {};
  List<SavedCityReport> recovered = [];
  Uint8List? before, after;
  static const cache = 'py4history';
  @override
  void initState() {
    super.initState();
    if (widget.report != null) {
      run('detail');
    } else {
      history();
    }
  }

  Future<void> history() async {
    try {
      final rows = jsonDecode(await Vault.get(cache) ?? '[]') as List;
      if (mounted) setState(() => recovered = rows.map((r) => SavedCityReport(code:r[0],category:r[1],date:DateTime.fromMillisecondsSinceEpoch(r[2]))).whereType<SavedCityReport>().toList());
    } catch (_) {
      if (mounted) setState(() => notice = 'خواندن فهرست قبلی ممکن نشد.');
    }
  }

  @override
  void dispose() {
    phone.dispose();
    pin.dispose();
    message.dispose();
    super.dispose();
  }

  Future<void> run(String op, [int? stars]) async {
    if (busy) return;
    final r = widget.report;
    setState(() { busy = true; notice = ''; });
    try {
      final position = op == 'near' ? await CityLocation.current() : null;
      if (op == 'near' && position == null) throw StateError('موقعیت در دسترس نیست.');
      final key = r == null ? null : await Vault.get('city_${r.code.replaceAll('-', '_')}');
      final headers = {'Content-Type':'application/json', if (key != null) 'X-PayamYar-Report':key};
      final response = await http.post(CityReportService.base.resolve('citizen'), headers: headers,
        body: jsonEncode({'action':op, if (r != null) 'id':int.parse(r.code.substring(4)),
          if (op == 'recover' || op == 'otp') 'phone':phone.text,
          if (op == 'recover') 'code':pin.text,
          if (stars != null) 'stars':stars,
          if (op == 'chat' || op == 'appeal') 'message':message.text.trim(),
          if (position != null) ...{'lat':position.lat.toStringAsFixed(3),'lng':position.lng.toStringAsFixed(3)}
        })).timeout(const Duration(seconds: 20));
      final result = jsonDecode(utf8.decode(response.bodyBytes)) as Map;
      if (response.statusCode != 200) throw StateError(result['message']?.toString() ?? 'درخواست انجام نشد.');
      if (!mounted) return;
      if (op == 'otp') {
        requested = true;
        notice = 'کد پیامکی را ظرف سه دقیقه وارد کنید.';
      } else if (op == 'recover') {
        final list = <SavedCityReport>[];
        for (final item in result['items'] as List) {
          final code = item['code'] as String;
          if (!CityReportService.isCode(code)) continue;
          final name = 'city_${code.replaceAll('-', '_')}';
          final previous = await Vault.get(name);
          if (previous == null || await Vault.get('rec_$name') == previous) {
            await Vault.put(name, item['secret']);
            await Vault.put('rec_$name', item['secret']);
          }
          list.add(SavedCityReport(code:code,category:item['category'],date:DateTime.fromMillisecondsSinceEpoch(int.parse(item['date'].toString())*1000)));
        }
        await Vault.put(cache,jsonEncode(list.map((r)=>[r.code,r.category,r.date.millisecondsSinceEpoch]).toList()));
        recovered = list;
        requested = false;
        notice = list.isEmpty ? 'گزارش واجد شرایط پیدا نشد.' : 'فهرست بازیابی شد. اعتبار دسترسی جدید ۳۰ روز است.';
      } else if (op == 'near') {
        groups = result['groups'] is Map ? result['groups'] as Map : {};
        notice = groups.isEmpty ? 'گزارش باز نزدیک شما پیدا نشد.' : 'تا شعاع ۱٫۵ کیلومتر • برای ثبت مورد مشابه موضوع را انتخاب کنید.';
      } else if (r != null) {
        data = result;
        if (op != 'detail') message.clear();
        before = null;
        after = null;
        if (result['before'] == true) {
          final res = await http.get(CityReportService.base.resolve('reports/${r.code.substring(4)}/before'),headers:headers).timeout(const Duration(seconds:12));
          if (res.statusCode == 200 && CityReportService.isJpeg(res.bodyBytes)) before = res.bodyBytes;
        }
        if (result['after'] == true) after = await CityReportService.afterPhoto(r);
      }
    } on StateError catch (e) {
      notice = e.message;
    } catch (_) {
      notice = 'اتصال یا دریافت اطلاعات ممکن نشد. پیش از تکرار، وضعیت را تازه کنید.';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  String time(dynamic at) {
    final t = DateTime.fromMillisecondsSinceEpoch((at as int)*1000);
    return Jalali.digits(t.toString().substring(0,16));
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.report;
    final done = data['status']=='done';
    return Scaffold(appBar:AppBar(title:Text(r?.category ?? 'خدمات شهروندی'), actions:[
      if (r!=null) IconButton(onPressed:busy?null:()=>run('detail'),icon:const Icon(Icons.refresh),tooltip:'تازه‌سازی')
    ]),body:SafeArea(child:ListView(padding:const EdgeInsets.all(18),children:[
      if(busy) const LinearProgressIndicator(),
      if(notice.isNotEmpty) Padding(padding:const EdgeInsets.symmetric(vertical:12), child:Text(notice)),
      if(r==null)...[
        Card(child:Padding(padding:const EdgeInsets.all(16),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          const Text('بازیابی گزارش‌های پیامکی',style:TextStyle(fontWeight:FontWeight.bold,fontSize:18)),
          const Text('۳۰ گزارش اخیر تا ۱۸۰ روز گذشته • فقط با شماره سیم‌کارت فرستنده'),
          TextField(controller:phone,enabled:!busy,keyboardType:TextInputType.phone,decoration:const InputDecoration(labelText:'شماره موبایل')),
          if(requested) TextField(controller:pin,keyboardType:TextInputType.number,maxLength:6,decoration:const InputDecoration(labelText:'کد پیامک')),
          FilledButton(onPressed:busy?null:()=>run(requested?'recover':'otp'),child:Text(requested?'تأیید و بازیابی':'دریافت کد')),
          if(requested) TextButton(onPressed:busy?null:()=>setState((){requested=false;pin.clear();}),child:const Text('تغییر شماره یا دریافت دوباره'))
        ]))),
        for(final item in recovered) Card(child:ListTile(leading:const Icon(Icons.sms_outlined),title:Text(item.category),subtitle:Text('${item.code} • ${time(item.date.millisecondsSinceEpoch~/1000)}'),onTap:()=>Navigator.push(context,MaterialPageRoute(builder:(_)=>CitizenDesk(report:item))))),
        const Divider(height:32),
        OutlinedButton.icon(onPressed:busy?null:()=>run('near'),icon:const Icon(Icons.near_me_outlined),label:const Text('گزارش‌های اطراف من با موقعیت تقریبی')),
        for(final entry in groups.entries) ListTile(title:Text(entry.key.toString()),subtitle:Text(Jalali.digits('${entry.value} گزارش باز')),trailing:TextButton(onPressed:(){widget.support?.call(entry.key.toString());Navigator.pop(context);},child:const Text('من هم این مشکل را دارم')))
      ] else ...[
        SelectableText(r.code,style:Theme.of(context).textTheme.titleLarge),
        if(data.isNotEmpty)...[
          LinearProgressIndicator(value:done?1:data['status']=='review'?0.55:0.15),
          if(!done&&data['due'] is int&&data['due']>0)Text('مهلت رسیدگی • ${time(data['due'])}'),
          for(final e in data['timeline'] as List) ListTile(leading:const Icon(Icons.check_circle_outline,color:Colors.teal),title:Text(e['text']),subtitle:Text(time(e['at']))),
          Text({'new':'ثبت شد','review':'در حال بررسی','done':'رفع شد','rejected':'رد شد'}[data['status']]??'',style:Theme.of(context).textTheme.titleMedium),
          if((data['note']??'')!='') SelectableText(data['note']),
          if(before!=null || after!=null) Row(children:[
            for(final e in {'قبل':before,'بعد':after}.entries) if(e.value!=null) Expanded(child:Column(children:[Text(e.key),Image.memory(e.value!,height:150,cacheWidth:650)]))
          ]),
          if(done)...[
            const Text('از رسیدگی واحد چقدر راضی هستید؟'),
            Wrap(children:[for(int i=1;i<=5;i++) IconButton(onPressed:busy?null:()=>run('rate',i),tooltip:'$i از ۵',icon:Icon(i<=data['stars']?Icons.star:Icons.star_border,color:Colors.amber.shade800))])
          ],
          const Divider(height:32),
          const Text('گفت‌وگو با شهرداری',style:TextStyle(fontWeight:FontWeight.bold)),
          for(final e in data['messages'] as List) Card(child:ListTile(title:Text(e['text']),subtitle:Text("${e['who']} • ${time(e['at'])}"))),
          TextField(controller:message,maxLength:600,minLines:2,maxLines:5,enabled:!busy,decoration:const InputDecoration(hintText:'توضیح تکمیلی یا دلیل اعتراض')),
          FilledButton(onPressed:busy?null:()=>run('chat'),child:const Text('ارسال توضیح')),
          if(done && data['original']==true) OutlinedButton(onPressed:busy?null:()=>run('appeal'),child:const Text('مشکل رفع نشده • بازگشایی پرونده'))
        ]
      ]
    ])));
  }
}
