<?php
namespace HonarDesk137;
defined('ABSPATH') || exit;

function denied($message='ورود معتبر نیست. دوباره وارد شوید.', $code=401){
 return new \WP_Error('desk137',$message,['status'=>$code]);
}
function sessions($p){
 $out=[];$all=people();
 foreach(get_option('hd137_keys_'.$p,[]) as $id=>$key){
  $s=validSession137($key,$all);
  if(!$s||$s['p']!==$p||$s['id']!==$id)continue;
  $out[]=['phone'=>$p,'id'=>$id,'device'=>$s['os'],'last'=>(int)get_transient('idle_'.$key)];
 }
 return $out;
}
function revoke_device($p,$id){
 $key=get_option('hd137_keys_'.$p,[])[$id]??'';
 if(!$key||strpos($key,'hd137_mfa2_')!==0)return false;
 $s=get_transient($key);
 if(!$s||$s['p']!==$p||$s['id']!==$id)return false;
 delete_transient('idle_'.$key);delete_transient($key);
 $known=get_option('hd137_known_'.$p,[]);unset($known[$s['dev']]);update_option('hd137_known_'.$p,$known,false);
 securityEvent137($p,'قطع دسترسی دستگاه');return true;
}
function revoke_all($p){
 foreach(get_option('hd137_keys_'.$p,[]) as $sid=>$key)revoke_device($p,$sid);
}
function signins($p){
 $id=substr(hash_hmac('sha256',$p,wp_salt('auth')),0,20);
 $out=[];
 foreach(get_option('hd137_security',[]) as $event){
  if($id!==$event[0]||strpos($event[3],'ورود ')!==0)continue;
  $out[]=['at'=>$event[1],'ok'=>strpos($event[3],'ورود موفق')===0,'device'=>$event[2]];
 }
 return $out;
}
function strong_check($u,$password){
 return !empty($u['hash'])&&is_string($password)&&strlen($password)<=512&&wp_check_password($password,$u['hash']);
}
function mobile($req){
 if(!is_ssl()||!function_exists('py137_phone'))return denied('سرویس در دسترس نیست.',503);
 nocache_headers();
 $args=$req->get_json_params();
 if(!is_array($args))return denied('درخواست نامعتبر',400);
 $field=static function($k)use($args){return is_string($args[$k]??null)?sanitize_text_field($args[$k]):'';};
 $op=$field('op');$all=people();
 $ip=$_SERVER['REMOTE_ADDR']??'';
 if(py137_limited('desk51ip'.$ip,300,600))return denied('کمی بعد تلاش کنید.',429);
 if(method_exists($req,'get_body')&&strlen($req->get_body())>($op==='upload'?2120000:12000))return denied('درخواست بیش از حد بزرگ است.',413);
 if($op==='login'||$op==='verify'){
  $install=$field('install');
  if(!preg_match('/^[a-f0-9]{64}$/D',$install))return denied('شناسه دستگاه معتبر نیست.',400);
  $saved=$_POST;
  try{
   $_POST=wp_slash(['op'=>$op==='login'?'request_sms':'verify_sms','phone'=>$field('phone'),
    'pass'=>is_string($args['pass']??null)?$args['pass']:'','challenge'=>$field('challenge'),'otp'=>$field('otp')]);
   $result=login($all,true,['install'=>$install,'bound'=>$field('api')==='51','device'=>wp_html_excerpt($field('device'),60)?:'Android']);
   return is_array($result)?$result:denied($result);
  }finally{$_POST=$saved;}
 }
 $token=$req->get_header('x-payamyar-session');
 if(!is_string($token)||!preg_match('/^[a-f0-9]{64}$/D',$token))return denied();
 $key='hd137_mfa2_'.hash('sha256',$token);
 $session=validSession137($key,$all);
 if(empty($session['native']))return denied();
 if(!empty($session['bound'])&&!hash_equals($session['dev'],hash('sha256',$field('install').'|'.$session['p'])))return denied();
 if(py137_limited('desk51session'.$key,100,60))return denied('درخواست بیش از حد',429);
 $p=$session['p'];$me=$all[$p];$id=$session['id'];$manager=$me['role']==='manager';
 if($op==='check'){
  $count=0;
  foreach(get_posts(['post_type'=>PY137_TYPE,'post_status'=>'private','numberposts'=>-1,'fields'=>'ids']) as $rid)
   if(allowed($me,task($rid),'read')&&!closed($rid))$count++;
  return ['role'=>$me['role'],'open'=>$count];
 }
 if($op!=='poll')set_transient('idle_'.$key,time(),1800);
 if($op==='logout'||$op==='all'){
  if($op==='all')revoke_all($p);else revoke_device($p,$id);
  return ['ok'=>true];
 }
 if(in_array($op,['freeze','resume','suspend','activate','revoke'],true)){
  $target=$field('phone');
  if($target!==$p||$op!=='revoke'){
   if(!$manager)return denied('دسترسی ندارید.',403);
   if(py137_limited('admin'.$p,6,300)||!strong_check($me,$args['pass']??''))return denied('رمز مدیرکل را بررسی کنید.',403);
  }
  if($op==='revoke'){
   $sid=$field('id');
   if(!in_array($sid,array_column(sessions($target),'id'),true))return denied('نشست یافت نشد.',404);
   if(!revoke_device($target,$sid))return denied('نشست یافت نشد.',404);
  }elseif($op==='freeze'||$op==='resume'){
   if(!update_option('hd137_policy',['epoch'=>wp_generate_uuid4(),'locked'=>$op==='freeze'],false))return denied('تغییر وضعیت انجام نشد.',503);
  }else{
   if(empty($all[$target])||$target===$p||$all[$target]['role']==='manager')return denied('عملیات مجاز نیست.',403);
   $all[$target]['active']=$op==='activate';
   $all[$target]['rev']=wp_generate_uuid4();
   if(!update_option('hd137_people',$all,false))return denied('ذخیره نشد.',503);
   revoke_all($target);delete_transient('hd137_code_'.$target);
  }
  logit($me['name'],$op.' '.$target);
  return ['ok'=>true];
 }
 if(in_array($op,['upload','view_photo','extend','grant_time'],true)){
  $rid=absint($field('id'));$t=task($rid);
  if(!valid_case($rid)||!allowed($me,$t,'read')||($t['version']??'')!==$field('version'))return denied('پرونده را تازه کنید.',409);
  $meta=$field('slot')==='before'?'_py137_photo':'_py137_after';
  if($op==='view_photo'){
   $path=py137_photo_path($rid,$meta);
   if(!$path)return denied('تصویر موجود نیست.',404);
   return ['jpeg'=>base64_encode(file_get_contents($path))];
  }
  $owner=employee137($me)&&($t['owner']??'')===$p&&!in_array($t['stage']??'',['check','back','done'],true);
  if(closed($rid)||(!$owner&&$op!=='grant_time'))return denied('امکان تغییر ندارید.',403);
  if($op==='upload'){
   if(!in_array($field('slot'),['before','after'],true)||py137_limited('pics'.$p,15,600))return denied('تصویر قابل ثبت نیست.',400);
   $old=get_post_meta($rid,$meta,true);
   if($meta==='_py137_photo'&&$old)return denied('عکس قبل موجود است.',409);
   $path=py137_photo_path($rid,$meta);
   $image=py137_store_photo($args['jpeg']??null);
   if(!$image)return denied('عکس ذخیره نشد.',400);
   if(task($rid)!==$t||!($old?update_post_meta($rid,$meta,$image,$old):add_post_meta($rid,$meta,$image,true))){
    wp_delete_file(trailingslashit(py137_photo_dir()).$image);return denied('پرونده را تازه کنید.',409);
   }
   if($path)wp_delete_file($path);
   logit($me['name'],$meta==='_py137_photo'?'ثبت عکس قبل':'ثبت عکس پس از اقدام',$rid);
   return ['ok'=>true];
  }
  $next=$t;
  $next['version']=wp_generate_uuid4();
  if($op==='extend'){
   $note=mb_substr($field('note'),0,300);
   if(!$note||!empty($t['extension']))return denied('دلیل درخواست لازم است یا درخواست قبلی باز است.',400);
   $next['extension']=$note;
  }else{
   if(!in_array($me['role'],['manager','mayor','dispatch'],true)||empty($t['extension']))return denied('اجازه ندارید.',403);
   $h=(int)py137_digits($field('hours'));
   if($h<0||$h>720)return denied('مهلت نامعتبر',400);
   unset($next['extension']);
   if($h){$next['due']=max(time(),$t['due'])+3600*$h;$next['cycle']=wp_generate_uuid4();}
  }
  if(!update_post_meta($rid,'_hd137',wp_slash($next),$t))return denied('پرونده را تازه کنید.',409);
  if($op==='extend')heads($rid,['manager','dispatch'],'درخواست تمدید مهلت');
  elseif($h)plan($rid,$next);
  logit($me['name'],$op==='extend'?'درخواست تمدید • '.$note:($h?'تمدید مهلت به ساعت • '.$h:'رد تمدید'),$rid);
  return ['ok'=>true];
 }
 if(in_array($op,['ack','start','check_work','done','fix','back','assign','respond'],true)){
  $rid=absint($field('id'));$t=task($rid);
  if(!allowed($me,$t,'read')||($t['version']??'')!==$field('version')||get_post_status($rid)!=='private'||get_post_type($rid)!==PY137_TYPE)return denied('دسترسی یا نسخه ارجاع تغییر کرده است.',409);
  $saved=$_POST;
  try{
   $_POST=wp_slash(['status'=>$field('status'),'note'=>$field('note'),'version'=>$field('version'),'owner'=>$field('owner'),'hours'=>py137_digits($field('hours')),'citizen'=>$op==='done'?$field('note'):'']);
   if($op==='respond'){
    if($me['role']==='audit'||!input('note'))return denied('متن پاسخ الزامی است.',403);
    add_post_meta($rid,'_py4chat',wp_slash(['who'=>'شهرداری','text'=>mb_substr(input('note'),0,600),'at'=>time()]));
    logit($me['name'],'ارسال پاسخ به شهروند',$rid);
   }elseif($op==='assign'){
    $u=$all[$field('owner')]??[];
    if(!allowed($me,$t,'assign')||!employee137($u)||closed($rid)||py137_photo_path($rid,'_hd137_doc'))return denied('برای تغییر ارجاع دارای پیوست از کارتابل وب استفاده کنید.',409);
    $_POST['unit']=wp_slash($u['unit']);$_POST['priority']=in_array($field('priority'),['عادی','فوری','بحرانی'],true)?$field('priority'):'عادی';
    if($me['role']==='lead'&&$u['unit']!==$me['unit'])return denied('واحد نامعتبر',403);
    change($rid,$me,$all,$op);
   }elseif(!advance($rid,$me,$op==='check_work'?'check':$op,$t,input('note')))return denied('مرحله یا مجوز تغییر کرده است.',409);
  }finally{$_POST=$saved;}
  return ['ok'=>true];
 }
 if($op!=='desk'&&$op!=='poll')return denied('درخواست نامعتبر',400);
 $devices=[];$users=[];$rows=[];$stats=[];
 foreach($all as $u){
  if($manager||$u['phone']===$p)$devices=array_merge($devices,sessions($u['phone']));
  if($manager||(!empty($u['active'])&&in_array($u['role'],['lead','worker'],true)&&(in_array($me['role'],['dispatch','mayor'],true)||($me['role']==='lead'&&$u['unit']===$me['unit']))))
   $users[]=array_intersect_key($u,array_flip(['name','phone','role','unit','active']));
 }
 foreach(get_posts(['post_type'=>PY137_TYPE,'post_status'=>'private','numberposts'=>-1]) as $post){
  $rid=$post->ID;$t=task($rid);
  if(!allowed($me,$t,'read'))continue;
  $status=get_post_meta($rid,'_py137_status',true)?:'new';
  $owner=$t['owner']??'';
  $stats[$owner]??=['name'=>$all[$owner]['name']??'بدون ارجاع','count'=>0,'done'=>0];
  $stats[$owner]['count']++;
  if($status==='done')$stats[$owner]['done']++;
  $rows[]=['id'=>$rid,'title'=>$post->post_title,'text'=>in_array($me['role'],['manager','dispatch'],true)?$post->post_content:preg_replace('/^(نام|تماس):.*$/mu','',$post->post_content),'status'=>$status,'label'=>PY137_STATUSES[$status]??$status,
   'unit'=>$t['unit']??'بدون ارجاع','created'=>(int)get_post_time('U',true,$post),'priority'=>$t['priority']??'عادی',
   'extension'=>$t['extension']??'','grant'=>in_array($me['role'],['manager','mayor','dispatch'],true),
   'messages'=>array_slice(get_post_meta($rid,'_py4chat'),-30),
   'before'=>(bool)py137_photo_path($rid,'_py137_photo'),'after'=>(bool)py137_photo_path($rid,'_py137_after'),
   'lat'=>get_post_meta($rid,'_py137_lat',true),'lng'=>get_post_meta($rid,'_py137_lng',true),
   'late'=>(bool)(get_post_meta($rid,'_hd137_delayed',true)||(!empty($t['due'])&&($t['finished']??time())>$t['due']&&$status!=='rejected')),
   'due'=>$t['due']??0,'version'=>$t['version']??'','owner'=>$stats[$owner]['name'],'stage'=>$t['stage']??'new','reply'=>$me['role']!=='audit',
   'work'=>!closed($rid)&&employee137($me)&&$owner===$p&&!in_array($t['stage']??'',['back','check','done'],true),
   'photos'=>(bool)(py137_photo_path($rid,'_py137_photo')&&py137_photo_path($rid,'_py137_after')),'review'=>!closed($rid)&&($t['stage']??'')==='check'&&in_array($me['role'],['dispatch','manager','mayor'],true),
   'assign'=>!closed($rid)&&allowed($me,$t,'assign'),
   'history'=>get_post_meta($rid,'_hd137_history'),'first'=>(int)get_post_meta($rid,'_hd137_first',true)];
 }
 return ['phone'=>$p,'id'=>$id,'name'=>$me['name'],'manager'=>$manager,'role'=>$me['role'],'frozen'=>(bool)policy137()['locked'],
  'users'=>$users,'devices'=>$devices,'reports'=>$rows,'history'=>signins($p),
  'log'=>$manager?get_option('hd137_log',[]):[],'stats'=>$manager?array_values($stats):[]];
}
add_action('rest_api_init',function(){
 register_rest_route('payamyar-137/v1','/staff',['methods'=>'POST','permission_callback'=>'__return_true','callback'=>__NAMESPACE__.'\\mobile']);
});
