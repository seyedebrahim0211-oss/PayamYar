<?php
/**
 * Plugin Name: کارتابل و دسترسی ۱۳۷
 * Version: 1.0.0
 * Requires PHP: 7.4
 */
namespace HonarDesk137;
defined('ABSPATH') || exit;
const ROLES=['worker'=>'نیروی اجرایی','lead'=>'مسئول واحد','dispatch'=>'مسئول ۱۳۷','audit'=>'ناظر','mayor'=>'شهردار','manager'=>'مدیرکل ۱۳۷'];
function url(){return home_url('/?desk137=1','https');}
function people(){return get_option('hd137_people',[]);}
function input($k){return sanitize_text_field(wp_unslash($_POST[$k]??''));}
function logit($actor,$what,$id=0){
 $line=wp_date('Y/m/d H:i').' · '.$actor.' · '.$what;
 if($id)add_post_meta($id,'_hd137_history',wp_slash($line));
 update_option('hd137_log',array_slice(array_merge([$line.($id?" #$id":'')],get_option('hd137_log',[])),0,500),false);
}
function home(){wp_safe_redirect(url(),303);exit;}
function fail($s='دسترسی ندارید'){wp_die(esc_html($s),'۱۳۷',['response'=>403,'back_link'=>true]);}
function allowed($me,$task,$op){
 $role=$me['role'];
 if(empty($me['active']))return false;
 if(in_array($role,['manager','dispatch'],true))return true;
 if(in_array($role,['mayor','audit'],true))return $op==='read';
 if($role==='lead')return !empty($task['unit'])&&$me['unit']===$task['unit'];
 return $role==='worker'&&$op!=='assign'&&($task['owner']??'')===$me['phone'];
}
function task($id){return (array)get_post_meta($id,'_hd137',true);}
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
  say($chat,'برای ورود همکاران ۱۳۷ شماره خودتان را تأیید کنید.', ['reply_markup'=>wp_json_encode(['keyboard'=>[[['text'=>'تأیید شماره من','request_contact'=>true]]],'resize_keyboard'=>true,'one_time_keyboard'=>true])]);
 }elseif($c){
  $p=py137_phone($c['phone_number']??'');
  $u=people()[$p]??[];
  $key='hd137_chat_'.$p;
  if($chat===(string)($c['user_id']??'')&&!empty($u['active'])&&(get_option($key)===$chat||add_option($key,$chat,'',false))){
   logit($u['name'],'اتصال بله');
   say($chat,"دسترسی ۱۳۷ فعال است. برای دریافت کد ورود، کارتابل را باز کنید.\n".url());
  }else say($chat,'شماره تأیید نشد. با مدیر سامانه تماس بگیرید.');
 }
 return $response;
},10,3);
function notify($id,$due,$reminder=false){
 $t=task($id);
 if(($t['due']??0)!==$due||get_post_status($id)!=='private'||in_array(get_post_meta($id,'_py137_status',true),['done','rejected'],true))return;
 $u=people()[$t['owner']]??[];
 if(!$u||!allowed($u,$t,'work'))return;
 $chat=get_option('hd137_chat_'.$t['owner']);
 $msg=($reminder?'یادآوری پایان مهلت':'ارجاع تازه')." • ۱۳۷ #$id\n".wp_date('Y/m/d H:i',$due)."\n".url();
 $ok=$chat&&say($chat,$msg);
 logit('سامانه',($reminder?'یادآوری':'ارجاع').($ok?' ارسال شد':' • بله متصل نیست یا ارسال نشد'),$id);
}
add_action('hd137_due',__NAMESPACE__.'\notify',10,3);
add_action('admin_menu',function(){
 add_submenu_page('edit.php?post_type=py137_report','همکاران ۱۳۷','دسترسی و ارجاع','manage_options','hd137',function(){
 echo '<div class="wrap"><h1>مدیریت ۱۳۷</h1><a class="button button-primary" href="'.esc_url(url()).'">ورود به کارتابل و مدیریت همکاران</a></div>';
 });
});
add_action('admin_notices',function(){
 if(current_user_can('manage_options')&&in_array(get_current_screen()->id??'',['dashboard','py137_report_page_py137-settings','edit-py137_report','py137_report_page_hd137'],true))
 echo '<p><a class="button button-primary" href="'.esc_url(url()).'">۱۳۷ • همکاران و ارجاع</a></p>';
});
add_action('wp_footer',function(){
 if(is_page('dashboard'))echo '<a style="display:block;text-align:center;padding:16px;background:#075958;color:white" href="'.esc_url(url()).'">کارتابل و دسترسی ۱۳۷</a>';
});
function session_key(){return 'hd137_s_'.hash('sha256',$_COOKIE['__Host-hd137']??'');}
function login($all){
 $p=py137_phone(input('phone'));
 $u=$all[$p]??[];
 $k='hd137_code_'.$p;
 if(py137_limited('desk_ip'.($_SERVER['REMOTE_ADDR']??''),30,600)||py137_limited('desk_phone'.$p,8,600))fail('چند دقیقه دیگر تلاش کنید.');
 if(input('op')==='otp'){
  $chat=get_option('hd137_chat_'.$p);
  if(!empty($u['active'])&&$chat&&!py137_limited('send'.$p,1,60)){
   $code=(string)random_int(100000,999999);
   set_transient($k,wp_hash_password($code),180);
   say($chat,"کد ورود کارتابل ۱۳۷\n$code\nاعتبار ۳ دقیقه. در اختیار دیگران نگذارید.");
  }
  return 'اگر شماره فعال و متصل باشد، کد به بله می‌رسد. شماره و کد را وارد کنید.';
 }
 $pass=wp_unslash($_POST['pass']??'');
 $hash=get_transient($k);
 $ok=!empty($u['hash'])&&wp_check_password($pass,$u['hash']);
 if(!$ok&&$hash&&wp_check_password(py137_digits($pass),$hash))$ok=delete_transient($k);
 if(!$ok||empty($u['active']))return 'ورود انجام نشد. شماره و رمز را بررسی کنید.';
 $token=bin2hex(random_bytes(32));
 set_transient('hd137_s_'.hash('sha256',$token),[$p,$u['rev']],28800);
 setcookie('__Host-hd137',$token,['expires'=>time()+28800,'path'=>'/','secure'=>true,'httponly'=>true,'samesite'=>'Lax']);
 logit($u['name'],'ورود');
 home();
}
function save_person($all,$actor){
 $p=py137_phone(input('phone'));
 $u=$all[$p]??[];
 $pass=wp_unslash($_POST['pass']??'');
 if(!preg_match('/^09[0-9]{9}$/D',$p)||!input('name')||!input('unit')||!isset(ROLES[input('role')]))fail('شماره، نام، نقش و واحد را بررسی کنید.');
 if(($u['rev']??'')!==input('rev'))fail('شماره تکراری یا فرم قدیمی است. صفحه را تازه کنید.');
 if($pass!==''&&strlen($pass)<12)fail('رمز باید حداقل ۱۲ کاراکتر باشد.');
 $active=isset($_POST['active']);
 $all[$p]=['phone'=>$p,'active'=>$active,'name'=>input('name'),'unit'=>input('unit'),'role'=>input('role'),'hash'=>$pass!==''?wp_hash_password($pass):($u['hash']??''),'rev'=>wp_generate_uuid4()];
 if(!update_option('hd137_people',$all,false))fail('ذخیره انجام نشد.');
 delete_transient('hd137_code_'.$p);
 if(!$active||isset($_POST['unlink']))delete_option('hd137_chat_'.$p);
 logit($actor,'ذخیره دسترسی '.input('name').' • '.ROLES[input('role')].($active?' فعال':' غیرفعال'));
}
function change($id,$me,$all,$op){
 $t=task($id);
 if(get_post_type($id)!==PY137_TYPE||get_post_status($id)!=='private'||!allowed($me,$t,$op)||input('version')!==($t['version']??''))fail('دسترسی ندارید یا ارجاع تغییر کرده است.');
 if($op==='assign'){
  $u=$all[input('owner')]??[];
  if(empty($u['active'])||!in_array($u['role'],['worker','lead'],true)||($me['role']==='lead'&&$u['unit']!==$me['unit']))fail();
  $due=time()+3600*max(1,min(720,(int)input('hours')));
  $t=['owner'=>$u['phone'],'unit'=>$u['unit'],'due'=>$due,'version'=>wp_generate_uuid4()];
  if(!update_post_meta($id,'_hd137',$t))fail('ارجاع ذخیره نشد');
  py137_set_status($id,'review');
  logit($me['name'],'ارجاع به '.$u['name'].' تا '.wp_date('Y/m/d H:i',$due),$id);
  if(!wp_schedule_single_event($due,'hd137_due',[$id,$due,true]))logit('سامانه','زمان‌بندی انجام نشد',$id);
  notify($id,$due);
 }elseif($op==='work'){
  $s=input('status');
  if(!in_array($s,['review','done'],true))fail();
  foreach(['photo'=>'قبل','after'=>'بعد'] as $k=>$label){
   $f=$_FILES[$k]??[];
   if(!$f||$f['error']===UPLOAD_ERR_NO_FILE)continue;
   $key='_py137_'.$k;
   if($f['error']||!is_uploaded_file($f['tmp_name'])||$f['size']>PY137_MAX_PHOTO||get_post_meta($id,$key,true))fail('عکس معتبر نیست یا قبلاً ثبت شده است.');
   $name=py137_store_jpeg(file_get_contents($f['tmp_name']));
   if(!$name||!add_post_meta($id,$key,$name,true))fail('عکس JPEG تا ۱٫۵ مگابایت و ۲۰۰۰ پیکسل باشد.');
   logit($me['name'],'عکس '.$label,$id);
  }
  py137_set_status($id,$s);
  logit($me['name'],PY137_STATUSES[$s].' '.input('note'),$id);
 }else fail();
}
function person_form($u=[]){
 $p=$u['phone']??'';
 echo '<details><summary>'.($p?esc_html($u['name'].' • '.$u['unit'].' • '.ROLES[$u['role']].($u['active']?' فعال':' غیرفعال').(get_option('hd137_chat_'.$p)?' • بله متصل':' • بدون اتصال')):'＋ تعریف همکار').'</summary><form method="post">';
 nonce();
 echo '<input type=hidden name=rev value="'.esc_attr($u['rev']??'').'"><label>نام<input required name=name value="'.esc_attr($u['name']??'').'"></label><label>موبایل<input required name=phone type=tel '.($p?'readonly':'').' value="'.esc_attr($p).'"></label><label>واحد<input required name=unit value="'.esc_attr($u['unit']??'').'"></label><label>نقش<select name=role>';
 foreach(ROLES as $k=>$v)echo '<option value="'.$k.'" '.selected($k,$u['role']??'worker',false).'>'.$v.'</option>';
 echo '</select></label><label>رمز تازه (اختیاری)<input type=password name=pass minlength=12 autocomplete=new-password></label><label><input type=checkbox name=active '.checked($u['active']??true,true,false).'> فعال</label><label><input type=checkbox name=unlink> قطع اتصال بله</label><button name=op value=person>ذخیره دسترسی</button></form></details>';
}
function nonce(){wp_nonce_field('hd137'.session_key(),'ticket',false);}
function performance($stats){
 echo '<section><h2>عملکرد بر اساس آخرین ارجاع</h2><table><tr><th>همکار</th><th>کل</th><th>رفع</th><th>معوق</th></tr>';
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
add_action('init',function(){
 if(!isset($_GET['desk137'])||is_admin())return;
 if(!defined('DONOTCACHEPAGE'))define('DONOTCACHEPAGE',true);
 nocache_headers();send_frame_options_header();
 header('Referrer-Policy: no-referrer');
 header('X-Robots-Tag: noindex');
 if(!is_ssl()||!function_exists('py137_set_status'))fail('اتصال امن و افزونه اصلی ۱۳۷ لازم است.');
 $all=people();
 [$p,$rev]=get_transient(session_key())?:['',''];
 $me=$all[$p]??[];
 if(!$me||$me['rev']!==$rev||!$me['active'])$me=[];
 $admin=current_user_can('manage_options');
 if($admin)$me=['role'=>'manager','active'=>true,'name'=>wp_get_current_user()->display_name,'phone'=>'','unit'=>''];
 $op=input('op');$msg='';
 if($_SERVER['REQUEST_METHOD']==='POST'){
  if(!wp_verify_nonce(input('ticket'),'hd137'.session_key()))fail('صفحه را تازه کنید.');
  if(!$me)$msg=login($all);
  else{
   if($op==='exit')delete_transient(session_key());
   elseif($op==='person'&&$me['role']==='manager')save_person($all,$me['name']);
   else change(absint(input('report')),$me,$all,$op);
   home();
  }
 }
 $stats=[];$rows=[];$late=0;
 if($me){
  if(isset($_GET['image'])){
   $id=absint($_GET['image']);
   if(get_post_type($id)!==PY137_TYPE||get_post_status($id)!=='private'||!allowed($me,task($id),'read'))fail();
   $path=py137_photo_path($id,isset($_GET['after'])?'_py137_after':'_py137_photo');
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
  if(isset($_GET['excel']))excel($stats);
  $stamp=md5(serialize($stats).serialize(array_map(function($r){return [$r[0]->ID,$r[1]['version']??'',$r[2]];},$rows)));
  if(isset($_GET['pulse']))wp_send_json(['stamp'=>$stamp]);
 }
 header('Content-Type: text/html; charset=utf-8');
 ?><!doctype html><html lang="fa" dir="rtl"><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>کارتابل ۱۳۷ بشرویه</title>
 <style>*{box-sizing:border-box}body{font:15px/1.95 Tahoma,sans-serif;background:#f1f6f7;color:#193746;margin:auto;max-width:900px;padding:14px}header,section,details{padding:16px;border-radius:17px;background:white;margin:10px 0;box-shadow:0 3px 14px #1849550b}header{background:#084c55;color:white}h1,h2{font-size:19px;margin:0}summary,a{cursor:pointer;color:#00665f;font-weight:bold}form{display:flex;align-items:end;gap:12px;flex-wrap:wrap}label{flex:1 1 175px}input:not([type=checkbox]),select,button{display:block;width:100%;padding:11px;border:1px solid #bfd2d4;border-radius:10px;font:inherit;max-width:100%}button{background:#007568;color:white;width:auto;cursor:pointer}img{width:45%;max-height:230px;object-fit:contain}table{width:100%;text-align:right}td{border-top:1px solid #eee}strong{color:#ac3214}@media print{body{background:white}details,button,a,form,header{display:none}section{box-shadow:none}}</style>
 <header><h1>شهرداری بشرویه • کارتابل ۱۳۷</h1><?=esc_html($me?$me['name'].' / '.ROLES[$me['role']]:'ورود همکاران')?></header>
 <?php if(!$me){ ?>
 <section>برای ورود با کد، ابتدا در ربات بله ۱۳۷ «تأیید شماره من» را بزنید.<p><?=esc_html($msg)?></p><form method="post"><?php nonce();?><label>شماره همراه<input type=tel name=phone required value="<?=esc_attr(input('phone'))?>"></label><label>رمز یا کد بله<input type=password name=pass></label><button name=op value=login>ورود</button><button name=op value=otp>دریافت کد بله</button></form></section>
 <?php }else{
 if(!$admin){echo '<form method=post>';nonce();echo '<button name=op value=exit>خروج</button></form>';}
 if($me['role']==='manager'){
 echo '<details open><summary>مدیریت همکاران • '.count($all).' نفر</summary>شماره را ثبت کنید. همکار در گفتگوی خصوصی ربات، شروع و سپس تأیید شماره را می‌زند. گیرندگان دستی بله از تنظیمات قبلی مدیریت می‌شوند.';
 person_form();foreach($all as $u)person_form($u);
 echo '</details><details><summary>تاریخچه • ۵۰۰ اقدام اخیر</summary>'.implode('<br>',array_map('esc_html',get_option('hd137_log',[]))).'</details>';
 }
 performance($stats);
 ?><a id="fresh" hidden href="?desk137=1">اعلان تازه • برای نمایش تغییرات بزنید</a>
 <script>
 setInterval(async()=>{if(document.hidden)return;
 try{const r=await fetch('?desk137=1&pulse=1',{cache:'no-store'});if((await r.json()).stamp!=='<?=$stamp?>'){document.getElementById('fresh').hidden=false;document.title='● تغییر تازه در ۱۳۷'}}catch(e){}},90000);
 document.addEventListener('change',async e=>{
 const el=e.target,f=el.files?.[0];if(!f||el.type!=='file')return;
 const b=el.form.querySelector('button');b.disabled=true;
 try{const im=await createImageBitmap(f),c=document.createElement('canvas'),s=Math.min(1,1450/Math.max(im.width,im.height));
 c.width=im.width*s;c.height=im.height*s;c.getContext('2d').drawImage(im,0,0,c.width,c.height);im.close();
 const blob=await new Promise(ok=>c.toBlob(ok,'image/jpeg',.78)),dt=new DataTransfer();
 if(blob){dt.items.add(new File([blob],'137.jpg',{type:'image/jpeg'}));el.files=dt.files}
 }catch(e){}finally{b.disabled=false}
 });
 </script><?php
 echo '<h2>اعلان‌ها و گزارش‌ها • '.count($rows).' مورد • '.$late.' معوق</h2><a href="?desk137=1">به‌روزرسانی</a>';
 foreach($rows as [$post,$t,$s,$name,$over]){
 $id=$post->ID;
 echo '<details><summary>#'.$id.' '.esc_html($post->post_title).' • '.esc_html(PY137_STATUSES[$s]??$s).' • '.esc_html($name).($over?' <strong>مهلت گذشته</strong>':'').'</summary>';
 if(isset($t['due']))echo 'مهلت '.wp_date('Y/m/d H:i',$t['due']);
 echo '<p>'.nl2br(esc_html($post->post_content)).'</p>';
 foreach(['photo'=>'قبل','after'=>'بعد'] as $key=>$label)if(py137_photo_path($id,'_py137_'.$key))echo '<img loading=lazy alt="'.$label.'" src="?desk137=1&amp;image='.$id.($key==='after'?'&amp;after=1':'').'">';
 foreach(['assign','work'] as $action){
 if(!allowed($me,$t,$action))continue;
 echo '<form method=post enctype="multipart/form-data">';nonce();
 echo '<input type=hidden name=report value="'.$id.'"><input type=hidden name=version value="'.esc_attr($t['version']??'').'">';
 if($action==='assign'){
 echo '<label>ارجاع به<select required name=owner><option value="">انتخاب همکار</option>';
 foreach($all as $u)if($u['active']&&in_array($u['role'],['worker','lead'],true)&&($me['role']!=='lead'||$me['unit']===$u['unit']))echo '<option value="'.esc_attr($u['phone']).'">'.esc_html($u['name'].' • '.$u['unit']).'</option>';
 echo '</select></label><label>مهلت به ساعت<input type=number min=1 max=720 name=hours required value=48></label><button name=op value=assign>ارجاع</button>';
 }else{
 foreach(['photo'=>'قبل','after'=>'بعد'] as $key=>$label)if(!get_post_meta($id,'_py137_'.$key,true))echo '<label>عکس '.$label.' (JPEG)<input type=file name="'.$key.'" accept="image/jpeg"></label>';
 echo '<label>شرح اقدام<input name=note maxlength=250></label><label>وضعیت<select name=status><option value=review>در حال بررسی</option><option value=done>رفع شد</option></select></label><button name=op value=work>ثبت اقدام</button>';
 }
 echo '</form>';
 }
 echo '<p>'.implode('<br>',array_map('esc_html',get_post_meta($id,'_hd137_history'))).'</p></details>';
 }
 }?></html><?php exit;
},20);
