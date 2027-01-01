<?php
/**
 * Plugin Name: کارتابل و دسترسی ۱۳۷
 * Version: 2.2.0
 * Requires PHP: 7.4
 */
namespace HonarDesk137;
defined('ABSPATH') || exit;
require_once __DIR__.'/mobile.php';
const ROLES=['worker'=>'نیروی اجرایی','lead'=>'مسئول واحد','dispatch'=>'مسئول ۱۳۷','audit'=>'ناظر','mayor'=>'شهردار','manager'=>'مدیرکل ۱۳۷'];
function url(){return home_url('/?desk137=1','https');}
function mobilePhone137($id){
 $body=explode("\nشرح:",get_post_field('post_content',$id,'raw'),2)[0];
 return preg_match('/^تماس: (09[0-9]{9})\nروش: پیامک$/uD',substr($body,strrpos($body,"\nتماس:")!==false?strrpos($body,"\nتماس:")+1:0),$m)?$m[1]:'';
}
function mobile137($req){
 $err=function($s='دسترسی معتبر نیست',$n=403){return new \WP_Error('desk137',$s,['status'=>$n]);};
 if(!is_ssl()||!function_exists('py137_limited'))return $err();
 $ip=$_SERVER['REMOTE_ADDR']??'';
 if(py137_limited('v4ip'.$ip,180,600))return $err('کمی بعد تلاش کنید',429);
 $data=$req->get_json_params();
 if(!is_array($data)||strlen($req->get_body())>4096)return $err();
 foreach(['action','phone','code','message','secret'] as $field){
  if(array_key_exists($field,$data)&&!is_string($data[$field]))return $err('فرمت درخواست نامعتبر است',400);
 }
 if(isset($data['id'])&&(!is_scalar($data['id'])||is_bool($data['id'])||!preg_match('/^[1-9][0-9]{0,17}$/D',(string)$data['id'])))return $err('کد گزارش نامعتبر است',400);
 $op=$data['action']??'';
 $out=function($a){$r=new \WP_REST_Response($a,200);$r->header('Cache-Control','private, no-store');return $r;};
 if(in_array($op,['otp','recover'],true)){
  $p=py137_phone($data['phone']??'');
  if(!preg_match('/^09[0-9]{9}$/D',$p)||py137_limited('r4'.$p,7,600)||py137_limited('rip4'.$ip,15,600))return $err('شماره یا تعداد درخواست را بررسی کنید',429);
  $k='py4otp_'.hash('sha256',$p);
  if($op==='otp'){
   if(py137_limited('send4'.$p,1,120)||py137_limited('sendip4'.$ip,4,3600)||py137_limited('sendall4',80,3600))return $err('کمی بعد تلاش کنید',429);
   $code=(string)random_int(100000,999999);
   set_transient($k,wp_hash_password($code),180);
   if(!send_sms($p,"پیام‌یار ۱۳۷\nکد بازیابی گزارش‌ها: ".$code."\nاعتبار ۳ دقیقه. کد را به کسی ندهید.")){delete_transient($k);return $err('ارسال کد انجام نشد',503);}
   return $out(['ok'=>true]);
  }
  $hash=get_transient($k);$code=py137_digits(sanitize_text_field($data['code']??''));
  if(!$hash||!preg_match('/^[0-9]{6}$/D',$code)||!wp_check_password($code,$hash)||!delete_transient($k))return $err('کد نادرست یا منقضی شده است');
  $items=[];
  foreach(get_posts(['post_type'=>PY137_TYPE,'post_status'=>'private','numberposts'=>100,'s'=>$p,'date_query'=>[['after'=>'180 days ago']]]) as $post){
   $id=$post->ID;if(mobilePhone137($id)!==$p)continue;
   $secret=bin2hex(random_bytes(16));
   update_post_meta($id,'_py4recover',[hash('sha256',$secret),time()+30*DAY_IN_SECONDS]);
   $items[]=['code'=>'137-'.$id,'category'=>get_post_meta($id,'_py137_category',true),'date'=>get_post_time('U',true,$post),'secret'=>$secret];
   if(count($items)>=30)break;
  }
  return $out(['items'=>$items]);
 }
 if($op==='near'){
  $x=$data['lat']??null;$y=$data['lng']??null;
  if(!is_numeric($x)||!is_numeric($y)||abs($x)>90||abs($y)>180||py137_limited('near4'.$ip,20,600))return $err();
  $groups=[];
  foreach(get_posts(['post_type'=>PY137_TYPE,'post_status'=>'private','numberposts'=>500,'fields'=>'ids','date_query'=>[['after'=>'60 days ago']]]) as $id){
   $a=get_post_meta($id,'_py137_lat',true);$b=get_post_meta($id,'_py137_lng',true);
   if(closed($id)||!is_numeric($a)||!is_numeric($b)||py137_meters([$x,$y],[$a,$b])>1500)continue;
   $cat=get_post_meta($id,'_py137_category',true);
   if(in_array($cat,PY137_CATEGORIES,true))$groups[$cat]=1+($groups[$cat]??0);
  }
  return $out(['groups'=>$groups]);
 }
 $id=absint($data['id']??0);
 if(!valid_case($id))return $err();
 $req->set_param('id',$id);
 $src=py137_own_report($req);
 if(is_wp_error($src)||!valid_case($src))return $err();
 $t=task($src);$s=get_post_meta($src,'_py137_status',true);
 $msg=mb_substr(sanitize_textarea_field($data['message']??''),0,600);
 if($op!=='detail'&&py137_limited('msg4'.$id,12,3600))return $err('کمی بعد تلاش کنید',429);
 if($op==='chat'&&$msg!==''){
  add_post_meta($id,'_py4chat',wp_slash(['who'=>'شهروند','text'=>$msg,'at'=>time()]));
 }elseif($op==='rate'&&$s==='done'&&in_array($data['stars']??0,[1,2,3,4,5],true)){
  update_post_meta($id,'_py4stars',(int)$data['stars']);
 }elseif($op==='appeal'&&$src===$id&&$s==='done'&&$msg!==''){
  if(!empty($t['owner'])){
   $next=$t;$next['stage']='back';$next['version']=wp_generate_uuid4();$next['vote']='بررسی مجدد';
   if(!update_post_meta($id,'_hd137',wp_slash($next),$t))return $err();
   event137(time(),['back',$id,$t['cycle']]);
  }
  py137_set_status($id,'review');add_post_meta($id,'_py4chat',wp_slash(['who'=>'اعتراض شهروند','text'=>$msg,'at'=>time()]));
  logit('شهروند','درخواست بررسی مجدد',$id);
 }elseif($op!=='detail')return $err('این اقدام در مرحله فعلی ممکن نیست');
 $timeline=[['at'=>(int)get_post_time('U',true,$id),'text'=>'ثبت گزارش']];
 foreach(get_post_meta($src,'_py4time') as $e)if(is_array($e)&&$e['at']>=$timeline[0]['at'])$timeline[]=$e;
 $state=get_post_meta($src,'_py137_status',true);
 return $out(['timeline'=>$timeline,'due'=>(int)($t['due']??0),'messages'=>array_slice(get_post_meta($id,'_py4chat'),-50),'status'=>$state,'note'=>get_post_meta($src,'_py137_note',true),'original'=>$id===$src,'stars'=>(int)get_post_meta($id,'_py4stars',true),'before'=>(bool)py137_photo_path($id),'after'=>$state==='done'&&(bool)py137_photo_path($src,'_py137_after')]);
}
add_action('rest_api_init',function(){
 register_rest_route('payamyar-137/v1','/citizen',['methods'=>'POST','permission_callback'=>'__return_true','callback'=>__NAMESPACE__.'\mobile137']);
 register_rest_route('payamyar-137/v1','/reports/(?P<id>\d+)/before',['methods'=>'GET','permission_callback'=>'__return_true','callback'=>function($r){
  if(is_wp_error(py137_own_report($r))||!valid_case(absint($r['id']))||!($path=py137_photo_path(absint($r['id']))))return new \WP_Error('missing','در دسترس نیست',['status'=>404]);
  py137_print_jpeg($path);
 }]);
});
add_action('updated_post_meta',function($mid,$id,$key,$v){
 if(!in_array($key,['_py137_status','_hd137'],true)||!valid_case($id))return;
 $label=$key==='_hd137'?(STAGES[$v['stage']??'']??''):(PY137_STATUSES[$v]??'');
 if($label)add_post_meta($id,'_py4time',['at'=>time(),'text'=>$label]);
},10,4);

// A status notification is optional, contains no case details and is coalesced.
add_action('updated_post_meta',function($mid,$id,$key,$state){
 if($key!=='_py137_status'||empty(get_option('hd4rules',[])['notify'])||!valid_case($id))return;
 if(!in_array($state,['review','rejected','done'],true)||!mobilePhone137($id))return;
 if(!wp_next_scheduled('hd4status',[$id]))wp_schedule_single_event(time()+90,'hd4status',[$id]);
},10,4);
add_action('hd4status',function($id){
 if(empty(get_option('hd4rules',[])['notify'])||!valid_case($id)||!($p=mobilePhone137($id)))return;
 $s=get_post_meta($id,'_py137_status',true);
 if(!in_array($s,['review','rejected','done'],true)||get_post_meta($id,'_hd4notified',true)===$s)return;
 if($s==='done'&&(task($id)['stage']??'')==='done')return; // survey already scheduled
 if(!isset(PY137_STATUSES[$s])||!function_exists('py137_limited')||py137_limited('hd4notice'.$p,5,3600))return;
 if(send_sms($p,"شهرداری بشرویه • ۱۳۷\nوضعیت گزارش ".$id." به «".PY137_STATUSES[$s]."» تغییر کرد. پیگیری در پیام‌یار، گزارش‌های من.",$id))update_post_meta($id,'_hd4notified',$s);
});

