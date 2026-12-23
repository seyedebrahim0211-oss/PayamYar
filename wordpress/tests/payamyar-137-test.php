<?php
// Run: php wordpress/tests/payamyar-137-test.php — checks the plugin's own logic without WordPress.
define('ABSPATH', __DIR__);
$uploads = sys_get_temp_dir() . '/py137-' . bin2hex(random_bytes(6));
$hooks = [];
$log = [];
function add_action($hook, $f) { global $hooks; $hooks[$hook][] = $f; }
function do_action($hook, ...$args) { global $log; $log[] = [$hook, $args]; }
function wp_schedule_single_event($at, $hook, $args) { global $log; $log[] = [$at > time() + 60 ? 'later' : 'now', $args]; }
function wp_clear_scheduled_hook($hook, $args) { global $log; $log[] = ['cleared', $args]; }
function spawn_cron() { global $log; $log[] = ['cron', []]; }
define('MINUTE_IN_SECONDS', 60);
function add_filter() {}
$options = [];
function get_option($n, $d = false) { global $options; return $options[$n] ?? $d; }
function sanitize_textarea_field($v) { return trim(strip_tags($v)); }
function sanitize_text_field($v) { return trim(preg_replace('/[\r\n\t ]+/', ' ', strip_tags($v))); }
function trailingslashit($v) { return rtrim($v, '/') . '/'; }
function wp_upload_dir() { global $uploads; return ['basedir' => $uploads]; }
function wp_mkdir_p($d) { return mkdir($d, 0700, true); }
class Fake { public $p; function __construct($p) { $this->p = $p; } function get_param($n) { return $this->p[$n] ?? null; } }
require __DIR__ . '/../payamyar-137/payamyar-137.php';

function check($ok, $what) { if (!$ok) { fwrite(STDERR, "FAILED: $what\n"); exit(1); } echo "ok: $what\n"; }

check(py137_line(new Fake(['place' => "خیابان امام\nتماس: 110"]), 'place', 150) === 'خیابان امام تماس: 110', 'a place cannot fake another line');
check(py137_location(new Fake([])) === null, 'location is optional');
check(py137_location(new Fake(['lat' => 91, 'lng' => 1])) === false, 'an impossible location is refused');
check(py137_location(new Fake(['lat' => 35.6997381, 'lng' => 51.338097])) === [35.699738, 51.338097], 'location is rounded');
check(abs(py137_meters([35.7, 51.3], [35.7009, 51.3]) - 100) < 2, 'distance in metres');
check(py137_place_key('سایر', 'خیابان امام، پلاک 2') === py137_place_key('سایر', 'خيابان  امام پلاک 2'), 'spelling variants are one place');
check(count(py137_recipients("bale:12345\neitaa:my_channel\nhttp://evil\nbale:12345")) === 2, 'recipients');

// The exact text the app sends (CityReport.text), also with its lines joined by the panel.
$sms = "گزارش ۱۳۷\nنوع: روشنایی\nمحل: خیابان امام، کوچه ۲\nنقشه: https://maps.google.com/?q=33.86832,57.42891\nنام: علی رضایی\nشرح: چراغ سوخته است\nنزدیک پل";
$r = py137_parse_sms($sms);
check($r['category'] === 'روشنایی' && $r['place'] === 'خیابان امام، کوچه ۲' && $r['location'] === [33.86832, 57.42891], 'an app SMS is read');
check($r['name'] === 'علی رضایی', 'the sender name is read');
check(py137_parse_sms('137 چاله بزرگ جلوی مدرسه')['name'] === '', 'the name is optional');
check([py137_phone('989121234567'), py137_phone('+98 912 123 4567'), py137_phone('۰۹۱۲۱۲۳۴۵۶۷')] === array_fill(0, 3, '09121234567'), 'sender numbers are shown as dialled');
check(py137_phone(['x']) === '', 'a malformed sender is refused');
check(py137_bale_chats(['ok' => true, 'result' => [
    ['message' => ['chat' => ['id' => 42, 'first_name' => 'علی', 'last_name' => 'رضایی']]],
    ['message' => ['chat' => ['id' => 42, 'first_name' => 'علی', 'last_name' => 'رضایی']]],
    ['callback_query' => []]]]) === [['42', 'علی رضایی']], 'each bot contact is listed once');
