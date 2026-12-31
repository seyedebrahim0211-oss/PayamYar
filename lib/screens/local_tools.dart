import '../security/app_lock.dart';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../app_store.dart';
import '../security/vault.dart';

class LocalTools extends StatefulWidget {
  final AppStore store;
  const LocalTools({super.key,required this.store});
  @override
  State<LocalTools> createState()=>_LocalToolsState();
}
class _LocalToolsState extends State<LocalTools> with WidgetsBindingObserver {
  static const channel=MethodChannel('ir.honarmardomi.payamyar/sms');
  bool bin=false, drive=true, busy=false;
  String info='',away='';
  final phone=TextEditingController();
  List rows=[];
  bool showingPrivate=false;
  @override
  void initState(){
    super.initState();
    AppLock.instance.protectPage(true);
    WidgetsBinding.instance.addObserver(this);
    load();
  }
  Future<void> load() async {
    final active=await Vault.get('bin4');
    final setting=jsonDecode(await Vault.get('away4')??'{}') as Map;
    if(mounted) { setState((){
      bin=active=='on';
      away=(setting['until']??0)>DateTime.now().millisecondsSinceEpoch?'فعال برای ${setting['phone']}':'غیرفعال';
    }); }
  }
  @override
  void didChangeAppLifecycleState(AppLifecycleState state){
    if(state==AppLifecycleState.paused && mounted) setState(()=>rows=[]);
    if(state==AppLifecycleState.resumed) load();
  }
  @override
  void dispose(){
    WidgetsBinding.instance.removeObserver(this);
    AppLock.instance.protectPage(false);
    phone.dispose();
    super.dispose();
  }
  Future<void> act(Future<void> Function() task) async {
    if(busy)return;
    setState((){busy=true;info='';});
    try{
      await task();
      await load();
    }catch(_){info='عملیات انجام نشد. دسترسی پیامک پیش‌فرض، ظرفیت حافظه و قفل زیستی را بررسی کنید.';}
    finally{if(mounted)setState(()=>busy=false);}
  }
  Future<bool> auth()async{
    final ok=await channel.invokeMethod<bool>('authenticate')==true;
    if(!ok)info='تأیید هویت زیستی لازم است.';
    return ok;
  }
  Future<void> showBox(bool safe)async{
    rows=[];
    if(safe && !await auth())return;
    showingPrivate=safe;
    rows=await channel.invokeListMethod('boxList',{'private':safe})??[];
    if(rows.isEmpty)info='پوشه خالی است.';
  }
  Future<void> move()async{
    if(!await auth()||!mounted)return;
    final items=widget.store.messages.where((m)=>m.id!=null&&(m.type==1||m.type==2)).take(100).toList();
    final id=await showModalBottomSheet<int>(context:context,builder:(ctx)=>SafeArea(child:ListView(children:[
      const ListTile(title:Text('انتقال به پوشه خصوصی'),subtitle:Text('انتخاب پیام، آن را پس از ذخیره رمزدار از صندوق سیستم حذف می‌کند. نسخه‌های پشتیبان قبلی تغییر نمی‌کنند.')),
      for(final item in items) ListTile(title:Text(item.sender),subtitle:Text(item.body,maxLines:2,overflow:TextOverflow.ellipsis),onTap:()=>Navigator.pop(ctx,item.id))
    ])));
    if(id==null)return;
    if(await channel.invokeMethod<bool>('boxMove',{'id':id})!=true)throw StateError('move');
    await widget.store.refresh();
    rows=[];
    info='پیام به پوشه خصوصی منتقل شد.';
  }
  @override
  Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('حریم خصوصی و پاسخ خودکار')),body:SafeArea(child:AbsorbPointer(absorbing:busy,child:ListView(padding:const EdgeInsets.all(16),children:[
    if(busy)const LinearProgressIndicator(),
    if(info.isNotEmpty)Text(info),
    Card(child:Column(children:[
      SwitchListTile(value:bin,onChanged:(v)=>act(()=>Vault.put('bin4',v?'on':'off')),title:const Text('سطل زباله رمزدار'),subtitle:const Text('پیام‌های دریافتی و ارسال‌شده حذف‌شده در این اپ تا ۳۰ روز نگه داشته می‌شوند. پاکسازی هنگام اجرای اپ است.')),
      ListTile(leading:const Icon(Icons.restore_from_trash),title:const Text('بازیابی پیام حذف‌شده'),onTap:()=>act(()=>showBox(false))),
      ListTile(leading:const Icon(Icons.fingerprint),title:const Text('پوشه خصوصی'),onTap:()=>act(()=>showBox(true))),
      TextButton(onPressed:()=>act(move),child:const Text('انتقال از ۱۰۰ پیام اخیر به پوشه خصوصی')),
      const Padding(padding:EdgeInsets.all(12),child:Text('فقط روی همین گوشی • پاک کردن داده‌های اپ یا حذف برنامه، نسخه‌های محلی را از بین می‌برد.'))
    ])),
    if(rows.isNotEmpty)...[
      TextButton(onPressed:()=>setState(()=>rows=[]),child:Text(showingPrivate?'بستن پوشه خصوصی':'بستن سطل زباله')),
      for(final row in rows)Card(child:ListTile(title:Text(row['address']),subtitle:Text(row['body']),trailing:IconButton(tooltip:'بازگرداندن به پیامک‌های گوشی',icon:const Icon(Icons.restore),onPressed:()=>act(()async{
        if(showingPrivate && !await auth())return;
        if(await channel.invokeMethod<bool>('boxRestore',{'key':row['key']})!=true)throw StateError('restore');
        rows=[];info='پیام بازگردانده شد.';await widget.store.refresh();
      }))))
    ],
    const Divider(height:30),
    Text('پاسخ خودکار • $away'),
    const Text('فقط به یک پیام از شماره انتخابی در یک ساعت آینده پاسخ می‌دهد. هزینه پیامک با شماست.'),
    TextField(controller:phone,keyboardType:TextInputType.phone,decoration:const InputDecoration(labelText:'موبایل با 09 و ارقام انگلیسی')),
    SwitchListTile(value:drive,onChanged:(v)=>setState(()=>drive=v),title:Text(drive?'در حال رانندگی هستم. بعداً پاسخ می‌دهم.':'در جلسه هستم. بعداً پاسخ می‌دهم.')),
    FilledButton(onPressed:()=>act(()async{
      if(!RegExp(r'^09[0-9]{9}$').hasMatch(phone.text.trim())||!widget.store.isDefault){info='شماره را بررسی کنید و پیام‌یار را پیش‌فرض کنید.';return;}
      await Vault.put('away4',jsonEncode({'phone':phone.text.trim(),'drive':drive,'until':DateTime.now().add(const Duration(hours:1)).millisecondsSinceEpoch}));
    }),child:const Text('فعال‌سازی پاسخ یک‌باره')),
    TextButton(onPressed:()=>act(()=>Vault.remove('away4')),child:const Text('لغو پاسخ خودکار'))
  ]))));
}