function people(){return get_option('hd137_people',[]);}
function input($k){return sanitize_text_field(wp_unslash($_POST[$k]??''));}
function logit($actor,$what,$id=0){
 $line=wp_date('Y/m/d H:i').' · '.$actor.' · '.$what;
 if($id)add_post_meta($id,'_hd137_history',wp_slash($line));
 update_option('hd137_log',array_slice(array_merge([$line.($id?" #$id":'')],get_option('hd137_log',[])),0,500),false);
}
function home(){wp_safe_redirect(isset($_GET['case'])?linkto(absint($_GET['case'])):url(),303);exit;}
function fail($s='دسترسی ندارید'){wp_die(esc_html($s),'۱۳۷',['response'=>403,'back_link'=>true]);}
function allowed($me,$task,$op){
 $role=$me['role'];
 if(empty($me['active']))return false;
 if(in_array($role,['manager','dispatch'],true))return true;
 if($role==='mayor')return in_array($op,['read','assign'],true);
 if($role==='audit')return $op==='read';
 if($role==='lead')return !empty($task['unit'])&&$me['unit']===$task['unit'];
 return $role==='worker'&&$me['unit']===($task['unit']??'')&&$op!=='assign'&&($task['owner']??'')===$me['phone'];
}
function task($id){$t=get_post_meta($id,'_hd137',true);return is_array($t)?$t:[];}
function employee137($u){return !empty($u['active'])&&in_array($u['role'],['worker','lead'],true);}
function setup137($all,$me){
 if($me['role']!=='manager')fail();
 if(input('op')==='roster'){
  $rows=preg_split('/\R/u',trim(wp_unslash($_POST['batch']??'')));
  if(!empty($_FILES['sheet']['tmp_name']))$rows=(function($f){if(!class_exists('ZipArchive')||!function_exists('simplexml_load_string'))fail('امکان خواندن اکسل روی این میزبان فعال نیست؛ سه ستون را کپی کنید.');
 if($f['error']||$f['size']>524288||!is_uploaded_file($f['tmp_name'])||strtolower(pathinfo($f['name'],PATHINFO_EXTENSION))!=='xlsx')fail('فایل xlsx تا ۵۱۲ کیلوبایت لازم است.');
 $z=new \ZipArchive();
 if($z->open($f['tmp_name'])!==true||$z->numFiles>200)fail('ساختار اکسل معتبر نیست.');
 $xml=function($path)use($z){
  $st=$z->statName($path);
  if(!$st||$st['size']>1048576)fail('برگه اکسل بزرگ یا نامعتبر است.');
  $s=$z->getFromName($path,1048577);
  if(!$s||strpos($s,"\0")!==false||stripos($s,'<!')!==false||!preg_match('//u',$s))fail('متن اکسل پشتیبانی نمی‌شود.');
  $doc=simplexml_load_string($s,'SimpleXMLElement',LIBXML_NONET|LIBXML_NOERROR|LIBXML_NOWARNING);
  if($doc===false)fail('برگه قابل خواندن نیست.');
  return $doc;
 };
 $strings=[];
 if($z->locateName('xl/sharedStrings.xml')!==false){
  foreach($xml('xl/sharedStrings.xml')->si as $s){
   if(count($strings)>500)fail('از یک فایل خالی با سه ستون استفاده کنید.');
   $strings[]=(string)$s->t;
  }
 }
 $sheet=$xml('xl/worksheets/sheet1.xml');$z->close();$rows=[];
 foreach($sheet->sheetData->row as $row){
  $values=['A'=>'','B'=>'','C'=>''];
  foreach($row->c as $cell){
   if(isset($cell->f))fail('مقدارها را بدون فرمول وارد کنید.');
   $col=preg_replace('/[0-9]/','',(string)$cell['r']);
   $type=(string)$cell['t'];$v=(string)$cell->v;
   if($type==='s')$v=$strings[(int)$v]??'';
   if($type==='inlineStr')$v=(string)$cell->is->t;
   if(trim($v)==='')continue;
   if(!isset($values[$col]))fail('فقط سه ستون نام، موبایل و واحد مجاز است.');
   $values[$col]=trim(preg_replace('/\s+/u',' ',$v));
  }
  if(!array_filter($values)||(!$rows&&in_array($values['B'],['موبایل','شماره همراه','شماره موبایل'],true)))continue;
  $rows[]=implode("\t",$values);
  if(count($rows)>100)fail('حداکثر ۱۰۰ ردیف');
 }
 if(!$rows)fail('برگه اول خالی است.');
 return $rows;
})($_FILES['sheet']);
  if(count($rows)>100)fail('حداکثر ۱۰۰ ردیف');
  foreach($rows as $i=>$row){
   $v=array_map('sanitize_text_field',array_map('trim',explode("\t",$row)));
   $p=py137_phone($v[1]??'');
   if(count($v)!==3||!$v[0]||!$v[2]||!preg_match('/^09\d{9}$/D',$p)||isset($all[$p]))fail('شماره تکراری یا اطلاعات ناقص در ردیف '.($i+1).'؛ هیچ ردیفی ثبت نشد.');
   $all[$p]=['phone'=>$p,'active'=>false,'name'=>$v[0],'unit'=>$v[2],'role'=>'worker','hash'=>'','rev'=>wp_generate_uuid4()];
  }
  if(!update_option('hd137_people',$all,false))fail();
  logit($me['name'],'ثبت غیرفعال '.count($rows).' همکار از اکسل');return;
 }
 $rules=[];
 foreach(PY137_CATEGORIES as $i=>$cat){
  $p=input('cat'.$i);
  if($p&&!employee137($all[$p]??[]))fail();
  if($p)$rules[$cat]=$p;
 }
 $sub=[];
 foreach($all as $p=>$u)if(employee137($u)){
  $alt=input('sub'.$p);$until=input('until'.$p);
  if(!$alt)continue;
  if(!employee137($all[$alt]??[])||$alt===$p||$u['unit']!==$all[$alt]['unit']||!preg_match('/^\d{4}-\d\d-\d\d$/D',$until))fail('جانشین و پایان مرخصی را بررسی کنید');
  $end=date_create_immutable($until.' 23:59:59',wp_timezone());
  if(!$end||$end->format('Y-m-d')!==$until||$end->getTimestamp()>time()+90*DAY_IN_SECONDS)fail('حداکثر ۹۰ روز');
  if($end->getTimestamp()>time())$sub[$p]=[$alt,$end->getTimestamp()];
 }
 $digest=isset($_POST['digest']);
 $notify=isset($_POST['notify']);
 update_option('hd4rules',compact('rules','sub','digest','notify'),false);
 if($digest&&!wp_next_scheduled('hd4daily'))wp_schedule_event((new \DateTimeImmutable('tomorrow 08:00',wp_timezone()))->getTimestamp(),'daily','hd4daily');
 if(!$digest)wp_clear_scheduled_hook('hd4daily');
 logit($me['name'],'تنظیم ارجاع‌های جدید و گزارش روزانه');
}
function roster137($all){
 echo '<details><summary>افزودن از اکسل</summary><form method=post enctype="multipart/form-data">';nonce();
 echo '<label>فایل اکسل با ستون‌های نام، موبایل و واحد در اولین برگه<input name=sheet type=file accept=".xlsx"></label><label>یا سه ستون نام، موبایل و واحد را بدون عنوان از اکسل کپی کنید. دسترسی اولیه غیرفعال است.<textarea name=batch rows=5 maxlength=20000></textarea></label><button name=op value=roster>ثبت گروهی بدون دعوت</button></form></details>';
 ?>
 <script>
 (()=>{
 const f=document.querySelector("#team input[name=phone]:not([readonly])")?.form;
 if(!f||!navigator.contacts?.select)return;
 const b=document.createElement("button"), note=document.createElement("p"), choices=document.createElement("div");
 note.setAttribute("role","status");
 b.type="button";b.textContent="انتخاب از مخاطبان";
 b.onclick=async()=>{
 choices.replaceChildren();note.textContent="";
 try{
 const [c]=await navigator.contacts.select(["name","tel"],{multiple:false});
 if(!c)return;
 const numbers=[...new Set((c.tel||[]).map(t=>t.replace(/[۰-۹٠-٩]/g,d=>String(d.charCodeAt(0)%16)).replace(/[\s()\-\u200e\u200f]/g,"").replace(/^(?:\+98|0098|98)9/,"09")).filter(t=>/^09[0-9]{9}$/.test(t)))];
 const select=t=>{f.elements.namedItem("name").value=c.name?.[0]||"";f.elements.namedItem("phone").value=t;choices.replaceChildren();note.textContent="نام، شماره و سطح دسترسی را پیش از ثبت بررسی کنید.";};
 if(numbers.length===1)return select(numbers[0]);
 note.textContent=numbers.length?"شماره مورد نظر را انتخاب کنید":"شماره همراه معتبر پیدا نشد.";
 for(const t of numbers){const a=document.createElement("button");a.type="button";a.textContent=t;a.onclick=()=>select(t);choices.append(a);}
 }catch(e){if(e.name!=="AbortError")note.textContent="نام و شماره را دستی وارد کنید.";}
 };
 f.prepend(b,note,choices);
 })();
 </script>
 <?php
 $a=get_option('hd4rules',[]);$teams=[];
 foreach($all as $u)if($u['active'])$teams[$u['unit']][]=$u;
 echo '<details><summary>چارت واحدها و مسئولان</summary>';
 foreach($teams as $unit=>$staff){
 echo '<section style="border-right:4px solid teal;padding:10px"><b>'.esc_html($unit).'</b>';
 foreach($staff as $u)echo '<p>↳ '.esc_html(ROLES[$u['role']].' · '.$u['name']).'</p>';
 echo '</section>';}
 echo '</details><details><summary>ارجاع خودکار، جانشین و گزارش شهردار</summary><form method=post>';nonce();
 $select=function($key,$value,$u=null)use($all){
 echo '<select name="'.esc_attr($key).'"><option value="">بدون ارجاع خودکار</option>';
 foreach($all as $p=>$v)if(employee137($v)&&(!$u||($u['unit']===$v['unit']&&$u['phone']!==$p)))echo '<option value="'.esc_attr($p).'" '.selected($value,$p,false).'>'.esc_html($v['unit'].' · '.$v['name']).'</option>';
 echo '</select>';};
 foreach(PY137_CATEGORIES as $i=>$cat){echo '<label>'.esc_html($cat);$select('cat'.$i,$a['rules'][$cat]??'');echo '</label>';}
 echo '<p>جانشین هم‌واحد برای ارجاع خودکار جدید تا پایان تاریخ میلادی انتخابی</p>';
 foreach($all as $p=>$u)if(employee137($u)){
 $pair=$a['sub'][$p]??['',0];echo '<label>'.esc_html($u['name']);$select('sub'.$p,$pair[1]>time()?$pair[0]:'',$u);
 echo '<input type=date name="until'.esc_attr($p).'" value="'.($pair[1]>time()?wp_date('Y-m-d',$pair[1]):'').'"></label>';}
 echo '<label><input type=checkbox name=notify '.checked(!empty($a['notify']),true,false).'> پیامک تغییر وضعیت برای گزارش‌های دریافتی از خط پیامکی ۱۳۷ (هزینه ارسال از پنل شهرداری)</label>';
 echo '<label><input type=checkbox name=digest '.checked(!empty($a['digest']),true,false).'> خلاصه روزانه ساعت ۸ در بله برای شهرداران فعال متصل</label><button name=op value=rules>ذخیره تنظیمات</button></form></details>';
}
add_action('hd4daily',function(){
 if(empty(get_option('hd4rules',[])['digest']))return;
 $open=$late=$done=0;
 foreach(get_posts(['post_type'=>PY137_TYPE,'post_status'=>'private','numberposts'=>-1,'fields'=>'ids']) as $id){
 if(closed($id)){$done++;continue;}$open++;if((task($id)['due']??PHP_INT_MAX)<time())$late++;}
 foreach(people() as $u)if($u['active']&&$u['role']==='mayor'&&($chat=get_option('hd137_chat_'.$u['phone'])))say($chat,"کارنامه ۱۳۷ • ".wp_date('Y/m/d')."\nباز: $open | معوق: $late | بسته: $done\n".url().'#stats');
});
add_action('py4filed',function($id){
 if(!valid_case($id)||closed($id)||task($id)||get_post_meta($id,'_py137_dup_of',true))return;
 $a=get_option('hd4rules',[]);$all=people();$cat=get_post_meta($id,'_py137_category',true);$p=$a['rules'][$cat]??'';
 if(!employee137($all[$p]??[]))return;
 [$alt,$until]=$a['sub'][$p]??['',0];
 if($until>time()&&employee137($all[$alt]??[])&&$all[$alt]['unit']===$all[$p]['unit'])$p=$alt;
 $u=$all[$p];$urgent=preg_match('/خطر|برق گرفتگی|حادثه|ریزش|آتش سوزی|سقوط/u',get_post_field('post_content',$id,'raw'));
 $next=['owner'=>$p,'unit'=>$u['unit'],'due'=>time()+($urgent?4:48)*3600,'assigned'=>time(),'cycle'=>wp_generate_uuid4(),'version'=>wp_generate_uuid4(),'stage'=>'new','priority'=>$urgent?'فوری':'عادی','order'=>'بررسی و ثبت نتیجه','by'=>'ارجاع موضوعی'];
 if(add_post_meta($id,'_hd137',wp_slash($next),true)){py137_set_status($id,'review');logit('سامانه','ارجاع موضوعی به '.$u['name'],$id);plan($id,$next);}
});