check(py137_bale_chats(['ok' => false]) === null, 'a refused token is not an empty list');
check($r['details'] === "چراغ سوخته است\nنزدیک پل", 'the whole description is kept');
check(py137_parse_sms(str_replace('گزارش ۱۳۷', 'گزارش ۱۳۷ (آزمایشی)', $sms)) === $r, 'the text of app 3.1 is still read');
$joined = py137_parse_sms(str_replace("\n", ' ', $sms));
check([$joined['category'], $joined['place'], $joined['location']] === [$r['category'], $r['place'], $r['location']], 'joined lines are read the same');
check(py137_parse_sms('137 چاله بزرگ جلوی مدرسه')['details'] === 'چاله بزرگ جلوی مدرسه', 'free text after 137');
check(py137_parse_sms('تست خرابی روشنایی 137')['details'] === 'تست خرابی روشنایی', 'the number may come last');
check(py137_parse_sms('چاله جلوی مدرسه ۱۳۷.')['details'] === 'چاله جلوی مدرسه', 'Persian digits last');
foreach (['کد شما 55137', 'پلاک 137 خیابان امام', 'خوب 137', '137'] as $other) {
    check(py137_parse_sms($other) === null, 'not a report: ' . $other);
}
check(py137_parse_sms("گزارش 137\nنوع: چیز دیگر\nشرح: توضیح کافی")['category'] === 'سایر', 'an unknown kind becomes other');
foreach (['سلام، ممنون از پیام شما', '1370000 تومان واریز شد', '137', 'لغو', ''] as $other) {
    check(py137_parse_sms($other) === null, 'another message is ignored: ' . $other);
}
check(py137_parse_sms("گزارش ۱۳۷\nنقشه: https://maps.google.com/?q=95,57\nشرح: توضیح کافی")['location'] === null, 'an impossible SMS location is dropped');

py137_queue(7);
check($log === [['now', [7, 1]], ['cron', []]], 'without a way to finish the reply, WP-Cron forwards');
$log = [];
eval('function litespeed_finish_request() { global $log; $log[] = ["replied", []]; }');
py137_queue(8);
check($log === [['later', [8, 1]]], 'the messenger is not contacted before the reply');
end($hooks['shutdown'])();
check($log === [['later', [8, 1]], ['replied', []], ['py137_forward', [8, 1]], ['cleared', [8, 1]]], 'forwarded right after the reply, then the backup is dropped');

$options['hb_settings'] = ['bale_token' => '123456789:AbCdEf'];
$own = ['bale_token' => '', 'eitaa_token' => 'e', 'site_bale' => 0];
check(py137_token('bale', $own) === '', 'the site bot is not used unless chosen');
check(py137_token('bale', ['site_bale' => 1] + $own) === '123456789:AbCdEf', 'the site bot is used when chosen');
check(py137_token('bale', ['site_bale' => 1, 'bale_token' => 'mine'] + $own) === 'mine', 'an own token wins');

$image = imagecreatetruecolor(40, 30);
ob_start(); imagejpeg($image); $jpeg = ob_get_clean() . '<?php evil();';
$name = py137_store_photo(base64_encode($jpeg));
check(preg_match('/^[a-f0-9]{48}\.jpg$/', $name) === 1, 'a photo is stored under a random name');
$dir = $uploads . '/payamyar-137/';
check(strpos(file_get_contents($dir . $name), 'evil') === false, 'uploaded bytes are never kept');
check(is_file($dir . '.htaccess'), 'the photo folder is closed');
check(py137_store_photo(base64_encode('<?php evil();')) === '', 'a non-image is refused');
ob_start(); imagepng($image); check(py137_store_photo(base64_encode(ob_get_clean())) === '', 'only JPEG is accepted');

