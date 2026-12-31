import 'dart:math' show Random;
import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import '../jalali.dart';
import '../security/app_lock.dart';
import '../security/vault.dart';

const _channel=MethodChannel('ir.honarmardomi.payamyar/sms');
const _key='staff_session_v5';
final _verified=ValueNotifier<bool>(false);
final _count=ValueNotifier<int>(0);

class _Denied implements Exception {
 final String message;
 final int status;
 _Denied(this.message,this.status);
}
Future<Map> staffRequest(String op,{String? token,Map<String,String> args=const {}}) async {
 final req=http.Request('POST',Uri.https('honarmardomi.ir','/wp-json/payamyar-137/v1/staff'))
  ..followRedirects=false
  ..headers.addAll({'User-Agent':'PayamYarDesk/5 Android','Content-Type':'application/json; charset=utf-8',if(token!=null)'X-Payamyar-Session':token})
  ..bodyBytes=utf8.encode(jsonEncode({'op':op,...args}));
 final response=await req.send().then(http.Response.fromStream).timeout(const Duration(seconds:20));
 final result=jsonDecode(utf8.decode(response.bodyBytes)) as Map;
 if(response.statusCode!=200)throw _Denied(result['message']??'سرویس در دسترس نیست',response.statusCode);
 return result;
}
Future<void> openStaff(BuildContext context) async{
 await AppLock.instance.protectPage(true);
 try{
  if(context.mounted)await Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>const _StaffDesk()));
 }finally{await AppLock.instance.protectPage(false);}
}
class StaffShortcut extends StatefulWidget {
 const StaffShortcut({super.key});
 @override
 State<StaffShortcut> createState()=>_ShortcutState();
}
class _ShortcutState extends State<StaffShortcut>{
 @override
 void initState(){super.initState();check();}
 Timer? recheck;
 @override
 void dispose(){recheck?.cancel();super.dispose();}
 Future<void> check()async{
  try{
   final token=await Vault.get(_key);
   if(token==null){_verified.value=false;return;}
   final info=await staffRequest('check',token:token);
   if(mounted&&info['role']!=null){
    _verified.value=true;_count.value=info['open']??0;
    recheck=Timer(const Duration(minutes:2),check);
   }
  }catch(_){_verified.value=false;}
 }
 @override
 Widget build(BuildContext context)=>ValueListenableBuilder(valueListenable:_verified,builder:(context,ok,_)=>ok?
  IconButton(tooltip:'کارتابل من • همکاران ۱۳۷',icon:ValueListenableBuilder(valueListenable:_count,builder:(_,n,child)=>Badge(isLabelVisible:n>0,label:Text(Jalali.digits(n)),child:child),child:const Icon(Icons.assignment_ind_outlined)),onPressed:()=>openStaff(context)):
  const SizedBox.shrink());
}
class _StaffDesk extends StatefulWidget{
 const _StaffDesk();
 @override
 State<_StaffDesk> createState()=>_StaffState();
}
class _StaffState extends State<_StaffDesk> with WidgetsBindingObserver {
 final phone=TextEditingController(),pass=TextEditingController();
 String? token,challenge;
 Future<String> install()async{
  final saved=await Vault.get('staff_install5');
  if(saved!=null)return saved;
  final random=Random.secure();
  final key=List.generate(32,(_)=>random.nextInt(256).toRadixString(16).padLeft(2,'0')).join();
  await Vault.put('staff_install5',key);return key;
 }
 Map? data;
 bool busy=false,bio=false;
 String notice='';
 Timer? idle,refresh;
 int generation=0;
 @override
 void initState(){
  super.initState();
  WidgetsBinding.instance.addObserver(this);
  act(()async{bio=await Vault.get(_key)!=null;});
  refresh=Timer.periodic(const Duration(seconds:45),(_){
   if(data!=null&&!busy)act(()=>load(poll:true),foreground:false);
  });
 }
 void touch(){
  idle?.cancel();
  if(token!=null)idle=Timer(const Duration(minutes:3),lock);
 }
 void lock(){
  if(!bio)_verified.value=false;
  generation++;idle?.cancel();token=null;data=null;challenge=null;pass.clear();
  if(mounted){
   Navigator.of(context).popUntil((route)=>route==ModalRoute.of(context)||route.isFirst);
   setState((){notice='برای ادامه دوباره وارد شوید.';busy=false;});
  }
 }
 @override
 void didChangeAppLifecycleState(AppLifecycleState state){
  if(state==AppLifecycleState.paused)lock();
 }
 @override
 void dispose(){
  if(!bio)_verified.value=false;
  generation++;idle?.cancel();refresh?.cancel();WidgetsBinding.instance.removeObserver(this);
  phone.dispose();pass.dispose();super.dispose();
 }
 Future<void> act(Future<void> Function() task,{bool foreground=true})async{
  if(busy)return;
  final epoch=generation;
  setState((){busy=true;if(foreground)notice='';});
  try{await task();}
  on _Denied catch(e){
   if(epoch!=generation)return;
   if(e.status==401&&token!=null){
    _verified.value=false;data=null;token=null;bio=false;await Vault.remove(_key);
   }
   notice=e.message;
  }catch(_){notice='ارتباط با کارتابل برقرار نشد. اینترنت و نسخه افزونه را بررسی کنید.';}
  finally{if(mounted&&epoch==generation)setState(()=>busy=false);}
 }
 Future<bool> authenticate()async=>await _channel.invokeMethod<bool>('authenticate')==true;
 Future<void> load({bool poll=false})async{
  final current=token;
  if(current==null)return;
  final next=await staffRequest(poll?'poll':'desk',token:current);
  if(!mounted||token!=current)return;
  if(data!=null&&(next['reports'] as List).length>(data!['reports'] as List).length)notice='ارجاع تازه دریافت شد.';
  data=next;_verified.value=true;_count.value=(next['reports'] as List).where((r)=>!['done','rejected'].contains(r['status'])).length;
 }
 Future<void> login(bool fingerprint)async{
  final epoch=generation;
  String? next;
  if(fingerprint){
   if(!await authenticate()){notice='اثر انگشت تأیید نشد.';return;}
   next=await Vault.get(_key);
  }else{
   final model=await _channel.invokeMethod<String>('deviceName')??'Android';
   if(!mounted||epoch!=generation)return;
   final password=pass.text;pass.clear();
   final identity=await install();
   if(!mounted||epoch!=generation)return;
   final result=await staffRequest(challenge==null?'login':'verify',args:{
     'phone':phone.text,'device':model,'install':identity,
     if(challenge==null)'pass':password,
     if(challenge!=null)...{'challenge':challenge!,'otp':password},
   });
   if(!mounted||epoch!=generation)return;
   if(challenge==null){
     challenge=result['challenge'] as String;
     notice='کد پیامکی را تا سه دقیقه وارد کنید.';return;
   }
   challenge=null;
   next=result['token'] as String;
   await Vault.remove(_key);bio=false;
  }
  if(!mounted||epoch!=generation||next==null)return;
  challenge=null;token=next;touch();await load();
 }
 String date(int t){
  if(t==0)return 'بدون مهلت';
  final d=DateTime.fromMillisecondsSinceEpoch(t*1000);
  return '${Jalali.dayHeader(d)} • ${Jalali.time(d)}';
 }
 Future<void> action(String op,String title,{Map<String,String> args=const {},bool admin=false,bool note=false})async{
  final current=token;
  if(current==null||busy)return;
  String value='',hours='24';
  final yes=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:Text(title),
   content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
    if(op=='freeze')const Text('همه نشست‌ها بسته می‌شوند. فقط مدیرکل می‌تواند دوباره وارد شود و قفل را بردارد.'),
    if(op=='respond')Wrap(children:[
     for(final reply in ['درخواست شما در حال بررسی است.','لطفاً نشانی دقیق را ارسال کنید.'])
       TextButton(onPressed:(){value=reply;Navigator.pop(ctx,true);},child:Text('ارسال • $reply')),
   ]),
   if(admin||note)TextField(obscureText:admin,enableSuggestions:!admin,autocorrect:!admin,
     onChanged:(v)=>value=v,decoration:InputDecoration(labelText:admin?'تأیید با رمز مدیرکل':'توضیحات')),
    if(op=='assign')TextFormField(initialValue:'24',keyboardType:TextInputType.number,onChanged:(v)=>hours=v,
      decoration:const InputDecoration(labelText:'مهلت به ساعت')),
   ])),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('انصراف')),
    FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('تأیید'))]));
  if(!mounted||yes!=true||current!=token)return;
  if(op=='respond'){
   if(value.trim().isEmpty)return;
   final send=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:const Text('ارسال به شهروند؟'),content:Text(value),
    actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('انصراف')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('ارسال'))]));
   if(!mounted||send!=true||current!=token)return;
  }
  await act(()async{
   await staffRequest(op,token:current,args:{...args,if(admin)'pass':value,if(note)'note':value,if(op=='assign')'hours':hours});
   if(!mounted||token!=current)return;
   if(['freeze','resume','logout','all'].contains(op)||op=='revoke'&&args['id']==data?['id']){
    await Vault.remove(_key);_verified.value=false;bio=false;lock();return;
   }
   await load();
  });
 }
 Widget report(Map r,List users){
  final args={'id':r['id'].toString(),'version':r['version'].toString()};
  return ExpansionTile(title:Text(r['title']),subtitle:Text([r['label'],r['owner'],date(r['due'])].join(' • ')),
   children:[
    ListTile(title:SelectableText(r['text'])),
    Wrap(children:[
      if(r['reply'])TextButton(onPressed:()=>action('respond','پاسخ به شهروند',note:true,args:args),child:const Text('پاسخ')),
      if(r['work'])...[
       if(!['ack','start'].contains(r['stage']))TextButton(onPressed:()=>action('ack','تأیید دریافت',args:args),child:const Text('دریافت شد')),
       if(r['stage']!='start')TextButton(onPressed:()=>action('start','آغاز کار',args:args),child:const Text('شروع کار')),
       if(r['photos']==true)TextButton(onPressed:()=>action('check_work','شرح اقدام برای تأیید مدیر',note:true,args:args),child:const Text('درخواست تأیید')),
       TextButton(onPressed:()=>action('back','درخواست ارجاع مجدد',note:true,args:args),child:const Text('ارجاع مجدد')),
      ],
      if(r['work']&&r['photos']!=true)const Text('برای تأیید نهایی، ثبت عکس قبل و بعد در کارتابل وب لازم است.'),
      if(r['review'])...[
       TextButton(onPressed:()=>action('done','تأیید نهایی',note:true,args:args),child:const Text('تأیید نهایی')),
       TextButton(onPressed:()=>action('fix','نیازمند اصلاح',note:true,args:args),child:const Text('اصلاح')),
      ],
    ]),
    if(r['assign'])PopupMenuButton<String>(onSelected:(owner)=>action('assign','ارجاع درخواست',args:{...args,'owner':owner}),
     itemBuilder:(_)=>[for(final u in users)if(u['active']==true&&['worker','lead'].contains(u['role']))
      PopupMenuItem(value:u['phone'] as String,child:Text(u['name']))],child:const ListTile(title:Text('ارجاع به همکار'),trailing:Icon(Icons.person_add_alt))),
    if(r['first']>0)ListTile(title:Text('اولین پاسخ • ${date(r['first'])}')),
    for(final line in r['history'])ListTile(dense:true,title:Text(line)),
   ]);
 }
 @override
 Widget build(BuildContext context){
  final d=data;
  final reports=d?['reports'] as List? ?? [];
  final count=reports.where((r)=>!['done','rejected'].contains(r['status'])).length;
  return Listener(onPointerDown:(_)=>touch(),onPointerMove:(_)=>touch(),child:Scaffold(
   appBar:AppBar(title:Text(d==null?'ورود کارکنان ۱۳۷':'کارتابل • ${Jalali.digits(count)} باز'),actions:[
    if(d!=null)IconButton(icon:const Icon(Icons.refresh),tooltip:'تازه‌سازی',onPressed:()=>act(()=>load())),
   ]),
   body:SafeArea(child:ListView(padding:const EdgeInsets.all(16),children:[
    if(busy)const LinearProgressIndicator(),
    if(notice.isNotEmpty)ListTile(title:Text(notice)),
    if(d==null)...[
     if(bio)OutlinedButton.icon(onPressed:busy?null:()=>act(()=>login(true)),icon:const Icon(Icons.fingerprint),label:const Text('ورود با اثر انگشت')),
     TextField(controller:phone,readOnly:challenge!=null||busy,keyboardType:TextInputType.phone,decoration:const InputDecoration(labelText:'شماره همراه')),
     TextField(controller:pass,readOnly:busy,obscureText:true,autocorrect:false,enableSuggestions:false,
      keyboardType:challenge==null?TextInputType.visiblePassword:TextInputType.number,
      decoration:InputDecoration(labelText:challenge==null?'رمز کارکنان':'کد شش‌رقمی پیامک')),
     const SizedBox(height:16),
     FilledButton(onPressed:busy?null:()=>act(()=>login(false)),child:Text(challenge==null?'دریافت کد ورود':'تأیید و ورود')),
     if(challenge!=null)TextButton(onPressed:busy?null:()=>setState((){challenge=null;pass.clear();notice='';}),child:const Text('شروع دوباره')),
    ]else...[
     ExpansionTile(title:Text(d['name']),subtitle:const Text('امنیت و دستگاه‌های متصل'),children:[
      SwitchListTile(value:bio,title:const Text('اثر انگشت برای این نشست'),subtitle:const Text('تا پایان اعتبار نشست، حداکثر ۲ ساعت و ۳۰ دقیقه مهلت عدم فعالیت'),onChanged:(v)=>act(()async{
       final current=token;
       if(v){if(!await authenticate()||current==null||token!=current){notice='اثر انگشت تأیید نشد.';return;}await Vault.put(_key,current);}
       else{await Vault.remove(_key);}
       bio=v;
      })),
      for(final device in d['devices'])ListTile(title:Text(device['device']+(device['id']==d['id']?' • همین دستگاه':'')),
       subtitle:Text('${device['phone']} • ${date(device['last'])}'),
       trailing:TextButton(onPressed:()=>action('revoke','قطع دسترسی این دستگاه؟',admin:device['phone']!=d['phone'],args:{'id':device['id'],'phone':device['phone']}),
        child:Text(device['phone']==d['phone']&&device['id']!=d['id']?'من نبودم':'قطع دسترسی'))),
      ExpansionTile(title:const Text('تاریخچه ورود'),children:[for(final h in d['history'])
       ListTile(title:Text(h['device']),subtitle:Text(date(h['at'])+(h['ok']?' • موفق':' • ناموفق')))]),
      TextButton(onPressed:()=>action('all','خروج از همه دستگاه‌ها؟'),child:const Text('خروج از همه دستگاه‌ها')),
      TextButton(onPressed:()=>action('logout','خروج از این دستگاه؟'),child:const Text('خروج')),
     ]),
     if(d['manager'])ExpansionTile(title:const Text('مدیریت دسترسی و عملکرد'),children:[
      for(final u in d['users'])if(u['role']!='manager')ListTile(title:Text(u['name']),subtitle:Text(u['unit']),
       trailing:TextButton(onPressed:()=>action(u['active']?'suspend':'activate',u['name'],admin:true,args:{'phone':u['phone']}),child:Text(u['active']?'تعلیق':'فعال‌سازی'))),
      for(final s in d['stats'])ListTile(title:Text(s['name']),subtitle:Text('انجام‌شده ${Jalali.digits(s['done'])} از ${Jalali.digits(s['count'])}')),
      ExpansionTile(title:const Text('رویدادهای مدیریت'),children:[for(final row in d['log'])ListTile(title:Text(row))]),
      TextButton(onPressed:()=>action(d['frozen']?'resume':'freeze',d['frozen']?'رفع قفل':'قفل اضطراری',admin:true),child:Text(d['frozen']?'رفع قفل':'قفل اضطراری')),
     ]),
     if(reports.isEmpty)const ListTile(title:Text('درخواستی برای نمایش نیست.')),
     for(final r in reports)report(r,d['users']),
    ],
   ]))));
 }
}