function say($chat,$text,$extra=[]){
 $s=py137_settings();
 return !empty($s['bale_token'])&&py137_send('bale',$chat,$text,$s,$extra);
}
add_filter('rest_request_after_callbacks',function($response,$handler,$req){
 if(($handler['callback']??'')!=='py137_bale_in'||is_wp_error($response)||!($response instanceof \WP_REST_Response)||$response->get_status()!==200)return $response;
 $m=$req->get_json_params()['message']??[];
 $chat=(string)($m['chat']['id']??'');
 if(!$chat||($m['chat']['type']??'')!=='private'||$chat!==(string)($m['from']['id']??''))return $response;
 $c=$m['contact']??[];
 if(strpos($m['text']??'','/start')===0){
  say($chat,'برای دریافت اعلان‌های کاری در بله، شماره خود را تأیید کنید.', ['reply_markup'=>wp_json_encode(['keyboard'=>[[['text'=>'تأیید شماره من','request_contact'=>true]]],'resize_keyboard'=>true,'one_time_keyboard'=>true])]);
 }elseif($c){
  $p=py137_phone($c['phone_number']??'');
  $u=people()[$p]??[];
  $key='hd137_chat_'.$p;
  $unique=true;
  foreach(people() as $person)if($person['phone']!==$p&&get_option('hd137_chat_'.$person['phone'])===$chat)$unique=false;
  if($unique&&$chat===(string)($c['user_id']??'')&&!empty($u['active'])&&(get_option($key)===$chat||add_option($key,$chat,'',false))){
   logit($u['name'],'اتصال بله');
   say($chat,"اعلان‌های بله متصل شد. ورود به کارتابل به رمز عبور و کد پیامکی نیاز دارد.\n".url());
  }else say($chat,'شماره تأیید نشد. با مدیر سامانه تماس بگیرید.');
 }
 return $response;
},10,3);
function notify($id,$due,$reminder=false){
 $t=task($id);
 if(($t['due']??0)!==$due||get_post_status($id)!=='private'||in_array(get_post_meta($id,'_py137_status',true),['done','rejected'],true))return;
 $u=people()[$t['owner']]??[];
 if(!$u||!available137($u)||!allowed($u,$t,'work'))return;
 $chat=get_option('hd137_chat_'.$t['owner']);
 $msg=($reminder?'یادآوری پایان مهلت':'ارجاع تازه')." • ۱۳۷ #$id\n".wp_date('Y/m/d H:i',$due)."\n".url();
 $ok=$chat&&say($chat,$msg);
 logit('سامانه',($reminder?'یادآوری':'ارجاع').($ok?' ارسال شد':' • بله متصل نیست یا ارسال نشد'),$id);
}
add_action('hd137_due',__NAMESPACE__.'\notify',10,3);
add_action('admin_menu',function(){
 add_submenu_page('edit.php?post_type=py137_report','همکاران ۱۳۷','دسترسی و ارجاع','manage_options','hd137',function(){
 if(!current_user_can('manage_options'))fail();
 echo '<div class="wrap" dir="rtl"><h1>دسترسی و ارجاع ۱۳۷</h1><p>برای مشاهده پرونده‌ها، مدیرکل هم باید با رمز و کد پیامکی وارد کارتابل شود.</p><a class="button" href="'.esc_url(url()).'">ورود به کارتابل</a>';
 if(isset($_GET['manager_saved']))echo '<div class="notice notice-success"><p>تنظیمات مدیرکل ذخیره شد.</p></div>';
 echo '<h2>تعیین مدیرکل کارتابل</h2><p>شماره جدید را ثبت کنید یا برای تغییر حساب موجود، همان شماره را انتخاب کنید. ارتقا به مدیرکل دسترسی کامل به پرونده‌ها و مدیریت همکاران می‌دهد.</p>';
 echo '<form method="post" action="'.esc_url(admin_url('admin-post.php')).'"><input type="hidden" name="action" value="hd137_manager">';
 wp_nonce_field('hd137_manager');
 echo '<p><label>حساب <select name="person"><option value="new">ثبت مدیرکل جدید</option>';
 foreach(people() as $p=>$u)echo '<option value="'.esc_attr($p).'">'.esc_html($u['name'].' • '.$p.' • '.(ROLES[$u['role']]??'').' • '.(!empty($u['active'])?'فعال':'غیرفعال')).'</option>';
 echo '</select></label></p><p><label>عملیات <select name="mode"><option value="grant">تعیین مدیرکل</option><option value="disable">غیرفعال کردن مدیرکل انتخابی</option></select></label></p>
 <p><label>نام و نام خانوادگی برای حساب جدید <input name="fullname" maxlength="80"></label></p>
 <p><label>شماره همراه برای ثبت یا تأیید حساب انتخابی <input type="tel" dir="ltr" name="mobile" required maxlength="20"></label></p>
 <p><label>رمز تازه برای تعیین مدیرکل (حداقل ۱۲ نویسه) <input type="password" name="newpass" autocomplete="new-password" minlength="12" maxlength="128"></label></p>
 <p><label><input type="checkbox" required name="confirm">شماره و تغییر دسترسی را تأیید می‌کنم.</label></p>';
 submit_button('ذخیره تنظیمات مدیرکل');
 echo '</form></div>';
 });
});
add_action('admin_post_hd137_manager',function(){
 if(!is_ssl()||!current_user_can('manage_options')||$_SERVER['REQUEST_METHOD']!=='POST'||empty($_POST['confirm']))fail();
 check_admin_referer('hd137_manager');
 $all=people();$p=py137_phone(input('mobile'));$choice=input('person');$mode=input('mode');
 if(!preg_match('/^09[0-9]{9}$/D',$p)||!in_array($mode,['grant','disable'],true))fail('شماره و عملیات را بررسی کنید.');
 if($choice==='new'){
  if(isset($all[$p])||!input('fullname')||$mode!=='grant')fail('برای شماره موجود، حساب را از فهرست انتخاب کنید. برای شماره جدید، نام لازم است.');
  $u=['phone'=>$p,'name'=>input('fullname'),'unit'=>'مدیریت'];
 }else{
  if($choice!==$p||empty($all[$p]))fail('شماره با حساب انتخابی یکسان نیست.');
  $u=$all[$p];
 }
 if($mode==='disable'){
  if($u['role']!=='manager')fail();
  $u['active']=false;
 }else{
  $pass=wp_unslash($_POST['newpass']??'');
  if(!is_string($pass)||mb_strlen(trim($pass))<12||mb_strlen($pass)>128)fail('رمز معتبر ۱۲ تا ۱۲۸ نویسه‌ای لازم است.');
  $u['role']='manager';$u['hash']=wp_hash_password($pass);$u['active']=true;
 }
 $u['rev']=wp_generate_uuid4();$all[$p]=$u;
 if(!update_option('hd137_people',$all,false))fail('ذخیره انجام نشد.');
 delete_option('hd137_chat_'.$p);
 logit('مدیر سایت #'.get_current_user_id(),($mode==='grant'?'تعیین مدیرکل و تغییر رمز • ':'غیرفعال‌سازی مدیرکل • ').$u['name']);
 wp_safe_redirect(admin_url('edit.php?post_type=py137_report&page=hd137&manager_saved=1'),303);exit;
});
add_action('admin_notices',function(){
 if(current_user_can('manage_options')&&in_array(get_current_screen()->id??'',['dashboard','py137_report_page_py137-settings','edit-py137_report','py137_report_page_hd137'],true))
 echo '<p><a class="button button-primary" href="'.esc_url(url()).'">۱۳۷ • همکاران و ارجاع</a></p>';
});
function policy137(){
 return get_option('hd137_policy',['epoch'=>'first','locked'=>false]);
}
function available137($u){
 return deskEligible137($u)&&(!policy137()['locked']||$u['role']==='manager');
}
function securityEvent137($phone,$event){
 $list=get_option('hd137_security',[]);
 $ua=$_SERVER['HTTP_USER_AGENT']??'';
 $os=stripos($ua,'PayamYarDesk')!==false?'پیام‌یار اندروید':(stripos($ua,'android')!==false?'اندروید':(preg_match('/iPhone|iPad/i',$ua)?'آیفون یا آیپد':(stripos($ua,'windows')!==false?'ویندوز':'مرورگر')));
 $id=substr(hash_hmac('sha256',$phone,wp_salt('auth')),0,20);
 array_unshift($list,[$id,time(),$os,$event]);
 update_option('hd137_security',array_slice($list,0,500),false);
 return $os;
}
function failed137($p,$error){
 $bucket='hd137_fail_'.hash('sha256',$p.'|'.($_SERVER['REMOTE_ADDR']??''));
 $counter='steps_'.$bucket;
 $n=min(10,1+(int)get_transient($counter));
 set_transient($counter,$n,3600);
 if($n>=4){
  set_transient($bucket,1,min(1800,30*(2**($n-4))));
  securityEvent137($p,'مسدودی موقت');
 }elseif(py137_limited($bucket,4,600)){
  set_transient($bucket,1,900);
  securityEvent137($p,'مسدودی موقت ۱۵ دقیقه‌ای');
 }else securityEvent137($p,'ورود ناموفق');
 return $error;
}
function blocked137($p){
 return get_transient('hd137_fail_'.hash('sha256',$p.'|'.($_SERVER['REMOTE_ADDR']??'')));
}
function validSession137($key,$all){
 $s=get_transient($key);
 if(!is_array($s)||($s['epoch']??null)!==policy137()['epoch']||($s['exp']??0)<=time()||!get_transient('idle_'.$key))return [];
 $u=$all[$s['p']]??[];
 return available137($u)&&$u['rev']===$s['rev']&&(get_option('hd137_keys_'.$s['p'],[])[$s['id']]??'')===$key?$s:[];
}
function startSession137($u,$proof='',$app=null){
 $p=$u['phone'];$token=bin2hex(random_bytes(32));
 delete_transient('steps_hd137_fail_'.hash('sha256',$p.'|'.($_SERVER['REMOTE_ADDR']??'')));
 $key='hd137_mfa2_'.hash('sha256',$token);
 $device=$app['install']??$_COOKIE['__Host-hd137device']??'';
 if(!is_string($device)||!preg_match('/^[a-f0-9]{64}$/D',$device))$device=bin2hex(random_bytes(32));
 $d=hash('sha256',$device.'|'.$p);
 $devices=get_option('hd137_known_'.$p,[]);
 $fresh=empty($devices[$d])||$devices[$d]<time()-90*DAY_IN_SECONDS;
 $os=securityEvent137($p,$fresh?'ورود موفق از دستگاه جدید':'ورود موفق');
 $s=['p'=>$p,'rev'=>$u['rev'],'epoch'=>policy137()['epoch'],'exp'=>time()+7200,'start'=>time(),'os'=>$os,'id'=>wp_generate_uuid4(),'dev'=>$d];
 if($app!==null){$s['native']=true;$s['bound']=!empty($app['bound']);$s['os']=$app['device'];$os=$s['os'];}
 if(!set_transient('idle_'.$key,time(),1800)||!set_transient($key,$s,7200))fail('ساخت نشست ممکن نشد.');
 $keys=get_option('hd137_keys_'.$p,[]);
 foreach($keys as $id=>$other){
  $old=get_transient($other);
  if(!$old||($old['dev']??'')===$d||!get_transient('idle_'.$other)){
   delete_transient($other);delete_transient('idle_'.$other);unset($keys[$id]);
  }
 }
 while(count($keys)>=10){$other=array_shift($keys);delete_transient($other);delete_transient('idle_'.$other);}
 $keys[$s['id']]=$key;
 if(!update_option('hd137_keys_'.$p,$keys,false)){delete_transient($key);fail();}
 if($proof!=='')set_transient('hd137_hint_'.hash('sha256',$proof),$key,7200);
 if($app===null)deskCookie137($token,7200);
 if($app===null)setcookie('__Host-hd137device',$device,['expires'=>time()+90*DAY_IN_SECONDS,'path'=>'/','secure'=>true,'httponly'=>true,'samesite'=>'Lax']);
 $devices[$d]=time();arsort($devices);update_option('hd137_known_'.$p,array_slice($devices,0,12,true),false);
 if($fresh){
  $alert="کارتابل ۱۳۷ • ورود از دستگاه جدید\n".$os." • ".wp_date('Y/m/d H:i')."\nاگر شما نبودید، از بخش امنیت، نشست را قطع کنید و با مدیر تماس بگیرید.";
  if(!send_sms($p,$alert))securityEvent137($p,'ارسال هشدار دستگاه جدید ناموفق بود');
 }
 logit($u['name'],'ورود با رمز و کد پیامکی');if($app!==null)return ['token'=>$token];home();
}
function securityAction137($me,$op,$all){
 if($op==='revoke137'){
  $p=input('target');$id=input('sid');
  if($me['role']!=='manager'&&$p!==$me['phone'])fail();
  if(!isset($all[$p]))fail();
  $key=get_option('hd137_keys_'.$p,[])[$id]??'';
  if(!$key||strpos($key,'hd137_mfa2_')!==0)fail();
  $s=get_transient($key);
  if(!$s||$s['p']!==$p||$s['id']!==$id)fail('این نشست دیگر فعال نیست.');
  delete_transient($key);delete_transient('idle_'.$key);
  $known=get_option('hd137_known_'.$p,[]);unset($known[$s['dev']]);update_option('hd137_known_'.$p,$known,false);
  securityEvent137($p,'قطع دسترسی دستگاه');logit($me['name'],'قطع نشست '.$all[$p]['name']);
  return;
 }
 if($me['role']!=='manager'||!isset($_POST['confirm_lock']))fail();
 $pass=wp_unslash($_POST['checkpass']??'');
 if(!is_string($pass)||py137_limited('lock137'.$me['phone'],5,600)||!wp_check_password($pass,$me['hash']))fail('رمز یا تعداد تلاش مجاز را بررسی کنید.');
 $lock=$op==='lock137';
 if(!update_option('hd137_policy',['epoch'=>wp_generate_uuid4(),'locked'=>$lock],false))fail();
 logit($me['name'],$lock?'قفل اضطراری کارکنان':'بازگشایی حساب‌های کارکنان');
 deskLogout137();
}
function securityPanel137($me,$all){
 $manager=$me['role']==='manager';$labels=[];
 echo '<section id="security"><h2>دستگاه‌های متصل</h2><p>زمان آخرین فعالیت به وقت سایت است. نام دستگاه از برنامه یا مرورگر دریافت می‌شود.</p>';
 if($manager){
  $lock=policy137()['locked'];
  echo '<details><summary>'.($lock?'قفل فعال است • بازگشایی':'قفل اضطراری کارکنان').'</summary><form method="post">';nonce();
  echo '<p>تمام نشست‌ها پایان می‌یابند. در حالت قفل فقط مدیرکل‌ها می‌توانند با تأیید دومرحله‌ای دوباره وارد شوند.</p><label>رمز مدیرکل<input autocomplete="current-password" type="password" name="checkpass" required></label><label><input type="checkbox" required name="confirm_lock">تغییر وضعیت را تأیید می‌کنم</label><button name="op" value="'.($lock?'unlock137':'lock137').'">'.($lock?'بازگشایی':'قفل اضطراری').'</button></form></details>';
 }
 foreach($all as $p=>$u){
  if(!$manager&&$me['phone']!==$u['phone'])continue;
  $labels[substr(hash_hmac('sha256',(string)$p,wp_salt('auth')),0,20)]=$u['name'];
  foreach(get_option('hd137_keys_'.$p,[]) as $id=>$key){
   $s=validSession137($key,$all);if(!$s||$s['p']!==$u['phone'])continue;
   echo '<details><summary>'.esc_html($u['name'].' • '.$s['os'].' • '.wp_date('H:i',$s['start']).($key===session_key()?' • این دستگاه':'')).'</summary><p>آخرین فعالیت '.wp_date('Y/m/d H:i',(int)get_transient('idle_'.$key)).'</p><form method="post">';nonce();
   echo '<input type="hidden" name="target" value="'.esc_attr($p).'"><input type="hidden" name="sid" value="'.esc_attr($id).'"><button name="op" value="revoke137">قطع دسترسی این دستگاه</button></form></details>';
  }
 }
 echo '<h2>تاریخچه امنیتی</h2>';
 foreach(get_option('hd137_security',[]) as [$id,$at,$os,$event]){
  if(!$manager&&!isset($labels[$id]))continue;
  echo '<p>'.esc_html(wp_date('Y/m/d H:i',$at).' • '.($labels[$id]??'ناشناس').' • '.$os.' • '.$event).'</p>';
 }
 echo '</section>';
}