// A photo that Bale did not accept is retried, and nobody gets the text twice.
$meta = [9 => ['_py137_photo' => $name]];
$sent = [];
$photo_ok = false;
function get_post($id) { return (object) ['ID' => $id, 'post_type' => PY137_TYPE, 'post_content' => 'متن']; }
function get_post_meta($id, $key, $single = false) { global $meta; return $meta[$id][$key] ?? ''; }
function update_post_meta($id, $key, $value) { global $meta; $meta[$id][$key] = $value; }
function wp_parse_args($a, $d) { return array_merge($d, $a); }
function is_wp_error($v) { return false; }
function wp_remote_retrieve_body($r) { return $r; }
function wp_remote_post($url, $args) {
    global $sent, $photo_ok;
    $photo = substr($url, -10) === '/sendPhoto';
    $sent[] = $photo ? 'photo' : 'text';
    if (substr($url, -8) === '/getFile') { return json_encode(['ok' => true, 'result' => ['file_path' => 'photos/' . $args['body']['file_id'] . '.jpg']]); }
    return json_encode(['ok' => !$photo || $photo_ok]);
}
$options['py137_settings'] = ['bale_token' => 'mine', 'recipients' => 'bale:42'];
$log = [];
$forward = $hooks['py137_forward'][0];
$forward(9, 1);
check($sent === ['text', 'photo'] && $meta[9]['_py137_failed'] === ['bale:42 (عکس)'], 'a refused photo is reported');
check($log === [['later', [9, 2]]], 'a refused photo is retried later');
$photo_ok = true;
$forward(9, 2);
check($sent === ['text', 'photo', 'photo'] && $meta[9]['_py137_failed'] === [], 'only the photo is sent again');
$forward(9, 3);
check(count($sent) === 3, 'nothing is sent twice');

// Referral by kind.
$raw = "bale:21 | روشنایی\nbale:22 | زباله، فضای سبز\neitaa:boss";
$to = function ($kind) use ($raw) { return array_column(py137_recipients_for($raw, $kind), 1); };
check($to('روشنایی') === ['21', 'boss'], 'lighting goes to its own official and to the manager');
check($to('زباله و نظافت') === ['22', 'boss'] && $to('فضای سبز') === ['22', 'boss'], 'one official may have two kinds');
check($to('سایر') === ['boss'], 'a line without kinds gets everything');
check(count(py137_recipients_for("bale:11 | روشنایی\nbale:12 | زباله", 'سایر')) === 2, 'a kind without an official reaches everyone');
check(count(py137_recipients_for('bale:11 | چیز ناشناس', 'سایر')) === 1 && py137_line_kinds('bale:11 | چیز ناشناس') === [], 'an unknown kind never silences a recipient');
check(py137_line_kinds('bale:1 | آسفالت') === ['آسفالت و چالهٔ معبر'], 'a short kind name is enough');
check(count(py137_recipients_for("bale:11 | روشنایی\nbale:11", 'سایر')) === 1, 'the same person twice is not lost');

// Status buttons and the after-repair photo from Bale.
function get_post_type($id) { return in_array($id, [9, 10], true) ? PY137_TYPE : 'post'; }
function delete_post_meta($id, $key) { global $meta; unset($meta[$id][$key]); }
function update_option($n, $v, $a = null) { global $options; $options[$n] = $v; }
function wp_delete_file($p) { unlink($p); }
function wp_remote_get($url, $args) { global $fetched, $jpeg; $fetched[] = $url; return $jpeg; }
$fetched = [];
$bot = ['bale_token' => 'mine', 'bale_hook' => str_repeat('a', 40), 'recipients' => "bale:42 | روشنایی\nbale:43 | زباله", 'eitaa_token' => '', 'site_bale' => 0];
check(py137_buttons('eitaa', 9, $bot) === [] && py137_buttons('bale', 9, ['bale_hook' => ''] + $bot) === [], 'buttons only where taps come back');
$keys = json_decode(py137_buttons('bale', 9, $bot)['reply_markup'], true)['inline_keyboard'][0];
check(array_column($keys, 'callback_data') === ['py137:review:9', 'py137:done:9'], 'each button names its report');
$meta[9] += ['_py137_category' => 'روشنایی'];
$meta[9]['_py137_status'] = 'new';
$tap = function ($chat, $data) { return ['callback_query' => ['id' => 'x', 'from' => ['id' => $chat], 'message' => ['chat' => ['id' => $chat]], 'data' => $data]]; };
py137_bale_update($tap(99, 'py137:done:9'), $bot);
check($meta[9]['_py137_status'] === 'new', 'a stranger cannot change a report');
py137_bale_update($tap(43, 'py137:done:9'), $bot);
check($meta[9]['_py137_status'] === 'new', 'an official of another kind cannot change it');
py137_bale_update($tap(42, 'py137:review:9'), $bot);
check($meta[9]['_py137_status'] === 'review' && !isset($meta[9]['_py137_closed_at']), 'an official starts the review');
py137_bale_update($tap(42, 'py137:done:9'), $bot);
check($meta[9]['_py137_status'] === 'done' && $meta[9]['_py137_closed_at'] > 0, 'an official closes the report');
$count = count($sent);
py137_bale_update($tap(42, 'py137:done:9'), $bot);
check(count($sent) === $count + 1, 'a second tap is only answered');
py137_bale_update($tap(42, 'py137:rejected:9'), $bot);
py137_bale_update($tap(42, 'py137:done:77'), $bot);
check($meta[9]['_py137_status'] === 'done' && !isset($meta[77]), 'made-up button data is ignored');

