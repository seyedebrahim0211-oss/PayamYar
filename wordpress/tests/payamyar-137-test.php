<?php
// Run: php wordpress/tests/payamyar-137-test.php — checks the plugin's own logic without WordPress.
define('ABSPATH', __DIR__);
$uploads = sys_get_temp_dir() . '/py137-' . bin2hex(random_bytes(6));
function add_action() {}
function add_filter() {}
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

$image = imagecreatetruecolor(40, 30);
ob_start(); imagejpeg($image); $jpeg = ob_get_clean() . '<?php evil();';
$name = py137_store_photo(base64_encode($jpeg));
check(preg_match('/^[a-f0-9]{48}\.jpg$/', $name) === 1, 'a photo is stored under a random name');
$dir = $uploads . '/payamyar-137/';
check(strpos(file_get_contents($dir . $name), 'evil') === false, 'uploaded bytes are never kept');
check(is_file($dir . '.htaccess'), 'the photo folder is closed');
check(py137_store_photo(base64_encode('<?php evil();')) === '', 'a non-image is refused');
ob_start(); imagepng($image); check(py137_store_photo(base64_encode(ob_get_clean())) === '', 'only JPEG is accepted');

// The app and the plugin must offer the same report kinds, or every report is refused.
preg_match('/categories = <String>\[(.*?)\];/s', file_get_contents(__DIR__ . '/../../lib/city_report.dart'), $m);
preg_match_all("/'([^']+)'/", $m[1], $kinds);
check($kinds[1] === PY137_CATEGORIES, 'report kinds match the app');