function deskCookie137($token,$ttl){
 if(!setcookie('__Host-hd137',$token,['expires'=>time()+$ttl,'path'=>'/','secure'=>true,'httponly'=>true,'samesite'=>'Lax']))fail('ذخیره نشست ممکن نشد.');
 $_COOKIE['__Host-hd137']=$token;
}
function session_key(){
 $token=$_COOKIE['__Host-hd137']??'';
 if(!is_string($token)||!preg_match('/^[a-f0-9]{64}$/D',$token)){
  if($_SERVER['REQUEST_METHOD']!=='GET')fail('صفحه ورود را تازه کنید و کوکی مرورگر را فعال کنید.');
  $token=bin2hex(random_bytes(32));deskCookie137($token,1800);
 }
 return 'hd137_mfa2_'.hash('sha256',$token);
}
function deskEligible137($u){
 return !empty($u['active'])&&!empty($u['hash'])&&!empty($u['rev'])&&isset(ROLES[$u['role']??'']);
}
function deskLogout137(){
 $key=session_key();delete_transient($key);delete_transient('idle_'.$key);delete_transient('otp_'.$key);
 deskCookie137('',-3600);
}
function deskUser137($all){
 $key=session_key();$session=validSession137($key,$all);
 if(!$session)return [];
 if(!isset($_GET['pulse'])&&!isset($_GET['image']))set_transient('idle_'.$key,time(),1800);
 return $all[$session['p']];
}
function login($all,$native=false,$app=null){
 $ip=$_SERVER['REMOTE_ADDR']??'';
 $op=input('op');$key=$native?'m137_'.hash('sha256',input('challenge')):session_key();$k='otp_'.$key;
 $bad='ورود انجام نشد. اطلاعات ورود را بررسی کنید یا با مدیر سامانه تماس بگیرید.';
 if($op==='restart'){delete_transient($k);home();}
 if(py137_limited('desk2ip'.$ip,30,600))return 'تعداد تلاش‌ها زیاد است. چند دقیقه دیگر تلاش کنید.';
 if($op==='request_sms'){
  $p=py137_phone(input('phone'));$pass=wp_unslash($_POST['pass']??'');
  if(!preg_match('/^09[0-9]{9}$/D',$p)||!is_string($pass)||$pass===''||strlen($pass)>4096||py137_limited('desk2pass'.$p,6,600))return $bad;
  $u=$all[$p]??[];
  if(blocked137($p))return $bad;
  if(!available137($u)){wp_hash_password($pass);return failed137($p,$bad);}
  if(!wp_check_password($pass,$u['hash']))return failed137($p,$bad);
  if(py137_limited('desk2wait'.$p,1,60)||py137_limited('desk2hour'.$p,5,3600)||py137_limited('desk2send'.$ip,12,3600))return 'درخواست کد محدود شده است. کمی بعد دوباره تلاش کنید.';
  if(!$native)delete_transient($k);
  $token=bin2hex(random_bytes(32));
  if(!$native)deskCookie137($token,1800);
  $k=$native?'otp_m137_'.hash('sha256',$token):'otp_'.session_key();
  $code=(string)random_int(100000,999999);
  $challenge=['epoch'=>policy137()['epoch'],'p'=>$p,'rev'=>$u['rev'],'hash'=>wp_hash_password($code),'exp'=>time()+180];
  if($app!==null)$challenge['app']=hash('sha256',$app['install']);
  if(!set_transient($k,$challenge,180))return $bad;
  if(!send_sms($p,"کارتابل ۱۳۷ شهرداری بشرویه\nکد ورود: ".$code."\nاعتبار ۳ دقیقه. کد را به کسی ندهید.")){
   delete_transient($k);return 'ارسال پیامک انجام نشد. با مدیر سامانه تماس بگیرید.';
  }
  if($app!==null)return ['challenge'=>$token];
  if($native)wp_send_json(['challenge'=>$token]);
  home();
 }
 if($op!=='verify_sms')return $bad;
 $challenge=get_transient($k);
 if(!is_array($challenge)||$challenge['exp']<=time()){delete_transient($k);return 'کد منقضی شده است. دوباره وارد شوید.';}
 if(isset($challenge['app'])!==($app!==null)||($app!==null&&!hash_equals($challenge['app'],hash('sha256',$app['install']))))return $bad;
 $p=$challenge['p'];$u=$all[$p]??[];
 if(!available137($u)||blocked137($p)||($challenge['epoch']??null)!==policy137()['epoch']||$u['rev']!==$challenge['rev']||py137_limited('desk2verify'.$key,5,180)){
  delete_transient($k);return 'درخواست معتبر نیست. دوباره وارد شوید.';
 }
 $otp=py137_digits(input('otp'));
 if(!preg_match('/^[0-9]{6}$/D',$otp)||!wp_check_password($otp,$challenge['hash']))return failed137($p,'کد پیامکی نادرست است.');
 if(!delete_transient($k))return $bad;
 if($app!==null)return startSession137($u,'',$app);
 if($native){
  $ticket=bin2hex(random_bytes(32));$proof=bin2hex(random_bytes(32));
  if(!set_transient('hd137_boot_'.hash('sha256',$ticket),[$p,$u['rev'],$proof,$challenge['epoch']],60))return $bad;
  wp_send_json(['ticket'=>$ticket,'proof'=>$proof]);
 }
 startSession137($u);
}
function native137($all){
 if($_SERVER['REQUEST_METHOD']!=='POST'||isset($_SERVER['HTTP_ORIGIN'])&&$_SERVER['HTTP_ORIGIN']!=='null'&&$_SERVER['HTTP_ORIGIN']!=='https://honarmardomi.ir')fail();
 if(isset($_GET['open137'])){
  if(strpos($_SERVER['HTTP_USER_AGENT']??'','PayamYarDesk')===false)fail();
  $key='hd137_boot_'.hash('sha256',input('handover'));
  $row=get_transient($key);
  if(!$row||!delete_transient($key))fail('مهلت ورود پایان یافت.');
  [$p,$rev,$proof,$epoch]=$row;$u=$all[$p]??[];
  if(!available137($u)||$u['rev']!==$rev||$epoch!==policy137()['epoch'])fail();
  startSession137($u,$proof);
 }
 if(($_SERVER['HTTP_X_PAYAMYAR_DESK']??'')!=='1')fail();
 $op=input('op');
 if($op==='status'){
  $proof=input('proof');
  $key=preg_match('/^[a-f0-9]{64}$/D',$proof)?get_transient('hd137_hint_'.hash('sha256',$proof)):false;
  wp_send_json(['active'=>$key&&validSession137($key,$all)]);
 }
 if(!in_array($op,['request_sms','verify_sms'],true))fail();
 wp_send_json(['error'=>login($all,true)]);
}
function save_person($all,$actor){
 $p=py137_phone(input('phone'));
 $u=$all[$p]??[];
 $pass=wp_unslash($_POST['pass']??'');
 if(!preg_match('/^09[0-9]{9}$/D',$p)||!input('name')||!input('unit')||!isset(ROLES[input('role')]))fail('شماره، نام، نقش و واحد را بررسی کنید.');
 if(($u['rev']??'')!==input('rev'))fail('شماره تکراری یا فرم قدیمی است. صفحه را تازه کنید.');
 if(!is_string($pass)||($pass!==''&&(mb_strlen(trim($pass))<12||mb_strlen($pass)>128)))fail('رمز باید ۱۲ تا ۱۲۸ نویسه باشد.');
 if(isset($_POST['active'])&&$pass===''&&empty($u['hash']))fail('برای فعال‌سازی، رمز ورود لازم است.');
 $active=isset($_POST['active']);
 $all[$p]=['phone'=>$p,'active'=>$active,'name'=>input('name'),'unit'=>input('unit'),'role'=>input('role'),'hash'=>$pass!==''?wp_hash_password($pass):($u['hash']??''),'rev'=>wp_generate_uuid4()];
 if(!update_option('hd137_people',$all,false))fail('ذخیره انجام نشد.');
 delete_transient('hd137_code_'.$p);
 if(!$active||isset($_POST['unlink']))delete_option('hd137_chat_'.$p);
 if($active&&(empty($u['active'])||isset($_POST['invite'])))event137(time(),['invite',$p,$all[$p]['rev']]);
 logit($actor,'ذخیره دسترسی '.input('name').' • '.ROLES[input('role')].($active?' فعال':' غیرفعال'));
}
const STAGES=['new'=>'مشاهده نشده','seen'=>'مشاهده شد','ack'=>'دریافت شد','start'=>'در حال اجرا','back'=>'درخواست ارجاع مجدد','check'=>'منتظر تأیید مدیر','fix'=>'نیازمند اصلاح','done'=>'تأیید نهایی'];
const TIMES=['sms'=>['پیامک در صورت عدم مشاهده (دقیقه)',15],'idle'=>['هشدار عدم شروع (دقیقه)',120],'near'=>['یادآوری پیش از مهلت (دقیقه)',60],'late'=>['هشدار شهردار پس از مهلت (دقیقه)',1440]];
function cfg(){
 $c=get_option('hd137_config',[])+['bot'=>'','units'=>'خدمات شهری،عمران،فضای سبز،تأسیسات،حمل‌ونقل و ترافیک،شهرسازی،زیباسازی،بازرسی'];
 foreach(TIMES as $k=>$v)$c[$k]=$c[$k]??$v[1];
 return $c;
}
function bot($resolve=false){
 $name=cfg()['bot']?:get_transient('hd137_bot_name');
 if(!$name&&$resolve&&!get_transient('hd137_bot_wait')&&($token=py137_settings()['bale_token'])){
  set_transient('hd137_bot_wait',1,180);
  $r=py137_bale_call('getMe',[],$token);
  $name=$r['result']['username']??'';
  if($name)set_transient('hd137_bot_name',$name,3600);
 }
 return $name&&preg_match('/^[a-zA-Z0-9_]{3,64}$/D',$name)?'https://ble.ir/'.$name:'';
}
function linkto($id){return url().'&case='.absint($id);}
function send_sms($p,$msg,$id=0){
 $ok=preg_match('/^09\d{9}$/D',$p)&&function_exists('hb_sms_send')&&hb_sms_send([$p],$msg)===true;
 logit('سامانه',$ok?'درخواست پیامک پذیرفته شد':'خطای پیامک • تنظیمات و پنل ارسال را بررسی کنید',$id);
 return $ok;
}
function event137($when,$args){
 if(!wp_schedule_single_event(max(time()+1,$when),'hd137_job',$args))logit('سامانه','خطا در زمان‌بندی '.$args[0],$args[1]);
}
function plan($id,$t){
 $now=time();$c=cfg();$due=$t['due'];
 foreach(['first'=>$now,'sms'=>$now+60*$c['sms'],'idle'=>$now+60*$c['idle'],'near'=>$due-min(60*$c['near'],max(1,(int)(($due-$now)/2))),'due'=>$due,'late'=>$due+60*$c['late']] as $k=>$when)
 event137($when,[$k,$id,$t['cycle']]);
}
function staff_sms($p,$id,$text){
 return send_sms($p,"شهرداری بشرویه • ۱۳۷\n".$text."\nگزارش ".$id." را بررسی و نتیجه را ثبت کنید.\n".linkto($id)."\n".bot(true),$id);
}
function heads($id,$roles,$why,$unit=''){
 $count=0;
 foreach(people() as $u){
  if(!$u['active']||!in_array($u['role'],$roles,true)||($unit&&$unit!==$u['unit']))continue;
  $p=$u['phone'];$chat=get_option('hd137_chat_'.$p);
  if(!$chat||!say($chat,"۱۳۷ • $why\n".linkto($id)))staff_sms($p,$id,$why);
  $count++;
 }
 if(!$count)logit('سامانه','گیرنده فعال برای هشدار تعریف نشده • '.$why,$id);
 return $count;
}
function valid_case($id){return get_post_type($id)===PY137_TYPE&&get_post_status($id)==='private';}
function closed($id){return in_array(get_post_meta($id,'_py137_status',true),['done','rejected'],true);}
function dispatch_job($kind,$id,$cycle){
 if(!function_exists('py137_settings'))return;
 if($kind==='invite'){
  $u=people()[$id]??[];
  if(!empty($u['active'])&&$u['rev']===$cycle)send_sms($id,"دسترسی کارتابل ۱۳۷ شهرداری بشرویه فعال شد. برای ورود به رمز عبور و کد پیامکی نیاز دارید.\n".url());
  return;
 }
 $t=task($id);
 if(!valid_case($id)||($t['cycle']??'')!==$cycle)return;
 if($kind==='survey'){
  if(($t['stage']??'')==='done'&&closed($id))survey($id);
  return;
 }
 if(closed($id))return;
 $stage=$t['stage'];$p=$t['owner'];$u=people()[$p]??[];
 if($kind==='review'||$kind==='back'){
  if($stage===($kind==='review'?'check':'back'))heads($id,['manager','dispatch','mayor'],STAGES[$stage]);
  return;
 }
 if($stage==='check'||$stage==='back')return;
 if($kind==='idle'){
  if(empty($t['started'])&&!heads($id,['lead'],'عملیات شروع نشده',$t['unit']))heads($id,['dispatch','manager'],'عملیات شروع نشده');
  return;
 }
 if($kind==='due'){heads($id,['dispatch','manager'],'مهلت رسیدگی گذشته');return;}
 if($kind==='late'){heads($id,['mayor'],'تأخیر در رسیدگی');return;}
 if(empty($u['active'])||$u['unit']!==$t['unit']||!in_array($u['role'],['lead','worker'],true)){
  logit('سامانه','مسئول فعال نیست؛ ارجاع را اصلاح کنید',$id);return;
 }
 if($kind==='sms'&&(!empty($t['seen'])||get_post_meta($id,'_hd137_sms',true)===$cycle))return;
 if($kind==='first'&&!empty($t['seen']))return;
 if($kind==='near'&&time()>=$t['due'])return;
 $msg=($kind==='near'?'یادآوری پایان مهلت':($stage==='fix'?'اصلاح گزارش':'ارجاع تازه')).' • '.$t['priority']."\nمهلت ".wp_date('Y/m/d H:i',$t['due']);
 $chat=get_option('hd137_chat_'.$p);
 if($kind!=='sms'&&$chat){
  $buttons=[[['text'=>'مشاهده گزارش','url'=>linkto($id)]]];
  foreach(['ack'=>'دریافت کردم','start'=>'شروع عملیات','back'=>'درخواست ارجاع مجدد'] as $k=>$label)
   $buttons[][]=['text'=>$label,'callback_data'=>"desk:$k:$id:".substr($cycle,0,12)];
  $buttons[]=[['text'=>'عکس و اعلام رفع مشکل','url'=>linkto($id).'#work']];
  if(say($chat,"گزارش ۱۳۷ #$id\n".$t['unit']."\n$msg\nپس از بررسی، نتیجه را ثبت کنید.",['reply_markup'=>wp_json_encode(['inline_keyboard'=>$buttons])])){
   logit('سامانه','بله • ارسال شد',$id);return;
  }
  logit('سامانه','ارسال بله ناموفق',$id);
 }
 if(staff_sms($p,$id,$msg)&&$kind!=='near')update_post_meta($id,'_hd137_sms',$cycle);
}
add_action('hd137_job',__NAMESPACE__.'\dispatch_job',10,3);
function advance($id,$me,$op,$t,$note=''){
 $stage=$t['stage']??'new';
 if(!available137($me))return false;
 $owner=($me['phone']??'')!==''&&$me['phone']===($t['owner']??'')&&in_array($me['role'],['worker','lead'],true)&&$me['unit']===$t['unit'];
 $review=in_array($me['role'],['manager','dispatch','mayor'],true);
 if(!valid_case($id)||closed($id)||empty($me['active'])||empty($t['owner']))return false;
 $next=$t;$now=time();
 if($op==='done'||$op==='fix'){
  if(!$review||$stage!=='check'||($op==='fix'&&!$note))return false;
  if($op==='fix'){
   $next['cycle']=wp_generate_uuid4();$next['due']=$now+max(1,min(720,(int)input('hours')))*3600;
   unset($next['seen'],$next['started']);$next['order']=$note;
  }else $next['finished']=$now;
 }else{
  if(!$owner||in_array($stage,['check','back','done'],true)||!in_array($op,['seen','ack','start','check','back'],true))return false;
  if(($op==='seen'&&!empty($t['seen']))||($op==='ack'&&in_array($stage,['ack','start'],true))||($op==='start'&&$stage==='start'))return false;
  if($op==='check'&&(!$note||!py137_photo_path($id,'_py137_after')||!py137_photo_path($id,'_py137_photo')))return false;
  $next['seen']=$t['seen']??$now;
  if($op==='start'||$op==='check')$next['started']=$t['started']??$now;
 }
 $next['stage']=$op;$next['version']=wp_generate_uuid4();
 if(!update_post_meta($id,'_hd137',wp_slash($next),$t))return false;
 if($owner&&$op!=='seen')add_post_meta($id,'_hd137_first',time(),true);
 logit($me['name'],STAGES[$op].' '.$note,$id);
 if($op==='done'&&isset($t['due'])&&$now>$t['due'])update_post_meta($id,'_hd137_delayed',1);
 if($op==='done'){if(input('citizen')!=='')update_post_meta($id,'_py137_note',wp_slash(mb_substr(input('citizen'),0,400)));py137_set_status($id,'done');event137($now,['survey',$id,$next['cycle']]);}
 if($op==='fix')plan($id,$next);
 if($op==='check'||$op==='back')event137($now,[$op==='check'?'review':'back',$id,$next['cycle']]);
 return true;
}
add_filter('rest_dispatch_request',function($resp,$req,$route,$handler){
 if($resp!==null||($handler['callback']??'')!=='py137_bale_in')return $resp;
 $s=py137_settings();
 if(!$s['bale_hook']||!$s['bale_token']||!hash_equals($s['bale_hook'],(string)$req['key']))return $resp;
 $update=$req->get_json_params();$tap=$update['callback_query']??[];$data=$tap['data']??'';
 $message=$update['message']??[];
 if(!empty($message['photo'])){
  foreach([$message['caption']??'',$message['reply_to_message']['text']??'',$message['reply_to_message']['caption']??''] as $line){
   if(preg_match('/137-([0-9]{1,12})/',py137_digits($line),$match)&&task((int)$match[1]))return new \WP_REST_Response(['ok'=>true],200);
  }
 }
 if(preg_match('/^desk:(ack|start|back):(\d+):([a-f0-9-]{12})$/D',$data,$m)){
  $id=(int)$m[2];$t=task($id);$u=people()[$t['owner']??'']??[];$chat=(string)($tap['from']['id']??'');$ok=false;
  if($chat&&$u&&$chat===(string)($tap['message']['chat']['id']??'')&&($tap['message']['chat']['type']??'')==='private'&&get_option('hd137_chat_'.$u['phone'])===$chat&&substr($t['cycle']??'',0,12)===$m[3])
   $ok=advance($id,$u,$m[1],$t);
  py137_bale_call('answerCallbackQuery',['callback_query_id'=>$tap['id'],'text'=>$ok?'ثبت شد':'وضعیت یا دسترسی تغییر کرده است'],$s['bale_token']);
  return new \WP_REST_Response(['ok'=>true],200);
 }
 if(preg_match('/^py137:(?:review|done):(\d+)$/D',$data,$m)&&task((int)$m[1])){
  py137_bale_call('answerCallbackQuery',['callback_query_id'=>$tap['id'],'text'=>'این گزارش در کارتابل ۱۳۷ پیگیری می‌شود.'],$s['bale_token']);
  return new \WP_REST_Response(['ok'=>true],200);
 }
 return $resp;
},10,4);
function survey($id){
 $body=explode("\nروش:",get_post_field('post_content',$id,'raw'),2)[0];
 if(!preg_match('/^تماس: ([+0-9۰-۹٠-٩ -]+)$/mu',$body,$matches)||!preg_match('/^09\d{9}$/D',$p=py137_phone($matches[1])))return;
 $key=bin2hex(random_bytes(24));
 set_transient('hd137_vote_'.hash('sha256',$key),[$id,task($id)['cycle']],604800);
 send_sms($p,"شهرداری بشرویه • رسیدگی به گزارش $id پایان یافت. نظر شما یا درخواست بررسی مجدد تا ۷ روز:\n".url().'&vote='.$key,$id);
}
function feedback(){
 $key='hd137_vote_'.hash('sha256',sanitize_text_field($_GET['vote']));
 [$id,$cycle]=get_transient($key)?:[0,''];$t=task($id);
 if(!$id||!valid_case($id)||$cycle!==($t['cycle']??'')||($t['stage']??'')!=='done')fail('پیوند اعتبار ندارد یا قبلاً استفاده شده است.');
 header('Content-Type: text/html; charset=utf-8');
 echo '<meta name=viewport content="width=device-width,initial-scale=1"><main dir=rtl style="font:18px/2 Tahoma;text-align:center;padding:24px;color:#114459"><h2>شهرداری بشرویه • گزارش '.$id.'</h2>';
 if($_SERVER['REQUEST_METHOD']==='POST'){
  if(!wp_verify_nonce(input('ticket'),$key)||!in_array(input('result'),['ok','again'],true)||!delete_transient($key))fail();
  $previous=$t;$again=input('result')==='again';$t['vote']=$again?'بررسی مجدد':'راضی';
  $t['version']=wp_generate_uuid4();
  if($again)$t['stage']='back';
  if(!update_post_meta($id,'_hd137',wp_slash($t),$previous))fail();
  if($again){py137_set_status($id,'review');event137(time(),['back',$id,$cycle]);}
  logit('شهروند',$t['vote'],$id);
  echo 'نظر شما ثبت شد. از همراهی شما سپاسگزاریم.';exit;
 }
 echo 'آیا مشکل برطرف شده است؟<form method=post>';wp_nonce_field($key,'ticket',false);
 echo '<button style="padding:16px;margin:6px" name=result value=ok>بله، رضایت دارم</button><button style="padding:16px" name=result value=again>درخواست بررسی مجدد</button></form></main>';exit;
}
function save_config(){
 $c=['units'=>input('units'),'bot'=>ltrim(input('bot'),'@')];
 if(!$c['units']||($c['bot']&&!preg_match('/^[a-zA-Z0-9_]{3,64}$/D',$c['bot'])))fail('نام کاربری ربات و فهرست واحدها را بررسی کنید.');
 foreach(TIMES as $k=>$v)$c[$k]=max(1,min(43200,(int)input($k)));
 update_option('hd137_config',$c,false);
}
function settings_form(){
 $c=cfg();
 echo '<details><summary>تنظیم واحدها، ربات و زمان هشدارها</summary><form method=post>';nonce();
 echo '<label style="flex-basis:100%">واحدها با ویرگول جدا شوند<input required name=units value="'.esc_attr($c['units']).'"></label><label>نام کاربری ربات بله (خالی برای تشخیص خودکار)<input name=bot dir=ltr value="'.esc_attr($c['bot']).'"></label>';
 foreach(TIMES as $k=>$v)echo '<label>'.$v[0].'<input required type=number min=1 max=43200 name="'.$k.'" value="'.(int)$c[$k].'"></label>';
 echo '<button name=op value=config>ذخیره برای ارجاع‌های بعدی</button></form></details><datalist id=units>';
 foreach(preg_split('/[,،]/u',$c['units']) as $unit)echo '<option value="'.esc_attr(trim($unit)).'">';
 echo '</datalist><p>برای شماره فعال جدید، پیامک دعوت ارسال می‌شود. برای تغییر واحد، مشخصات همکار را هم ویرایش کنید.</p>';
}
function attach137($id,$field,$key){
 $f=$_FILES[$field]??[];
 if(!$f||$f['error']===UPLOAD_ERR_NO_FILE)return;
 if($f['error']||!is_uploaded_file($f['tmp_name'])||$f['size']>PY137_MAX_PHOTO)fail('حداکثر حجم عکس ۱٫۵ مگابایت است.');
 $path=py137_photo_path($id,$key);
 $name=py137_store_jpeg(file_get_contents($f['tmp_name']));
 if(!$name||!update_post_meta($id,$key,$name))fail('عکس معتبر JPEG تا ۲۰۰۰ پیکسل لازم است.');
 if($path)wp_delete_file($path);
}
add_action('before_delete_post',function($id){if(get_post_type($id)===PY137_TYPE&&($path=py137_photo_path($id,'_hd137_doc')))wp_delete_file($path);});
function change($id,$me,$all,$op){
 $t=task($id);$role=$me['role'];
 if(!valid_case($id)||!allowed($me,$t,'read')||input('version')!==($t['version']??'')||closed($id))fail('گزارش تغییر کرده یا بسته شده است. صفحه را تازه کنید.');
 if($op==='assign'){
  if(!allowed($me,$t,'assign'))fail();
  $u=$all[input('owner')]??[];
  if(empty($u['active'])||!in_array($u['role'],['worker','lead'],true)||($role==='lead'&&$u['unit']!==$me['unit'])||input('unit')!==$u['unit'])fail('مسئول فعال همان واحد را انتخاب کنید.');
  $priority=input('priority');
  if(!in_array($priority,['عادی','فوری','بحرانی'],true))fail();
  $now=time();$due=$now+3600*max(1,min(720,(int)input('hours')));
  $next=['owner'=>$u['phone'],'unit'=>$u['unit'],'due'=>$due,'assigned'=>$now,'cycle'=>wp_generate_uuid4(),'version'=>wp_generate_uuid4(),'stage'=>'new','priority'=>$priority,'order'=>input('order'),'by'=>$me['name']];
  $old=py137_photo_path($id,'_hd137_doc');
  if($old&&empty($_FILES['doc']['tmp_name'])){delete_post_meta($id,'_hd137_doc');wp_delete_file($old);}
  attach137($id,'doc','_hd137_doc');
  $ok=$t?update_post_meta($id,'_hd137',wp_slash($next),$t):add_post_meta($id,'_hd137',wp_slash($next),true);
  if(!$ok)fail('ارجاع ذخیره نشد.');
  if($t){
   add_post_meta($id,'_hd137_prior',wp_slash(array_intersect_key($t,array_flip(['owner','unit','assigned','due','started','finished','stage']))+['until'=>time()]));
   if(!empty($t['due'])&&time()>$t['due'])update_post_meta($id,'_hd137_delayed',1);
  }
  py137_set_status($id,'review');
  logit($me['name'],'ارجاع به '.$u['name'].' • '.$u['unit'].' • '.$priority.' تا '.wp_date('Y/m/d H:i',$due),$id);
  plan($id,$next);return;
 }
 if($op==='check'&&$me['phone']!==''&&$me['phone']===($t['owner']??'')&&in_array($role,['lead','worker'],true)&&$me['unit']===$t['unit']&&!in_array($t['stage']??'',['back','check','done'],true)){
  if(!input('note'))fail('شرح اقدام را بنویسید.');
  attach137($id,'photo','_py137_photo');attach137($id,'after','_py137_after');
 }
 if(!advance($id,$me,$op,$t,input('note')))fail('وضعیت یا دسترسی را بررسی کنید. برای اتمام، شرح اقدام و هر دو عکس و برای اصلاح، توضیح لازم است.');
}
function dashboard137($rows,$me){
 $units=[];$points=[];$counts=['mine'=>0,'none'=>0,'new'=>0,'start'=>0,'near'=>0,'late'=>0,'check'=>0,'back'=>0,'done'=>0];
 foreach($rows as [$post,$t,$s,$name,$late]){
  $unit=$t['unit']??'بدون ارجاع';$id=$post->ID;
  foreach(tags137($t,$s,$late,$me) as $k)if(isset($counts[$k]))$counts[$k]++;
  $a=$units[$unit]??[0,0,0,0,0];$a[0]++;$a[1]+=(int)($s==='done');$a[2]+=(int)$late;
  if($s==='done'&&isset($t['finished'],$t['assigned'])){$a[3]+=$t['finished']-$t['assigned'];$a[4]++;}
  $units[$unit]=$a;
  $x=get_post_meta($id,'_py137_lng',true);$y=get_post_meta($id,'_py137_lat',true);
  if(is_numeric($x)&&is_numeric($y))$points[]=[$id,(float)$x,(float)$y,$late];
 }
 echo '<div class="filters"><button type=button data-f="">همه</button>';
 foreach(['mine'=>'ارجاع‌های من','none'=>'بدون ارجاع','new'=>'دیده‌نشده','start'=>'در اجرا','near'=>'نزدیک مهلت','late'=>'معوق','check'=>'منتظر تأیید','back'=>'بازگشتی','done'=>'رفع شده'] as $k=>$v)echo '<button type=button data-f="'.$k.'">'.$v.' · '.$counts[$k].'</button>';
 echo '</div>';
 if(!in_array($me['role'],['manager','dispatch','mayor','audit'],true))return;
 uasort($units,function($a,$b){return $b[1]/$b[0]<=>$a[1]/$a[0];});
 echo '<details><summary>عملکرد واحدها و پراکندگی مکانی</summary><div style="overflow:auto"><table><tr><th>واحد</th><th>رفع / کل</th><th>درصد رفع</th><th>دارای تأخیر</th><th>میانگین ساعت از ارجاع</th></tr>';
 foreach($units as $k=>$a)echo '<tr><td>'.esc_html($k).'</td><td>'.$a[1].' / '.$a[0].'</td><td>'.round(100*$a[1]/$a[0]).'٪</td><td>'.$a[2].'</td><td>'.($a[4]?round($a[3]/3600/$a[4],1):'—').'</td></tr>';
 echo '</table></div>';
 if($points){
  $xs=array_column($points,1);$ys=array_column($points,2);$cx=(min($xs)+max($xs))/2;$cy=(min($ys)+max($ys))/2;$scale=max(.001,(max($xs)-min($xs))/520,(max($ys)-min($ys))/240);
  echo '<p>نقشهٔ نسبی گزارش‌های مکان‌دار • شمال بالا • قرمز معوق</p><svg viewBox="0 0 600 300" style="background:#edf5f5;width:100%;border-radius:16px">';
  foreach($points as [$id,$x,$y,$late])echo '<a href="'.esc_url(linkto($id)).'"><g transform="translate('.round(300+($x-$cx)/$scale).' '.round(150-($y-$cy)/$scale).')"><circle r="8" fill="'.($late?'#ba3242':'#00796c').'"/><text y="-12" text-anchor="middle" font-size="12">'.$id.'</text></g></a>';
  echo '</svg>';
 }else echo '<p>گزارش مکان‌دار موجود نیست.</p>';
 echo '</details>';
}
function tags137($t,$s,$late,$me){
 if(in_array($s,['done','rejected'],true))return [$s];
 if(empty($t['owner']))return ['none'];
 $tags=[$t['stage']??'new'];
 if($me['phone']===$t['owner'])$tags[]='mine';
 if($late)$tags[]='late';
 elseif($t['due']-time()<=cfg()['near']*60)$tags[]='near';
 return $tags;
}

