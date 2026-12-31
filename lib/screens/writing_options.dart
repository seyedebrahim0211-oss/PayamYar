import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../security/vault.dart';
import 'staff_desk.dart';

class DialectPrefs{

 static bool enabled=true,day=false;
 static Set<String> stars={},hidden={};
 static String left='خوانده‌شده',right='بایگانی';
 static Future<void> load()async{
  final p=await SharedPreferences.getInstance();
  enabled=p.getBool('v5.hints')??true;
  day=p.getBool('v5.day')??false;
  stars=(p.getStringList('v5.star')??[]).toSet();
  hidden=(p.getStringList('v5.hidden')??[]).toSet();
  left=p.getString('v5.left')??left;right=p.getString('v5.right')??right;
  signal.value++;
 }
 static final signal=ValueNotifier(0);
 static Future<void> save()async{
  signal.value++;
  final p=await SharedPreferences.getInstance();
  await p.setBool('v5.hints',enabled);await p.setBool('v5.day',day);
  await p.setStringList('v5.star',stars.toList());await p.setStringList('v5.hidden',hidden.toList());
  await p.setString('v5.left',left);await p.setString('v5.right',right);
 }
 static void toggle(String word,bool hide){
  final set=hide?hidden:stars;
  if(!set.remove(word))set.add(word);
  save();
 }
}
class DailyWord extends StatelessWidget{
 const DailyWord({super.key});
 static Future<List>? _rows;
 @override
 Widget build(BuildContext context)=>ListenableBuilder(listenable:DialectPrefs.signal,builder:(context,_){
  if(!DialectPrefs.day)return const SizedBox.shrink();
  return FutureBuilder<List>(future:_rows??=rootBundle.loadString('assets/dialect.json').then((s)=>jsonDecode(s) as List),
   builder:(context,snap){
    final rows=snap.data;
    if(rows==null||rows.isEmpty)return const SizedBox.shrink();
    final d=DateTime.now();
    final r=rows[DateTime.utc(d.year,d.month,d.day).millisecondsSinceEpoch~/86400000%rows.length];
    return ListTile(leading:const Icon(Icons.eco_outlined),title:Text('واژه روز • ${r[0]}'),subtitle:Text(r[1]));
  });
 });
}
class WritingOptions extends StatefulWidget{
 const WritingOptions({super.key});
 @override
 State<WritingOptions> createState()=>_WritingState();
}
class _WritingState extends State<WritingOptions>{
 final word=TextEditingController(),meaning=TextEditingController();
 final keywords=TextEditingController(),trusted=TextEditingController();
 bool busy=false,loaded=false;
 String status='';
 @override
 void initState(){super.initState();load();}
 Future<void> load()async{
  final data=jsonDecode(await Vault.get('rules5')??'{}');
  if(!mounted)return;
  keywords.text=(data['keywords']??[]).join('\n');trusted.text=(data['trusted']??[]).join('\n');
  setState(()=>loaded=true);
 }
 @override
 void dispose(){for(final c in [word,meaning,keywords,trusted]){c.dispose();}super.dispose();}
 @override
 Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('نوشتن و رفتار گفتگوها')),
  body:ListenableBuilder(listenable:DialectPrefs.signal,builder:(context,_)=>ListView(children:[
   SwitchListTile(title:const Text('پیشنهاد گویش بشرویگی'),value:DialectPrefs.enabled,onChanged:(v){DialectPrefs.enabled=v;DialectPrefs.save();}),
   SwitchListTile(title:const Text('واژه روز در ابزارها'),value:DialectPrefs.day,onChanged:(v){DialectPrefs.day=v;DialectPrefs.save();}),
   for(final hide in [false,true])ExpansionTile(title:Text(hide?'واژه‌های مخفی':'علاقه‌مندی‌ها'),children:[
    for(final w in hide?DialectPrefs.hidden:DialectPrefs.stars)ListTile(title:Text(w),trailing:IconButton(icon:const Icon(Icons.remove_circle_outline),onPressed:()=>DialectPrefs.toggle(w,hide))),
   ]),
   ExpansionTile(title:const Text('پیشنهاد واژه برای بررسی مدیر'),childrenPadding:const EdgeInsets.all(16),children:[
    TextField(controller:word,maxLength:40,decoration:const InputDecoration(labelText:'واژه بشرویگی')),
    TextField(controller:meaning,maxLength:40,decoration:const InputDecoration(labelText:'معنی فارسی')),
    FilledButton(onPressed:busy?null:()async{
      if(word.text.trim().isEmpty||meaning.text.trim().isEmpty)return;
      setState(()=>busy=true);
      try{
       await staffRequest('word',args:{'word':word.text.trim(),'meaning':meaning.text.trim()});
       status='برای بررسی ارسال شد.';
       if(mounted){word.clear();meaning.clear();}
      }catch(_){status='ارسال انجام نشد. دوباره تلاش کنید.';}
      finally{if(mounted)setState(()=>busy=false);}
    },child:const Text('ارسال فقط همین دو واژه')),Text(status)
   ]),
   for(final right in [true,false])ListTile(title:Text(right?'کشیدن به راست':'کشیدن به چپ'),trailing:DropdownButton<String>(
    value:right?DialectPrefs.right:DialectPrefs.left,
    items:[for(final s in ['خوانده‌شده','بایگانی','سنجاق','خاموش'])DropdownMenuItem(value:s,child:Text(s))],
    onChanged:(s){if(s==null)return;if(right){DialectPrefs.right=s;}else{DialectPrefs.left=s;}DialectPrefs.save();})),
   ExpansionTile(title:const Text('فیلتر پیام‌های مزاحم'),subtitle:const Text('بدون حذف • یک مورد در هر خط'),childrenPadding:const EdgeInsets.all(16),children:[
    TextField(controller:keywords,maxLines:4,maxLength:1500,decoration:const InputDecoration(labelText:'عبارت‌های مزاحم')),
    TextField(controller:trusted,maxLines:3,maxLength:1500,decoration:const InputDecoration(labelText:'فرستندگان مورد اعتماد')),
    FilledButton(onPressed:!loaded?null:()async{
     List<String> lines(String s)=>s.split('\n').map((e)=>e.trim()).where((e)=>e.isNotEmpty).toSet().toList();
     final data={'keywords':lines(keywords.text),'trusted':lines(trusted.text)};
     await Vault.put('rules5',jsonEncode(data));MessageRules.loadMap(data);
     if(context.mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('فیلتر ذخیره شد. پیام‌های مطابق در پوشه مزاحم‌ها هم نمایش داده می‌شوند.')));
    },child:const Text('ذخیره قوانین'))
   ])
  ])));
}
class MessageRules{
 static List<String> keywords=[];
 static Set<String> trusted={};
 static String norm(String s)=>s.toLowerCase().replaceAll('ي','ی').replaceAll('ك','ک').replaceAll('\u200c','');
 static String sender(String s)=>norm(s).replaceAll(RegExp(r'[\s()-]'),'').replaceFirst(RegExp(r'^(?:\+98|0098)(?=9)'),'0');
 static void loadMap(Map data){
  keywords=List<String>.from(data['keywords']??[]).map(norm).where((e)=>e.isNotEmpty).toList();
  trusted=List<String>.from(data['trusted']??[]).map(sender).toSet();
 }
 static Future<void> load()async{try{loadMap(jsonDecode(await Vault.get('rules5')??'{}'));}catch(_){ }}
 static bool matches(String address,String body){
  if(keywords.isEmpty||trusted.contains(sender(address)))return false;
  final text=norm(body);return keywords.any(text.contains);
 }
}
