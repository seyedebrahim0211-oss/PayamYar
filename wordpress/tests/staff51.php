<?php
define('ABSPATH',__DIR__);
define('DAY_IN_SECONDS',86400);
define('PY137_TYPE','py137_report');
function get_posts($q){return [];}
function wp_salt($key){return 'mocked';}
function wp_slash($v){return $v;}
function wp_unslash($v){return $v;}
function wp_hash_password($s){return password_hash($s,PASSWORD_DEFAULT);}
function hb_sms_send($numbers,$s){if(preg_match('/کد ورود: (\d{6})/u',$s,$m))$GLOBALS['mock_otp']=$m[1];return true;}
function add_shortcode(...$a){}

class WP_Error{function __construct(public $code,public $message,public $data){}}
class Req{function __construct(public $body,public $key){}function get_json_params(){return $this->body;}function get_header($k){return $this->key;}}
function add_filter(...$a){}
function add_action(...$a){}
function is_ssl(){return true;}
function nocache_headers(){}
function sanitize_text_field($s){return trim(strip_tags($s));}
function get_option($k,$d=false){return $GLOBALS['opts'][$k]??$d;}
function update_option($k,$v,...$a){$GLOBALS['opts'][$k]=$v;return true;}
function delete_option($k){unset($GLOBALS['opts'][$k]);return true;}
function get_transient($k){return get_option('t'.$k);}
function set_transient($k,$v,$t){return update_option('t'.$k,$v);}
function delete_transient($k){return delete_option('t'.$k);}
function wp_generate_uuid4(){return bin2hex(random_bytes(16));}
function wp_html_excerpt($s,$n){return substr($s,0,$n);}
function py137_limited(...$a){return false;}
function py137_phone($s){return $s;}
function py137_digits($s){return $s;}
function wp_check_password($s,$h){return password_verify($s,$h);}
function wp_date($s){return date($s);}
function call_desk($op,$key='',$params=[]){return HonarDesk137\mobile(new Req(['op'=>$op]+$params,$key));}
function check_result($name,$ok){if(!$ok)throw new Exception($name);echo "OK $name\n";}
require dirname(__DIR__).'/honar-desk137/honar-desk137.php';
$w='09000000001';$m='09000000002';
foreach([$w=>'worker',$m=>'manager'] as $p=>$role)$users[$p]=['role'=>$role,'name'=>$role,'phone'=>$p,'active'=>true,'rev'=>'1','hash'=>password_hash('test only',PASSWORD_DEFAULT)];
update_option('hd137_people',$users);
function sign_in($p){
 $install=bin2hex(random_bytes(32));
 $a=call_desk('login','',['phone'=>$p,'pass'=>'test only','install'=>$install]);
 if(!is_array($a)||empty($a['challenge'])||isset($a['token']))throw new Exception('MFA challenge');
 $args=['challenge'=>$a['challenge'],'otp'=>$GLOBALS['mock_otp'],'install'=>$install];
 $b=call_desk('verify','',$args);
 if(!(call_desk('verify','',$args) instanceof WP_Error))throw new Exception('OTP replay');
 return $b['token'];
}
$device=bin2hex(random_bytes(32));
$login=call_desk('login','',['phone'=>$w,'pass'=>'test only','api'=>'51','install'=>$device]);
$request=['challenge'=>$login['challenge'],'otp'=>$GLOBALS['mock_otp'],'api'=>'51','install'=>$device];
check_result('OTP is bound to the installation',call_desk('verify','',array_merge($request,['install'=>bin2hex(random_bytes(32))])) instanceof WP_Error);
$session=call_desk('verify','',$request)['token'];
check_result('missing device rejected',call_desk('check',$session) instanceof WP_Error);
check_result('bound staff access',call_desk('check',$session,['install'=>$device])['role']==='worker');
$key='hd137_mfa2_'.hash('sha256',$session);
delete_transient('idle_'.$key);
check_result('expired idle',call_desk('check',$session,['install'=>$device]) instanceof WP_Error);
check_result('anonymous denied',call_desk('desk') instanceof WP_Error);
$a=sign_in($w);$b=sign_in($w);$admin=sign_in($m);
check_result('worker',call_desk('check',$a)['role']==='worker');
check_result('two sessions',count(HonarDesk137\sessions($w))===2);
check_result('unknown session',call_desk('check',bin2hex(random_bytes(32))) instanceof WP_Error);
check_result('no cross account',call_desk('revoke',$a,['phone'=>$m,'id'=>HonarDesk137\sessions($m)[0]['id']]) instanceof WP_Error);
call_desk('revoke',$a,['phone'=>$w,'id'=>HonarDesk137\sessions($w)[1]['id']]);
check_result('revoked',call_desk('check',$b) instanceof WP_Error);
check_result('other retained',call_desk('check',$a)['role']==='worker');
check_result('worker cannot freeze',call_desk('freeze',$a,['pass'=>'test only']) instanceof WP_Error);
check_result('reauth required',call_desk('freeze',$admin) instanceof WP_Error);
call_desk('suspend',$admin,['phone'=>$w,'pass'=>'test only','install'=>bin2hex(random_bytes(32))]);
check_result('suspended revoked',call_desk('check',$a) instanceof WP_Error);
call_desk('activate',$admin,['phone'=>$w,'pass'=>'test only','install'=>bin2hex(random_bytes(32))]);
$c=sign_in($w);
call_desk('freeze',$admin,['pass'=>'test only']);
check_result('emergency revocation',call_desk('check',$c) instanceof WP_Error && call_desk('check',$admin) instanceof WP_Error);
check_result('frozen login',call_desk('login','',['phone'=>$w,'pass'=>'test only','install'=>bin2hex(random_bytes(32))]) instanceof WP_Error);
$admin=sign_in($m);call_desk('resume',$admin,['pass'=>'test only']);
check_result('old sessions stay dead',call_desk('check',$c) instanceof WP_Error);
$d=sign_in($w);call_desk('all',$d);
check_result('logout all',!HonarDesk137\sessions($w));
for($i=0;$i<4;$i++)call_desk('login','',['phone'=>$w,'pass'=>'bad','install'=>bin2hex(random_bytes(32))]);
check_result('temporary lock',HonarDesk137\blocked137($w));
check_result('audit',HonarDesk137\signins($w)[0]['ok']===false);