function person_form($u=[]){
 $p=$u['phone']??'';
 echo '<details><summary>'.($p?esc_html($u['name'].' • '.$u['unit'].' • '.ROLES[$u['role']].($u['active']?' فعال':' غیرفعال').(get_option('hd137_chat_'.$p)?' • بله متصل':' • بدون اتصال')):'＋ تعریف همکار').'</summary><form method="post">';
 nonce();
 if(isset($_GET['desk137']))echo '<label>رمز مدیرکل<input type=password name=reauth required autocomplete=current-password></label>';
 echo '<input type=hidden name=rev value="'.esc_attr($u['rev']??'').'"><label>نام<input required name=name value="'.esc_attr($u['name']??'').'"></label><label>موبایل<input required name=phone type=tel '.($p?'readonly':'').' value="'.esc_attr($p).'"></label><label>واحد<input required list=units name=unit value="'.esc_attr($u['unit']??'').'"></label><label>نقش<select name=role>';
 foreach(ROLES as $k=>$v)echo '<option value="'.$k.'" '.selected($k,$u['role']??'worker',false).'>'.$v.'</option>';
 echo '</select></label><label>رمز ورود (برای حفظ رمز قبلی خالی بگذارید)<input type=password name=pass minlength=12 autocomplete=new-password></label><label><input type=checkbox name=active '.checked($u['active']??true,true,false).'> فعال</label>'.($p?'<label><input type=checkbox name=unlink> قطع اتصال بله</label><label><input type=checkbox name=invite> ارسال مجدد دعوت</label>':'<small>ورود به رمز عبور و کد پیامکی نیاز دارد. با فعال‌سازی، دعوت خودکار ارسال می‌شود.</small>').'<button name=op value=person>ذخیره دسترسی</button></form></details>';
}
function nonce(){wp_nonce_field('hd137'.session_key(),'ticket',false);}

