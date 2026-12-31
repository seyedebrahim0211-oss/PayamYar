import 'package:flutter/material.dart';
import '../app_store.dart';
import '../send_plan.dart';
import 'bulk_queue_notice.dart';
import 'failed_messages_screen.dart';

class Outbox extends StatelessWidget{
 final AppStore store;
 const Outbox({super.key,required this.store});
 Future<void> edit(BuildContext context,PendingSend p)async{
  var text=p.body;
  var due=p.deadline;
  var sim=-1;
  final action=await showDialog<String>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,update)=>AlertDialog(
   title:Text(store.displayName(p.to)),
   content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
    TextFormField(initialValue:p.body,minLines:2,maxLines:5,maxLength:2000,decoration:const InputDecoration(labelText:'متن نهایی با امضا'),onChanged:(v)=>text=v),
    DropdownButton<int>(value:sim,isExpanded:true,items:[
     const DropdownMenuItem(value:-1,child:Text('سیم‌کارت قبلی')),
     for(final s in store.sims)DropdownMenuItem(value:s['id'] as int,child:Text(s['label'].toString())),
    ],onChanged:(v)=>update(()=>sim=v??-1)),
    TextButton.icon(icon:const Icon(Icons.calendar_today),label:Text(SendPlan.when(due)),onPressed:()async{
      final now=DateTime.now();
      final day=await showDatePicker(context:ctx,firstDate:now,lastDate:now.add(const Duration(days:30)));
      if(day==null||!ctx.mounted)return;
      final time=await showTimePicker(context:ctx,initialTime:TimeOfDay.fromDateTime(due));
      if(time!=null&&ctx.mounted)update(()=>due=DateTime(day.year,day.month,day.day,time.hour,time.minute));
    }),
   ])),
   actions:[
    TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('بستن')),
    TextButton(onPressed:()=>Navigator.pop(ctx,'cancel'),child:const Text('لغو ارسال')),
    TextButton(onPressed:()=>Navigator.pop(ctx,'now'),child:const Text('ارسال همین حالا')),
    FilledButton(onPressed:()=>Navigator.pop(ctx,'save'),child:const Text('ذخیره')),
   ])));
  if(action==null||!context.mounted)return;
  if(action=='cancel'){await store.undo(p);return;}
  if(text.trim().isEmpty||action=='save'&&due.difference(DateTime.now()).inSeconds<5){
    store.onNotice?.call('متن و زمان آینده را بررسی کنید.');return;
  }
  if(action=='now'||sim!=-1){
   final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
    title:Text(action=='now'?'ارسال فوری؟':'تغییر سیم‌کارت؟'),content:Text(p.to),
    actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('انصراف')),
     FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('تأیید'))]));
   if(ok!=true||!context.mounted)return;
  }
  final ok=await store.revise(p,text,action=='now'?null:due,sim);
  store.onNotice?.call(ok?'صف به‌روز شد.':'ویرایش تأیید نشد. پیش از تلاش دوباره وضعیت پیام را بررسی کنید.');
 }
 @override
 Widget build(BuildContext context)=>ListenableBuilder(listenable:store,builder:(context,_){
  final pending=store.pendingSends.where((p)=>!p.bulk).toList()..sort((a,b)=>a.deadline.compareTo(b.deadline));
  return Scaffold(appBar:AppBar(title:const Text('مدیریت ارسال')),body:ListView.builder(
   itemCount:pending.length+2,itemBuilder:(context,index){
    if(index==0)return const BulkQueueNotice();
    if(index==1)return ListTile(title:const Text('پیام‌های ارسال‌نشده'),leading:const Icon(Icons.error_outline),trailing:const Icon(Icons.chevron_left),onTap:()=>Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>FailedMessagesScreen(store:store))));
    final p=pending[index-2];
    return ListTile(leading:Icon(p.scheduled?Icons.schedule:Icons.outbox_outlined),title:Text(store.displayName(p.to)),
     subtitle:Text(p.scheduled?SendPlan.when(p.deadline):'در انتظار وضعیت ارسال'),
     trailing:p.scheduled?const Icon(Icons.edit_outlined):null,onTap:p.scheduled?()=>edit(context,p):null);
   }));
 });
}