$photo = function ($chat, $extra) { return ['message' => ['chat' => ['id' => $chat, 'first_name' => 'مسئول'],
    'photo' => [['file_id' => 'small', 'file_unique_id' => 's', 'width' => 90, 'height' => 60],
        ['file_id' => 'big', 'file_unique_id' => 'b', 'width' => 1200, 'height' => 900],
        ['file_id' => 'huge', 'file_unique_id' => 'h', 'width' => 4000, 'height' => 3000]]] + $extra]; };
$meta[9]['_py137_status'] = 'review';
$reply = ['reply_to_message' => ['text' => "گزارش ۱۳۷ شهرداری بشرویه\nکد: 137-9\nشرح: مثل 137-10"]];
py137_bale_update($photo(99, $reply), $bot);
check(!isset($meta[9]['_py137_after']), 'a stranger cannot attach a photo');
py137_bale_update($photo(42, $reply), $bot);
check(preg_match('/^[a-f0-9]{48}\.jpg$/', $meta[9]['_py137_after']) === 1 && $meta[9]['_py137_status'] === 'done', 'the after-repair photo closes the report');
check($fetched === ['https://tapi.bale.ai/file/botmine/photos/big.jpg'], 'the largest acceptable photo is fetched');
check(strpos(file_get_contents(py137_photo_path(9, '_py137_after')), 'evil') === false, 'the received bytes are never kept');
$first = py137_photo_path(9, '_py137_after');
py137_bale_update($photo(42, $reply), $bot);
check(count($fetched) === 1 && is_file($first), 'a repeated update is not stored twice');
check(array_column($options['py137_bale_chats'], 0) === ['42', '99'], 'people who wrote to the bot are listed for the admin');

// Dashboard arithmetic.
$row = function ($id, $status, $hours, $place, $dup = 0, $kind = 'روشنایی') {
    return ['id' => $id, 'category' => $kind, 'status' => $status, 'created' => 1000, 'closed' => $hours ? 1000 + 3600 * $hours : 0,
        'place' => $place, 'lat' => 33.86, 'lng' => 57.42, 'dup' => $dup]; };
$stats = py137_stats([$row(1, 'done', 2, 'خیابان امام، کوچه ۲'), $row(2, 'done', 4, 'خيابان امام'), $row(3, 'done', 0, 'بلوار معلم'),
    $row(4, 'new', 0, ''), $row(5, 'new', 0, 'خیابان امام', 4), $row(6, 'rejected', 1, 'بلوار معلم', 0, 'سایر')]);
check([$stats['total'], $stats['open'], $stats['done'], $stats['dup'], $stats['timed']] === [6, 1, 3, 1, 2], 'reports are counted once');
check((int) $stats['average'] === 3 * 3600 && (int) $stats['median'] === 3 * 3600, 'only known repair times enter the average');
check($stats['areas']['خیابان امام'] === 3 && array_key_first($stats['areas']) === 'خیابان امام', 'spelling and alley do not split a street');
$far = $row(8, 'new', 0, ''); $far['lat'] = 35.7; $far['lng'] = 51.4;
$other = $row(7, 'new', 0, ''); $other['lat'] = 33.87;
$map = py137_map([$row(1, 'new', 0, ''), $other, $row(2, 'new', 0, ''), $far], 960, 460);
check($map['far'] === 1 && count($map['points']) === 3, 'a wrong position does not zoom the town away');
foreach ($map['points'] as $p) { check($p['x'] >= 20 && $p['x'] <= 940 && $p['y'] >= 20 && $p['y'] <= 440, 'a point is inside the map'); }
check(abs(py137_pixel(0, 0, 1)[0] - 256) < .01 && abs(py137_pixel(0, 0, 1)[1] - 256) < .01, 'the projection is centred');
check(py137_map([], 960, 460) === null, 'no positions, no map');

// The app and the plugin must offer the same report kinds, or every report is refused.
preg_match('/categories = <String>\[(.*?)\];/s', file_get_contents(__DIR__ . '/../../lib/city_report.dart'), $m);
preg_match_all("/'([^']+)'/", $m[1], $kinds);
check($kinds[1] === PY137_CATEGORIES, 'report kinds match the app');