function rank137v4($rows){
 $pending=$urgent=$overdue=$unassigned=0;$subjects=[];$reasons=[];
 foreach($rows as [$case,$job,$state,$person,$late]){
  if(!in_array($state,['done','rejected'],true)){
   $pending++;$overdue+=(int)$late;$unassigned+=(int)empty($job['owner']);
   $urgent+=(int)in_array($job['priority']??'',['فوری','بحرانی'],true);
   $topic=get_post_meta($case->ID,'_py137_category',true)?:'سایر';
   $subjects[$topic]=1+($subjects[$topic]??0);
  }
  $hits=[];
  foreach(get_post_meta($case->ID,'_py4chat') as $entry){
   if(($entry['who']??'')!=='اعتراض شهروند')continue;
   $reason=str_replace(['ي','ك','‌'],['ی','ک',' '],(string)($entry['text']??''));
   foreach(['تأخیر'=>'/تأخیر|تاخیر|طول کشید|دیر شده|منتظر|معطل/u','تکرار مشکل'=>'/دوباره|مجدد|برگشت|تکرار/u','رفع ناقص یا انجام نشدن کار'=>'/ناقص|رفع نشد|نیمه کاره|درست نشد|انجام نشد|هنوز/u','اطلاع‌رسانی'=>'/بی خبر|پاسخ نداد|جواب نداد|اطلاع رسانی/u'] as $label=>$pattern){
    if(preg_match($pattern,$reason))$hits[$label]=true;
   }
   $hits['اعتراض']=true;
  }
  if($hits){
   unset($hits['اعتراض']);if(!$hits)$hits['سایر']=true;
   foreach(array_keys($hits) as $label)$reasons[$label]=1+($reasons[$label]??0);
  }
 }
 arsort($subjects);arsort($reasons);
 echo '<h2>خلاصه مدیریتی</h2><p>از '.count($rows).' پرونده، '.$pending.' مورد باز است. از میان پرونده‌های باز، '.$overdue.' مورد معوق، '.$urgent.' مورد فوری یا بحرانی و '.$unassigned.' مورد بدون ارجاع است.</p>';
 if($subjects)echo '<p>موضوع‌های پرتکرار پرونده‌های باز</p><ol>';
 foreach(array_slice($subjects,0,3,true) as $topic=>$total)echo '<li>'.esc_html($topic).' · '.$total.'</li>';
 if($subjects)echo '</ol>';
 if($reasons){
  echo '<h3>موضوع اعتراض‌ها</h3><p>بر پایه واژه‌های متن اعتراض. هر پرونده می‌تواند چند موضوع داشته باشد.</p><ul>';
  foreach($reasons as $label=>$total)echo '<li>'.esc_html($label).' · '.$total.'</li>';
  echo '</ul>';
 }
 $units=[];$cells=[];$why=[];$missing=0;
 foreach($rows as [$post,$t,$s,$name,$late]){
  $id=$post->ID;$unit=$t['unit']??'بدون ارجاع';
  $u=$units[$unit]??['total'=>0,'closed'=>0,'late'=>0,'hours'=>0,'timed'=>0,'stars'=>0,'votes'=>0,'returns'=>0];
  $u['total']++;$u['closed']+=(int)($s==='done');$u['late']+=(int)($late||get_post_meta($id,'_hd137_delayed',true)||(!empty($t['finished'])&&!empty($t['due'])&&$t['finished']>$t['due']));
  if($s==='done'&&isset($t['assigned'],$t['finished'])){$u['hours']+=max(0,$t['finished']-$t['assigned'])/3600;$u['timed']++;}
  $stars=(int)get_post_meta($id,'_py4stars',true);
  if($stars){$u['stars']+=$stars;$u['votes']++;}
  $appeal=($t['vote']??'')==='بررسی مجدد';
  if($appeal||($stars&&$stars<=2)){
    $k=get_post_meta($id,'_py137_category',true);$why[$k]=($why[$k]??0)+1;
  }
  $u['returns']+=(int)$appeal;$units[$unit]=$u;
  $x=get_post_meta($id,'_py137_lng',true);$y=get_post_meta($id,'_py137_lat',true);
  if(!is_numeric($x)||!is_numeric($y)){$missing++;continue;}
  $x=round($x,3);$y=round($y,3);$key=$x.','.$y;
  if(!isset($cells[$key]))$cells[$key]=[$x,$y,0];$cells[$key][2]++;
 }
 foreach($units as &$u){
  $score=50*$u['closed']/$u['total']+20*(1-$u['late']/$u['total']);
  $weight=70;
  if($u['votes']){$score+=20*$u['stars']/(5*$u['votes']);$weight+=20;}
  if($u['timed']){$score+=10/(1+$u['hours']/$u['timed']/48);$weight+=10;}
  $u['score']=round(100*$score/$weight,1);
 }
 unset($u);
 uasort($units,function($a,$b){return $b['score']<=>$a['score'];});
 echo '<style>@media print{body>*:not(#stats):not(header){display:none!important}#stats{display:block!important}#stats button,#stats a{display:none!important}tr,svg{break-inside:avoid}}#stats td,#stats th{padding:9px}#stats svg{max-height:350px}</style>';
 echo '<h2>شهرداری بشرویه • گزارش عملکرد ۱۳۷</h2><p>'.wp_date('Y/m/d H:i').' · پرونده‌های قابل دسترسی بر اساس آخرین ارجاع</p><div style="overflow:auto"><table><tr><th>واحد</th><th>رفع / کل</th><th>دارای تأخیر</th><th>میانگین ساعت</th><th>رضایت از ۵ (تعداد)</th><th>امتیاز</th></tr>';
 foreach($units as $k=>$u)echo '<tr><td>'.esc_html($k).'</td><td>'.$u['closed'].' / '.$u['total'].'</td><td>'.$u['late'].'</td><td>'.($u['timed']?round($u['hours']/$u['timed'],1):'—').'</td><td>'.($u['votes']?round($u['stars']/$u['votes'],1).' ('.$u['votes'].')':'—').'</td><td>'.($k==='بدون ارجاع'?'—':$u['score']).'</td></tr>';
 echo '</table></div><small>رفع ۵۰، نبود تأخیر ۲۰، رضایت ۲۰ و سرعت ۱۰ درصد. مؤلفه بدون داده از وزن کل حذف می‌شود. در نمونه‌های کوچک تعداد رأی را در نظر بگیرید.</small>';
 arsort($why);echo '<h3>اعتراض یا امتیاز ۱ و ۲ به تفکیک موضوع</h3>';
 if(!$why)echo '<p>موردی ثبت نشده است.</p>';
 foreach($why as $cat=>$n)echo '<span style="display:inline-block;background:#ffecd5;padding:10px;border-radius:12px">'.esc_html($cat).' · '.$n.'</span> ';
 echo '<h3>تراکم گزارش‌ها • شمال بالا</h3><p>هر خانه حدود ۱۰۰ متر است. اعداد تعداد گزارش‌ها هستند. بدون موقعیت: '.$missing.'</p>';
 if(!$cells)return;
 $xs=array_column($cells,0);$ys=array_column($cells,1);$scale=max(.001,(max($xs)-min($xs))/540,(max($ys)-min($ys))/255);
 echo '<svg viewBox="0 0 600 320" style="background:#eff6f6;width:100%;border-radius:16px"><defs><pattern id="grid4" width="30" height="30" patternUnits="userSpaceOnUse"><path d="M30 0H0V30" stroke="#d3e2e2" fill="none"/></pattern></defs><rect width="600" height="320" fill="url(#grid4)"/>';
 foreach($cells as [$x,$y,$n]){
  $cx=round(300+($x-(max($xs)+min($xs))/2)/$scale);$cy=round(160-($y-(max($ys)+min($ys))/2)/$scale);
  echo '<g transform="translate('.$cx.' '.$cy.')"><title>'.$y.' , '.$x.'</title><circle r="'.min(28,9+3*$n).'" fill="'.($n>=4?'#b93238':($n>=2?'#b85c11':'#00796c')).'" opacity=".88"/><text text-anchor="middle" fill="white" y="5">'.$n.'</text></g>';
 }
 echo '</svg>';
}
function performance($stats,$rows=[]){
 echo '<section id="stats">';rank137v4($rows);echo '<h2>عملکرد بر اساس آخرین ارجاع</h2><table><tr><th>همکار</th><th>کل</th><th>رفع</th><th>معوق</th></tr>';
 foreach($stats as $row)echo '<tr><td>'.implode('</td><td>',array_map('esc_html',$row)).'</td></tr>';
 echo '</table><button onclick="print()">چاپ / ذخیره PDF</button> <a href="?desk137=1&amp;excel=1">اکسل</a></section>';
}
function excel($stats){
 header('Content-Type: application/xml; charset=utf-8');
 header('Content-Disposition: attachment; filename="137.xml"');
 echo '<?xml version="1.0" encoding="UTF-8"?><?mso-application progid="Excel.Sheet"?><Workbook xmlns="urn:schemas-microsoft-com:office:spreadsheet" xmlns:ss="urn:schemas-microsoft-com:office:spreadsheet"><Worksheet ss:Name="137"><Table>';
 array_unshift($stats,['همکار','کل','رفع','معوق']);
 foreach($stats as $row){
 echo '<Row>';
 foreach($row as $v)echo '<Cell><Data ss:Type="'.(is_int($v)?'Number':'String').'">'.htmlspecialchars((string)$v,ENT_XML1,'UTF-8').'</Data></Cell>';
 echo '</Row>';
 }
 echo '</Table></Worksheet></Workbook>';exit;
}
add_action('wp_head',function(){?>
<script>(()=>{const q=new URLSearchParams(location.search),h=new URLSearchParams(location.hash.slice(1));
function route(){if([q.get('tgWebAppStartParam'),q.get('startapp'),q.get('etWebAppStartParam'),h.get('tgWebAppStartParam'),h.get('etWebAppStartParam'),window.Eitaa?.WebApp?.initDataUnsafe?.start_param].includes('desk137'))location.replace(<?=wp_json_encode(url())?>)}
route();window.addEventListener('load',route,{once:true});})();</script>
<?php },1);
add_action('init',function(){
 if(!isset($_GET['desk137'])||is_admin())return;
 if(!defined('DONOTCACHEPAGE'))define('DONOTCACHEPAGE',true);
 nocache_headers();send_frame_options_header();
 header('Referrer-Policy: no-referrer');
 header('X-Robots-Tag: noindex');
 if(!is_ssl()||!function_exists('py137_set_status'))fail('اتصال امن و افزونه اصلی ۱۳۷ لازم است.');
 if(isset($_GET['vote']))feedback();
 $all=people();
 if(isset($_GET['native137'])||isset($_GET['open137']))native137($all);
 $me=deskUser137($all);
 if(!$me&&isset($_GET['pulse']))wp_send_json(['expired'=>true],401);
 if(!$me&&strpos($_SERVER['HTTP_USER_AGENT']??'','PayamYarDesk')!==false){
  header('Content-Type: text/html; charset=utf-8');
  echo '<!doctype html><html dir="rtl" lang="fa"><meta name="viewport" content="width=device-width, initial-scale=1"><title>ورود مجدد</title><p id="deskExpired">نشست پایان یافته است. برای ورود دوباره به صفحه ورود پیام‌یار برگردید.</p></html>';exit;
 }
 if(!$me&&(isset($_GET['image'])||isset($_GET['excel'])))fail('ابتدا وارد کارتابل شوید.');
 $op=input('op');$msg='';
 if($_SERVER['REQUEST_METHOD']==='POST'){
  if(!wp_verify_nonce(input('ticket'),'hd137'.session_key()))fail('صفحه را تازه کنید.');
  if(!$me)$msg=login($all);
  else{
   if($op==='exit')deskLogout137();
   elseif(in_array($op,['revoke137','lock137','unlock137'],true))securityAction137($me,$op,$all);
   elseif($op==='config'&&$me['role']==='manager')save_config();
   elseif($op==='person'&&$me['role']==='manager'){if(py137_limited('admin'.$me['phone'],6,300)||!strong_check($me,wp_unslash($_POST['reauth']??'')))fail('رمز مدیرکل لازم است');save_person($all,$me['name']);}
   elseif(in_array($op,['rules','roster'],true))setup137($all,$me);
   elseif($op==='respond'){
    $id=absint(input('report'));$t=task($id);
    if(!valid_case($id)||!allowed($me,$t,'read')||$me['role']==='audit'||!input('response')||input('version')!==($t['version']??''))fail();
    add_post_meta($id,'_py4chat',wp_slash(['who'=>'شهرداری','text'=>mb_substr(input('response'),0,600),'at'=>time()]));
    logit($me['name'],'ارسال پاسخ به شهروند',$id);
   }
   else change(absint(input('report')),$me,$all,$op);
   if($op==='seen'&&input('async')){
    $seenTask=task(absint(input('report')));
    if(($seenTask['owner']??'')!==$me['phone'])fail();
    wp_send_json(['version'=>$seenTask['version']]);
   }
   home();
  }
 }
 $stats=[];$rows=[];$late=0;
 if($me){
  if(isset($_GET['image'])){
   $id=absint($_GET['image']);
   if(get_post_type($id)!==PY137_TYPE||get_post_status($id)!=='private'||!allowed($me,task($id),'read'))fail();
   $path=py137_photo_path($id,isset($_GET['doc'])?'_hd137_doc':(isset($_GET['after'])?'_py137_after':'_py137_photo'));
   if(!$path)fail();
   py137_print_jpeg($path);exit;
  }
  foreach(get_posts(['post_type'=>PY137_TYPE,'post_status'=>'private','numberposts'=>-1]) as $post){
   $id=$post->ID;$t=task($id);
   if(!allowed($me,$t,'read'))continue;
   $s=get_post_meta($id,'_py137_status',true)?:'new';
   $owner=$t['owner']??'';
   $name=$all[$owner]['name']??'بدون ارجاع';
   $over=!empty($t['due'])&&$t['due']<time()&&!in_array($s,['done','rejected'],true);
   $late+=(int)$over;
   $stats[$owner]=$stats[$owner]??[$name,0,0,0];
   $stats[$owner][1]++;$stats[$owner][2]+=(int)($s==='done');$stats[$owner][3]+=(int)$over;
   $rows[]=[$post,$t,$s,$name,$over];
  }
  $rank=function($r){return in_array($r[2],['done','rejected'],true)?-1:($r[4]?5:0)+(['بحرانی'=>4,'فوری'=>3][$r[1]['priority']??'']??0)+(($r[1]['stage']??'')==='back'?2:0);};
  usort($rows,function($a,$b)use($rank){return $rank($b)<=>$rank($a)?:$b[0]->ID<=>$a[0]->ID;});
  if(isset($_GET['excel']))excel($stats);
  $stamp=md5(serialize($stats).serialize(array_map(function($r){return [$r[0]->ID,$r[1]['version']??'',$r[2]];},$rows)));
  if(isset($_GET['pulse'])){
   $unread=[];
   foreach($rows as [$post,$t,$s])if(!in_array($s,['done','rejected'],true)&&(($me['phone']!==''&&($t['owner']??'')===$me['phone']&&empty($t['seen']))||(in_array($me['role'],['manager','dispatch','mayor'],true)&&(!$t||in_array($t['stage']??'',['check','back'],true)))))$unread[]=$post->ID.($t['version']??'');
   wp_send_json(['stamp'=>$stamp,'unread'=>count($unread),'inbox'=>md5(implode('|',$unread))]);
  }
 }
 header('Content-Type: text/html; charset=utf-8');
 ?><!doctype html><html lang="fa" dir="rtl"><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>کارتابل ۱۳۷ بشرویه</title>
 <link rel="stylesheet" href="<?=esc_url(plugins_url('desk.css',__FILE__))?>?v=200"><style>nav{flex-wrap:wrap}#security{overflow-wrap:anywhere}.filters{display:flex;flex-wrap:wrap;gap:7px;margin:12px 0}.filters button{background:#e2eeef;color:#114459;padding:8px 13px}.filters .chosen{background:#006455;color:white}.meta{background:#edf5ff;border-radius:12px;padding:12px;color:#114469}.card details{background:#f4f8fa;padding:12px}summary{cursor:pointer}form input{max-width:100%}details.card{scroll-margin:20px}button[hidden]{display:none!important}</style>
<header><svg viewBox="0 0 530 180" preserveAspectRatio="xMinYMax meet" aria-hidden="true">
<defs><linearGradient id="sun" x2="0" y2="1"><stop stop-color="#ffe4a3"/><stop offset="1" stop-color="#f6a452"/></linearGradient>
<g id="tree"><path d="M0 0Q-16 -2 0 -65Q16 -2 0 0" fill="#072f43"/><path d="M0 -43V10" stroke="#1b6666" stroke-width="2"/></g>
<g id="tower"><path fill="#f3c585" d="M0 0H30V86H0Z"/><path fill="#b46f4e" d="M22 0H30V86H22Z"/><path stroke="#633f3d" stroke-width="3" d="M5 6V30M11 6V30M17 6V30M26 6V30"/><path stroke="#ffdea1" stroke-width="4" d="M-3 1H33M-2 34H32"/></g></defs>
<circle cx="185" cy="87" r="68" fill="#ffe5ae" opacity=".09"/><circle cx="185" cy="87" r="51" fill="url(#sun)"/>
<path stroke="#bfe6da" fill="none" stroke-width="2" d="M270 41q7 -2 12 5q3 -7 12 -7M293 30q5 -2 9 3q2 -5 9 -5M82 34q5 -2 9 3q2 -5 9 -5"/>
<path fill="#3c9794" d="M0 78L68 99L124 77L220 119L316 76L397 114L499 167L0 180Z"/>
<path fill="#135769" d="M0 103L78 78L200 128L270 90L380 140L524 180H0Z"/>
<use href="#tower" x="85" y="46"/><use href="#tower" x="235" y="70"/>
<path fill="#dc9160" d="M10 158V116H75V97H131V125H202V102H280V120H349V171Z"/>
<path fill="#ffd699" d="M29 163V131H92V117H130Q128 94 166 75Q205 94 202 117H228V134H298V163Z"/>
<path fill="#cc8054" d="M166 75Q187 96 181 117H202Q203 94 166 75M181 117H228V166H181Z"/>
<path fill="#744638" d="M147 166V139Q147 126 163 120Q179 126 179 139V166M108 153V133Q116 119 124 133V153M244 159V145Q252 131 260 145V159"/>
<path fill="#0f4554" d="M0 128Q187 183 309 140Q366 120 525 180H0"/>
<use href="#tree" x="49" y="151"/><use href="#tree" x="65" y="163"/><use href="#tree" x="314" y="149"/><use href="#tree" x="333" y="141"/>
<path fill="#082f42" d="M0 140Q110 183 284 154Q379 137 467 180H0Z"/></svg>
<small>شهرداری بشرویه</small><h1>کارتابل ۱۳۷</h1><div><?=esc_html($me?$me['name'].' · '.ROLES[$me['role']]:'ورود همکاران')?></div></header>
 <?php if(!$me){ ?>
 <section style="max-width:460px;margin:16px auto">
 <?php $pending=get_transient('otp_'.session_key());$step=is_array($pending)&&($pending['exp']??0)>time(); ?>
 <h2 style="font-size:18px"><?=$step?'۲ از ۲ · تأیید شماره همراه':'۱ از ۲ · ورود همکاران مجاز'?></h2>
 <?php if($msg!=='')echo '<p role="alert" style="color:#992c21">'.esc_html($msg).'</p>'; ?>
 <form method="post"><?php nonce();if($step){ ?>
 <p>کد ۶ رقمی به شماره پایان‌یافته به <?=esc_html(substr($pending['p'],-4))?> ارسال شد. کد تا ۳ دقیقه پس از ارسال معتبر است.</p>
 <label>کد پیامکی<input type="text" name="otp" dir="ltr" inputmode="numeric" autocomplete="one-time-code" minlength="6" maxlength="6" required autofocus></label>
 <button name="op" value="verify_sms">تأیید و ورود</button>
 <button type="submit" formnovalidate name="op" value="restart" style="background:#e2eeef;color:#114459">بازگشت و درخواست کد جدید</button>
 <?php }else{ ?>
 <p>فقط همکارانی که شماره آن‌ها از قبل فعال شده است می‌توانند وارد شوند.</p>
 <label>شماره همراه<input type="tel" dir="ltr" name="phone" required maxlength="20" inputmode="tel" autocomplete="username"></label>
 <label>رمز عبور<input type="password" dir="ltr" name="pass" autocomplete="current-password" required></label>
 <button type="submit" name="op" value="request_sms">دریافت کد پیامکی</button>
 <small>اگر رمز ندارید یا آن را فراموش کرده‌اید، با مدیر سامانه تماس بگیرید.</small>
 <?php } ?></form></section>
 <?php }else{
 echo '<form method=post>';nonce();echo '<button name=op value=exit>خروج</button></form>';
$done=count(array_filter($rows,function($r){return $r[2]==='done';}));
 $open=count(array_filter($rows,function($r){return !in_array($r[2],['done','rejected'],true);}));
 echo '<main>';
 foreach([['کل گزارش‌ها',count($rows),'','M5 4h14v16H5z M9 9h6M9 14h6'],['در دست اقدام',$open,'amber','M5 3h14M5 21h14M7 3v5l10 8v5M17 3v5L7 16v5'],['رفع‌شده',$done,'mint','M21 12a9 9 0 1 1-9-9 9 9 0 0 1 9 9M8 12l3 3 5-6'],['مهلت گذشته',$late,'red','M21 12a9 9 0 1 1-9-9 9 9 0 0 1 9 9M12 7v5l3 2']] as [$title,$num,$color,$path])
 echo '<div class="tile"><i class="'.$color.'"><svg viewBox="0 0 24 24"><path d="'.$path.'"/></svg></i><div>'.$title.'<b>'.$num.'</b></div></div>';
 echo '</main><nav><button data-tab="reports" class="on">گزارش‌ها</button>';
 if($me['role']==='manager')echo '<button data-tab="team">همکاران</button>';
 echo '<button data-tab="stats">عملکرد</button>';
 if($me['role']==='manager')echo '<button data-tab="history">تاریخچه</button>';
 echo '<button data-tab="security">امنیت و دستگاه‌ها</button></nav>';
 securityPanel137($me,$all);
 if($me['role']==='manager'){
 echo '<section id="team"><h2>مدیریت همکاران · '.count($all).' نفر</h2><p>برای ورود، شماره فعال و رمز لازم است. اتصال بله فقط برای اطلاع‌رسانی است.</p>';
 echo '<label>جست‌وجوی همکار بر اساس نام، شماره، واحد یا نقش<input type=search oninput="const norm=s=>s.replace(/[۰-۹]/g,c=>c.charCodeAt(0)-1776).replace(/\\s/g,&quot;&quot;);document.querySelectorAll(&quot;#hdPeople details&quot;).forEach(d=>d.hidden=!norm(d.querySelector(&quot;summary&quot;).textContent+d.querySelector(&quot;input[name=phone]&quot;).value).includes(norm(this.value)))"></label>';
 person_form();roster137($all);settings_form();echo '<div id="hdPeople">';foreach($all as $u)person_form($u);echo '</div>';
 echo '</section><section id="history"><h2>۵۰۰ اقدام اخیر</h2>'.implode('<hr>',array_map('esc_html',get_option('hd137_log',[]))).'</section>';
 }
 performance($stats,$rows);
 ?><a id="fresh" hidden href="?desk137=1">اعلان تازه • برای نمایش تغییرات بزنید</a>
 <script>
 setInterval(async()=>{if(document.hidden)return;
 try{const r=await fetch('?desk137=1&pulse=1',{cache:'no-store'});if(r.status===401){location.replace('?desk137=1');return;}if((await r.json()).stamp!=='<?=$stamp?>'){document.getElementById('fresh').hidden=false;document.title='● تغییر تازه در ۱۳۷'}}catch(e){}},45000);
 document.addEventListener('change',async e=>{
 const el=e.target,f=el.files?.[0];if(!f||el.type!=='file'||el.name==='sheet')return;
 const b=el.form.querySelector('button');b.disabled=true;
 try{const im=await createImageBitmap(f),c=document.createElement('canvas'),s=Math.min(1,1450/Math.max(im.width,im.height));
 c.width=im.width*s;c.height=im.height*s;c.getContext('2d').drawImage(im,0,0,c.width,c.height);im.close();
 const blob=await new Promise(ok=>c.toBlob(ok,'image/jpeg',.78)),dt=new DataTransfer();
 if(blob){dt.items.add(new File([blob],'137.jpg',{type:'image/jpeg'}));el.files=dt.files}
 }catch(e){}finally{b.disabled=false}
 });
 </script><?php
 echo '<div id="reports"><div class="bar"><h2>گزارش‌های شهر</h2><a href="?desk137=1">تازه‌سازی</a><input type="search" id="search" aria-label="جست‌وجو" placeholder="جست‌وجوی کد، محل یا همکار"></div>';dashboard137($rows,$me);
 foreach($rows as [$post,$t,$s,$name,$over]){
 $id=$post->ID;
 echo '<details class="card" id="case-'.$id.'" data-tags="'.esc_attr(implode(' ',tags137($t,$s,$over,$me))).'"><summary><span>'.esc_html($post->post_title).'<small>کد '.$id.' · '.esc_html($name).' · '.esc_html(get_the_date('Y/m/d',$post)).'</small></span><b class="tag '.($over?'red':esc_attr($s)).'">'.esc_html($over?'مهلت گذشته':(in_array($s,['done','rejected'],true)?PY137_STATUSES[$s]:(STAGES[$t['stage']??'']??'بدون ارجاع'))).'</b></summary>';
 if(isset($t['due']))echo 'مهلت '.wp_date('Y/m/d H:i',$t['due']);
 echo '<p>'.nl2br(esc_html(preg_replace('/^(نام|تماس):[^\n]*\n/m','',$post->post_content))).'</p>';
 foreach(['photo'=>'قبل','after'=>'بعد'] as $key=>$label)if(py137_photo_path($id,'_py137_'.$key))echo '<img loading=lazy alt="'.$label.'" src="?desk137=1&amp;image='.$id.($key==='after'?'&amp;after=1':'').'">';
 $stage=$t['stage']??'new';$owner=$me['phone']!==''&&$me['phone']===($t['owner']??'')&&in_array($me['role'],['lead','worker'],true)&&$me['unit']===$t['unit'];
 if(!empty($t['owner'])){
  echo '<p class="meta">'.esc_html(implode(' · ',[$t['unit'],$t['priority']??'عادی',STAGES[$stage]??'',($t['by']??''),!empty($t['seen'])?'مشاهده '.wp_date('Y/m/d H:i',$t['seen']):'', $t['vote']??''])).'</p><p>'.esc_html($t['order']??'').'</p>';
  if(py137_photo_path($id,'_hd137_doc'))echo '<a href="?desk137=1&amp;image='.$id.'&amp;doc=1">پیوست دستور</a>';
 }
 $form=function()use($id,$t){
  echo '<form method=post enctype="multipart/form-data">';nonce();
  echo '<input type=hidden name=report value="'.$id.'"><input type=hidden name=version value="'.esc_attr($t['version']??'').'">';
 };
 echo '<details><summary>گفت‌وگو با شهروند · '.count(get_post_meta($id,'_py4chat')).' پیام</summary>';
 foreach(get_post_meta($id,'_py4chat') as $line)echo '<p>'.esc_html($line['who'].' · '.wp_date('m/d H:i',$line['at']).' — '.$line['text']).'</p>';
 if($me['role']!=='audit'){
  $form();
  $topic=trim((string)get_post_meta($id,'_py137_category',true));
  $reply='شهروند گرامی، از ثبت گزارش '.($topic!==''?'«'.$topic.'» ':'').'با کد ۱۳۷-'.$id.' سپاسگزاریم. ';
  if($s==='done')$reply.='وضعیت پرونده رفع‌شده ثبت شده است. اگر مشکل باقی است، از بخش پیگیری گزارش درخواست بررسی مجدد بدهید.';
  elseif($s==='rejected')$reply.='پرونده پذیرفته نشده است. برای دریافت توضیح بیشتر، در همین گفت‌وگو پیام بگذارید.';
  elseif($s==='review')$reply.='گزارش شما در دست بررسی است. اگر اطلاعات تکمیلی دارید، در همین گفت‌وگو بنویسید.';
  else $reply.='گزارش شما دریافت شد. مراحل رسیدگی را از بخش گزارش‌های من دنبال کنید.';
  echo '<label>پاسخ قابل مشاهده برای شهروند<textarea required name=response maxlength=600 rows=3></textarea></label><button type=button data-draft="'.esc_attr($reply).'" onclick="const field=this.form.elements.namedItem(&quot;response&quot;);if(!field.value)field.value=this.dataset.draft;field.focus()">پیشنهاد متن برای کادر خالی</button><button name=op value=respond>ثبت پاسخ</button></form>';
 }
 echo '</details>';
 if(!in_array($s,['done','rejected'],true)){
  if(allowed($me,$t,'assign')){
   $groups=[];
   foreach($all as $u)if($u['active']&&in_array($u['role'],['worker','lead'],true)&&($me['role']!=='lead'||$me['unit']===$u['unit']))$groups[$u['unit']][]=$u;
   if(!$groups)echo '<p>ابتدا مدیرکل باید در همکاران، نیروی اجرایی یا مسئول واحد فعال تعریف کند.</p>';
   else{
    echo '<details><summary>ارجاع گزارش</summary>';$form();
    echo '<label>واحد<select required name=unit><option value="">انتخاب واحد</option>';
    foreach($groups as $g=>$us)echo '<option>'.esc_html($g).'</option>';
    echo '</select></label><label>مسئول<select required name=owner><option value="">انتخاب همکار</option>';
    foreach($groups as $g=>$us)foreach($us as $u)echo '<option disabled hidden data-unit="'.esc_attr($g).'" value="'.esc_attr($u['phone']).'">'.esc_html($u['name']).'</option>';
    echo '</select></label><label>اولویت<select name=priority><option>عادی</option><option>فوری</option><option>بحرانی</option></select></label><label>مهلت (ساعت)<input type=number min=1 max=720 name=hours required value=48></label><label>دستور مدیر<input name=order maxlength=400></label><label>پیوست تصویری<input type=file name=doc accept="image/jpeg"></label><button name=op value=assign>ثبت و اطلاع‌رسانی</button></form></details>';
   }
  }
  if($owner&&!in_array($stage,['check','back'],true)){
   $form();
   if(empty($t['seen']))echo '<button name=op value=seen hidden>مشاهده</button>';
   if(!in_array($stage,['ack','start'],true))echo '<button name=op value=ack>دریافت کردم</button>';
   if($stage!=='start')echo '<button name=op value=start>شروع عملیات</button>';
   echo '<button name=op value=back>درخواست ارجاع مجدد</button></form>';
   $form();
   foreach(['photo'=>'قبل','after'=>'بعد'] as $key=>$label)if($key==='after'||!py137_photo_path($id,'_py137_photo'))echo '<label>عکس '.$label.'<input type=file name="'.$key.'" accept="image/jpeg" '.(py137_photo_path($id,'_py137_'.$key)?'':'required').'></label>';
   echo '<label>شرح اقدام<input required name=note maxlength=400></label><button name=op value=check>ارسال برای تأیید مدیر</button></form>';
  }
  if($stage==='check'&&in_array($me['role'],['manager','dispatch','mayor'],true)){
   $form();echo '<label>پاسخ به شهروند (فقط با تأیید نهایی)<input name=citizen maxlength=400></label><label>توضیحات داخلی<input name=note maxlength=400></label><label>مهلت اصلاح (ساعت)<input type=number name=hours value=24 min=1 max=720></label><button name=op value=done>تأیید نهایی</button><button name=op value=fix>بازگشت برای اصلاح</button></form>';
  }
 }

 echo '<p>'.implode('<br>',array_map('esc_html',get_post_meta($id,'_hd137_history'))).'</p></details>';
 }
 echo '<p id="empty" hidden>گزارشی پیدا نشد.</p></div>';
 ?>
 <script>
 const buttons=[...document.querySelectorAll('nav button')];
 function showTab(){
 let key=buttons.find(b=>b.dataset.tab===location.hash.slice(1))?.dataset.tab||'reports';
 buttons.forEach(b=>{const on=b.dataset.tab===key;b.classList.toggle('on',on);b.setAttribute('aria-pressed',String(on));document.getElementById(b.dataset.tab).hidden=!on});
 }
 buttons.forEach(b=>b.onclick=()=>{window.history.replaceState(null,'','#'+b.dataset.tab);showTab()});
 showTab();
 const norm=t=>t.trim().replace(/[۰-۹]/g,c=>'۰۱۲۳۴۵۶۷۸۹'.indexOf(c)).replace(/ي/g,'ی').replace(/ك/g,'ک');
 const search=document.getElementById('search');
 search.oninput=()=>{let n=0;document.querySelectorAll('.card').forEach(el=>{el.hidden=(filter&&!el.dataset.tags.split(' ').includes(filter))||!norm(el.querySelector('summary').textContent).includes(norm(search.value));if(!el.hidden)n++});document.getElementById('empty').hidden=n>0};
 let filter='';
 document.querySelectorAll('[data-f]').forEach(b=>b.onclick=()=>{
  filter=b.dataset.f;document.querySelectorAll('[data-f]').forEach(a=>a.classList.toggle('chosen',a===b));search.oninput();
 });
 document.querySelectorAll('select[name=unit]').forEach(u=>{
  const owner=u.form.elements.owner;
  u.onchange=()=>{owner.value='';owner.querySelectorAll('[data-unit]').forEach(o=>o.disabled=o.hidden=o.dataset.unit!==u.value)};
  u.onchange();
 });
 document.querySelectorAll('.card').forEach(card=>{
  card.addEventListener('toggle',async()=>{
   const btn=card.querySelector('[value=seen]');
   if(!card.open||!btn||btn.disabled||document.hidden)return;
   btn.disabled=true;
   const body=new FormData(btn.form);body.set('op','seen');body.set('async','1');
   try{
    const r=await fetch('?desk137=1',{method:'POST',body,cache:'no-store'});
    const result=await r.json();if(!result.version)throw Error();
    card.querySelectorAll('[name=version]').forEach(i=>i.value=result.version);
    card.querySelector('.meta').textContent=card.querySelector('.meta').textContent.replace('مشاهده نشده','مشاهده شد');
    btn.remove();
   }catch(e){btn.disabled=false;btn.hidden=false;btn.textContent='ثبت مشاهده';}
  });
 });
 const focusId=new URLSearchParams(location.search).get('case');
 const target=document.getElementById('case-'+focusId);
 if(target){target.open=true;target.scrollIntoView();}
 search.oninput();
 </script><?php }?></html><?php exit;
},20);
