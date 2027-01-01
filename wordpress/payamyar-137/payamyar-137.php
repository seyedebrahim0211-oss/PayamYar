<?php
/**
 * Plugin Name: PayamYar 137
 * Description: دریافت گزارش‌های سامانه ۱۳۷ شهرداری بشرویه از پیام‌یار و ارسال آن به بله و ایتا برای افرادی که مدیر تعیین می‌کند.
 * Version: 0.6.0
 * Requires at least: 5.8
 * Requires PHP: 7.4
 */
if (!defined('ABSPATH')) { exit; }

const PY137_OPTION = 'py137_settings';
const PY137_TYPE = 'py137_report';
const PY137_MAX_TRIES = 5;
const PY137_MAX_PHOTO = 1536000; // bytes, after base64 decoding
const PY137_NEAR_METERS = 50;
const PY137_CHATS = 'py137_bale_chats';
const PY137_CATEGORIES = ['آسفالت و چالهٔ معبر', 'روشنایی', 'زباله و نظافت', 'آب‌گرفتگی و جوی',
    'فضای سبز', 'تابلو و ترافیک', 'سایر'];
const PY137_STATUSES = ['new' => 'ثبت شد', 'review' => 'در حال بررسی', 'done' => 'رفع شد', 'rejected' => 'رد شد'];

function py137_settings() {
    return wp_parse_args(get_option(PY137_OPTION, []), [
        'enabled' => 0, 'sms_number' => '', 'bale_token' => '', 'eitaa_token' => '', 'recipients' => '',
        'sms_in' => 0, 'sms_key' => '', 'site_bale' => 0, 'bale_hook' => '',
    ]);
}

/** The plugin's own token, or the site's existing Bale bot when the admin chose to share it. */
function py137_token($service, $settings) {
    if ($service !== 'bale') { return $settings['eitaa_token']; }
    if ($settings['bale_token'] !== '' || !$settings['site_bale']) { return $settings['bale_token']; }
    $site = get_option('hb_settings', []);
    $token = is_array($site) ? ($site['bale_token'] ?? '') : '';
    return is_string($token) && preg_match('/^[A-Za-z0-9:_\-]{10,200}$/', trim($token)) ? trim($token) : '';
}

/** "bale:123456" or "eitaa:channel_id" per line. Everything else is ignored. */
function py137_recipients($raw) {
    $out = [];
    foreach (preg_split('/\R/', (string) $raw) as $line) {
        if (preg_match('/^\s*(bale|eitaa)\s*:\s*(@?[A-Za-z0-9_\-]{2,64})/', $line, $m)) {
            $out[$m[1] . ':' . $m[2]] = [$m[1], $m[2]];
        }
    }
    return array_slice(array_values($out), 0, 20);
}

/** The report kinds after "|" in a recipient line; an empty list means every kind. */
function py137_line_kinds($line) {
    $parts = explode('|', $line, 2);
    if (count($parts) < 2) { return []; }
    $plain = function ($v) {
        return preg_replace('/[\s\x{200c}ءٔ]+/u', '', str_replace(['ي', 'ك', 'ۀ'], ['ی', 'ک', 'ه'], $v));
    };
    $out = [];
    foreach (preg_split('/[،,;]+/u', $parts[1]) as $word) {
        $word = $plain($word);
        if (mb_strlen($word) < 3) { continue; }
        foreach (PY137_CATEGORIES as $kind) {
            if (mb_strpos($plain($kind), $word) !== false) { $out[$kind] = $kind; }
        }
    }
    return array_values($out);
}

/** Recipients responsible for one kind. A kind nobody was given goes to everyone, so no report is lost. */
function py137_recipients_for($raw, $category) {
    $kinds = [];
    foreach (preg_split('/\R/', (string) $raw) as $line) {
        foreach (py137_recipients($line) as [$service, $chat]) {
            $key = $service . ':' . $chat;
            $mine = py137_line_kinds($line);
            // The same person on two lines gets both; one line without kinds means everything.
            $kinds[$key] = isset($kinds[$key]) && ($kinds[$key] === [] || $mine === []) ? []
                : array_merge($kinds[$key] ?? [], $mine);
        }
    }
    $all = py137_recipients($raw);
    $chosen = array_values(array_filter($all, function ($r) use ($kinds, $category) {
        $mine = $kinds[$r[0] . ':' . $r[1]] ?? [];
        return $mine === [] || in_array($category, $mine, true);
    }));
    return $chosen ?: $all;
}

add_action('init', function () {
    // Reports contain addresses and phone numbers: administrators only, never public.
    $cap = 'manage_options';
    register_post_type(PY137_TYPE, [
        'labels' => ['name' => 'گزارش‌های ۱۳۷', 'singular_name' => 'گزارش ۱۳۷'],
        'public' => false, 'show_ui' => true, 'show_in_rest' => false, 'exclude_from_search' => true,
        'menu_icon' => 'dashicons-location-alt', 'supports' => ['title', 'editor'],
        'map_meta_cap' => false,
        'capabilities' => [
            'edit_post' => $cap, 'read_post' => $cap, 'delete_post' => $cap, 'edit_posts' => $cap,
            'edit_others_posts' => $cap, 'publish_posts' => $cap, 'read_private_posts' => $cap,
            'delete_posts' => $cap, 'create_posts' => 'do_not_allow',
        ],
    ]);
});

add_action('rest_api_init', function () {
    register_rest_route('payamyar-137/v1', '/config', [
        'methods' => 'GET', 'permission_callback' => '__return_true',
        'callback' => function () {
            $s = py137_settings();
            return ['enabled' => (bool) $s['enabled'], 'sms_number' => $s['enabled'] || $s['sms_in'] ? $s['sms_number'] : ''];
        },
    ]);
    // Public on purpose: citizens have no account. Protected by validation and rate limits.
    register_rest_route('payamyar-137/v1', '/reports', [
        'methods' => 'POST', 'permission_callback' => '__return_true', 'callback' => 'py137_create',
    ]);
    // Called by the SMS panel for each message received on the reports line.
    register_rest_route('payamyar-137/v1', '/sms', [
        'methods' => 'GET, POST', 'permission_callback' => '__return_true', 'callback' => 'py137_sms_in',
    ]);
    register_rest_route('payamyar-137/v1', '/sms-receipt', [
        'methods'=>'POST', 'permission_callback'=>'__return_true',
        'callback'=>function($req) {
            $key=(string)$req->get_header('x_payamyar_report');
            if (py137_limited('receipt'.($_SERVER['REMOTE_ADDR']??''),300,HOUR_IN_SECONDS))
                return new WP_Error('limited','کمی بعد تلاش کنید.', ['status'=>429]);
            $ids=preg_match('/^[a-f0-9]{32}$/D',$key) ? get_posts([
                'post_type'=>PY137_TYPE,'post_status'=>'private','fields'=>'ids','numberposts'=>1,
                'orderby'=>'ID','order'=>'ASC','meta_key'=>'_py137_sms_proof','meta_value'=>hash('sha256',$key)
            ]) : [];
            $r=new WP_REST_Response($ids ? ['code'=>'137-'.$ids[0]] : [],$ids?200:404);
            $r->header('Cache-Control','private, no-store');
            return $r;
        }
    ]);
    // Codes are easy to guess, so the status needs the report's own 128-bit key.
    register_rest_route('payamyar-137/v1', '/reports/(?P<id>\d+)', [
        'methods' => 'GET', 'permission_callback' => '__return_true', 'callback' => 'py137_status',
    ]);
    register_rest_route('payamyar-137/v1', '/reports/(?P<id>\d+)/after', [
        'methods' => 'GET', 'permission_callback' => '__return_true', 'callback' => 'py137_after_photo',
    ]);
    // Bale calls this address; its last part is a random 160-bit key.
    register_rest_route('payamyar-137/v1', '/bale/(?P<key>[a-f0-9]{40})', [
        'methods' => 'POST', 'permission_callback' => '__return_true', 'callback' => 'py137_bale_in',
    ]);
});

function py137_field($request, $name, $max) {
    $value = $request->get_param($name);
    if (!is_string($value)) { return ''; }
    return trim(mb_substr(sanitize_textarea_field($value), 0, $max));
}

/** One line only: a line break here could fake another field in the messenger text. */
function py137_line($request, $name, $max) {
    return trim(mb_substr(sanitize_text_field(py137_field($request, $name, $max)), 0, $max));
}

/** Returns [lat, lng], null when absent, or false when present but invalid. */
function py137_location($request) {
    $lat = $request->get_param('lat');
    $lng = $request->get_param('lng');
    if ($lat === null && $lng === null) { return null; }
    if (!is_numeric($lat) || !is_numeric($lng) || abs((float) $lat) > 90 || abs((float) $lng) > 180) { return false; }
    return [round((float) $lat, 6), round((float) $lng, 6)];
}

function py137_meters($a, $b) {
    $dlat = deg2rad($b[0] - $a[0]);
    $dlng = deg2rad($b[1] - $a[1]);
    $h = sin($dlat / 2) ** 2 + cos(deg2rad($a[0])) * cos(deg2rad($b[0])) * sin($dlng / 2) ** 2;
    return 12742000 * asin(min(1, sqrt($h)));
}

function py137_place_key($category, $place) {
    $plain = str_replace(['ي', 'ك'], ['ی', 'ک'], $place);
    return md5($category . '|' . preg_replace('/[\s\p{P}\x{200c}]+/u', '', $plain));
}

/** ID of an open report of the same kind at the same spot in the last 30 days, or 0. */
function py137_find_duplicate($category, $place, $location) {
    $query = ['relation' => 'AND', ['key' => '_py137_category', 'value' => $category],
        ['key' => '_py137_status', 'value' => ['new', 'review'], 'compare' => 'IN'],
        ['key' => '_py137_dup_of', 'compare' => 'NOT EXISTS']];
    if ($location) {
        $dlat = PY137_NEAR_METERS / 111000;
        $dlng = $dlat / max(0.1, cos(deg2rad($location[0])));
        $query[] = ['key' => '_py137_lat', 'value' => [$location[0] - $dlat, $location[0] + $dlat],
            'compare' => 'BETWEEN', 'type' => 'DECIMAL(10,6)'];
        $query[] = ['key' => '_py137_lng', 'value' => [$location[1] - $dlng, $location[1] + $dlng],
            'compare' => 'BETWEEN', 'type' => 'DECIMAL(10,6)'];
    } else {
        $query[] = ['key' => '_py137_place', 'value' => py137_place_key($category, $place)];
    }
    $ids = get_posts(['post_type' => PY137_TYPE, 'post_status' => 'private', 'numberposts' => 20, 'fields' => 'ids',
        'orderby' => 'ID', 'order' => 'ASC', 'date_query' => [['after' => '30 days ago']], 'meta_query' => $query]);
    foreach ($ids as $id) {
        if (!$location) { return (int) $id; }
        $at = [(float) get_post_meta($id, '_py137_lat', true), (float) get_post_meta($id, '_py137_lng', true)];
        if (py137_meters($location, $at) <= PY137_NEAR_METERS) { return (int) $id; }
    }
    return 0;
}

function py137_photo_dir() {
    $dir = trailingslashit(wp_upload_dir()['basedir']) . 'payamyar-137';
    if (!is_dir($dir) && !wp_mkdir_p($dir)) { return ''; }
    // Photos are shown to administrators only. Names are also unguessable for servers without .htaccess.
    if (!file_exists($dir . '/.htaccess')) {
        file_put_contents($dir . '/.htaccess',
            "<IfModule mod_authz_core.c>\nRequire all denied\n</IfModule>\n<IfModule !mod_authz_core.c>\nDeny from all\n</IfModule>\n");
    }
    if (!file_exists($dir . '/index.html')) { file_put_contents($dir . '/index.html', ''); }
    return $dir;
}

function py137_store_photo($base64) {
    if (!is_string($base64) || $base64 === '' || strlen($base64) > PY137_MAX_PHOTO * 4 / 3 + 4) { return ''; }
    $bytes = base64_decode($base64, true);
    return $bytes === false ? '' : py137_store_jpeg($bytes);
}

/** Stores a freshly drawn copy, never the received bytes. Returns the file name or ''. */
function py137_store_jpeg($bytes) {
    if ($bytes === '' || strlen($bytes) > PY137_MAX_PHOTO || !function_exists('imagecreatefromstring')) { return ''; }
    $info = @getimagesizefromstring($bytes);
    // The pixel limit stops a tiny file that would unpack into gigabytes.
    if (!$info || $info[2] !== IMAGETYPE_JPEG || $info[0] < 1 || $info[1] < 1 || $info[0] > 2000 || $info[1] > 2000) { return ''; }
    $image = @imagecreatefromstring($bytes);
    $dir = $image ? py137_photo_dir() : '';
    if ($dir === '') { return ''; }
    $name = bin2hex(random_bytes(24)) . '.jpg';
    $saved = imagejpeg($image, $dir . '/' . $name, 85);
    imagedestroy($image);
    return $saved ? $name : '';
}

function py137_photo_path($id, $key = '_py137_photo') {
    $name = (string) get_post_meta($id, $key, true);
    if (!preg_match('/^[a-f0-9]{48}\.jpg$/', $name)) { return ''; }
    $path = trailingslashit(wp_upload_dir()['basedir']) . 'payamyar-137/' . $name;
    return is_file($path) ? $path : '';
}

add_action('before_delete_post', function ($id) {
    if (get_post_type($id) !== PY137_TYPE) { return; }
    foreach (['_py137_photo', '_py137_after'] as $key) {
        if (($path = py137_photo_path($id, $key)) !== '') { wp_delete_file($path); }
    }
});

add_action('admin_post_py137_photo', function () {
    $id = isset($_GET['id']) ? absint($_GET['id']) : 0;
    check_admin_referer('py137_photo_' . $id);
    $key = empty($_GET['after']) ? '_py137_photo' : '_py137_after';
    $path = current_user_can('manage_options') && get_post_type($id) === PY137_TYPE ? py137_photo_path($id, $key) : '';
    if ($path === '') { wp_die('عکس در دسترس نیست.', '', ['response' => 404]); }
    py137_print_jpeg($path);
});

function py137_print_jpeg($path) {
    nocache_headers();
    header('Content-Type: image/jpeg');
    header('X-Content-Type-Options: nosniff');
    header('Content-Length: ' . filesize($path));
    readfile($path);
    exit;
}

/** The report whose state this citizen may read, or WP_Error. */
function py137_own_report(WP_REST_Request $request) {
    $ip = isset($_SERVER['REMOTE_ADDR']) ? (string) $_SERVER['REMOTE_ADDR'] : '';
    if (py137_limited('status' . $ip, 300, HOUR_IN_SECONDS)) {
        return new WP_Error('py137_limited', 'درخواست‌ها زیاد است.', ['status' => 429]);
    }
    $id = absint($request['id']);
    $key = (string) $request->get_header('x_payamyar_report');
    if(get_post_status($id)!=='private')return new WP_Error('missing','گزارش پیدا نشد.',['status'=>404]);
    $stored = get_post_type($id) === PY137_TYPE ? (string) get_post_meta($id, '_py137_request', true) : '';
    if (get_post_type($id) === PY137_TYPE && get_post_status($id)==='private') {
        $proof=(string)get_post_meta($id,'_py137_sms_proof',true);
        if ($proof!=='') $stored=$proof;
    }
    $rec=get_post_meta($id,'_py4recover',true);
    if(is_array($rec)&&($rec[1]??0)>time()&&hash_equals($rec[0],hash('sha256',$key)))$stored=$rec[0];
    // One answer for "no such report" and "wrong key": nothing can be learned by guessing.
    if (!preg_match('/^[a-f0-9]{32}$/', $key) || $stored === '' || !hash_equals($stored, hash('sha256', $key))) {
        return new WP_Error('py137_missing', 'گزارش پیدا نشد.', ['status' => 404]);
    }
    // A repeated report follows the first one, so its sender also hears when it is fixed.
    $original = (int) get_post_meta($id, '_py137_dup_of', true);
    return $original && get_post_status($original)==='private' && get_post_type($original) === PY137_TYPE ? $original : $id;
}

/** The official's photo after the repair, only for the citizen who filed the report. */
function py137_after_photo(WP_REST_Request $request) {
    $source = py137_own_report($request);
    if (is_wp_error($source)) { return $source; }
    if (get_post_meta($source,'_py137_status',true)!=='done') return new WP_Error('py137_missing','عکس نهایی در دسترس نیست.',['status'=>404]);
    $path = py137_photo_path($source, '_py137_after');
    if ($path === '') { return new WP_Error('py137_missing', 'عکسی ثبت نشده است.', ['status' => 404]); }
    py137_print_jpeg($path);
}

function py137_status(WP_REST_Request $request) {
    $source = py137_own_report($request);
    if (is_wp_error($source)) { return $source; }
    $status = (string) get_post_meta($source, '_py137_status', true);
    $response = new WP_REST_Response(['status' => isset(PY137_STATUSES[$status]) ? $status : 'new',
        'note' => (string) get_post_meta($source, '_py137_note', true),
        'after' => $status === 'done' && py137_photo_path($source, '_py137_after') !== ''], 200);
    $response->header('Cache-Control', 'no-store, private');
    return $response;
}

/** Counts one hit; true when the window's limit is already used up. */
function py137_limited($key, $limit, $seconds) {
    $key = 'py137_' . md5($key);
    $state = get_transient($key);
    if (!is_array($state) || $state['until'] <= time()) { $state = ['n' => 0, 'until' => time() + $seconds]; }
    if ($state['n'] >= $limit) { return true; }
    $state['n']++;
    set_transient($key, $state, max(1, $state['until'] - time()));
    return false;
}

function py137_create(WP_REST_Request $request) {
    if (!py137_settings()['enabled']) {
        return new WP_Error('py137_disabled', 'سامانه فعال نیست.', ['status' => 503]);
    }
    $request_id = (string) $request->get_param('request_id');
    if (!preg_match('/^[a-f0-9]{32}$/', $request_id)) {
        return new WP_Error('py137_invalid', 'درخواست معتبر نیست.', ['status' => 400]);
    }
    // The app repeats the same ID after a timeout: answer with the first report's code.
    $existing = get_posts(['post_type' => PY137_TYPE, 'post_status' => 'any', 'numberposts' => 1,
        'fields' => 'ids', 'meta_key' => '_py137_request', 'meta_value' => hash('sha256', $request_id)]);
    if ($existing) {
        return new WP_REST_Response(['code' => '137-' . $existing[0],
            'photo_saved' => (bool)py137_photo_path($existing[0]), 'duplicate' => (bool) get_post_meta($existing[0], '_py137_dup_of', true)], 200);
    }

    $ip = isset($_SERVER['REMOTE_ADDR']) ? (string) $_SERVER['REMOTE_ADDR'] : '';
    if (py137_limited('ip' . $ip, 10, HOUR_IN_SECONDS) || py137_limited('all', 300, HOUR_IN_SECONDS)) {
        return new WP_Error('py137_limited', 'تعداد گزارش‌ها زیاد است.', ['status' => 429]);
    }

    $category = py137_line($request, 'category', 60);
    $place = py137_line($request, 'place', 150);
    $details = py137_field($request, 'details', 500);
    $phone = py137_line($request, 'phone', 16);
    $name = py137_line($request, 'name', 60);
    $location = py137_location($request);
    if (!in_array($category, PY137_CATEGORIES, true) || $location === false || (!$location && mb_strlen($place) < 5) || mb_strlen($details) < 5 ||
        ($phone !== '' && !preg_match('/^\+?[0-9]{3,15}$/', $phone))) {
        return new WP_Error('py137_invalid', 'اطلاعات گزارش کامل نیست.', ['status' => 400]);
    }
    $duplicate_of = py137_find_duplicate($category, $place, $location);
    $photo = py137_store_photo($request->get_param('photo'));
    if ($request->get_param('photo') !== null && $photo === '') return new WP_Error('bad_photo','عکس ذخیره نشد. تصویر دیگری انتخاب کنید.', ['status'=>422]);
    $id = py137_insert(compact('category', 'place', 'details', 'name', 'phone', 'location', 'photo', 'duplicate_of')
        + ['request' => hash('sha256', $request_id)]);
    if (is_wp_error($id)) {
        return new WP_Error('py137_store', 'ذخیره گزارش انجام نشد.', ['status' => 500]);
    }
    return new WP_REST_Response(['code' => '137-' . $id, 'photo_saved' => $photo !== '', 'duplicate' => $duplicate_of > 0], 201);
}

/** Stores one checked report and queues it for the messengers. Returns its ID or WP_Error. */
function py137_insert($r) {
    ['category' => $category, 'place' => $place, 'details' => $details, 'name' => $name, 'phone' => $phone,
        'location' => $location, 'photo' => $photo, 'duplicate_of' => $duplicate_of] = $r;
    $text = "نوع: $category" . ($place === '' ? '' : "\nمحل: $place")
        . ($location ? "\nنقشه: https://maps.google.com/?q={$location[0]},{$location[1]}" : '')
        // Contact lines come before the free text, so a description cannot pass for them.
        . ($name === '' ? '' : "\nنام: $name") . ($phone === '' ? '' : "\nتماس: $phone")
        . "\nروش: " . (empty($r['sms']) ? 'اینترنت' : 'پیامک')
        . "\nشرح: $details" . ($duplicate_of ? "\nاحتمالاً تکرار گزارش 137-$duplicate_of" : '');
    $meta = ['_py137_request' => $r['request'], '_py137_category' => $category, '_py137_status' => 'new'];
    if ($location) { $meta['_py137_lat'] = $location[0]; $meta['_py137_lng'] = $location[1]; }
    if (mb_strlen($place) >= 5) { $meta['_py137_place'] = py137_place_key($category, $place); }
    if ($photo !== '') { $meta['_py137_photo'] = $photo; }
    if ($duplicate_of) { $meta['_py137_dup_of'] = $duplicate_of; }
    $id = wp_insert_post(wp_slash([
        'post_type' => PY137_TYPE, 'post_status' => 'private',
        'post_title' => $category . ' — ' . ($place === '' ? ($location ? 'موقعیت روی نقشه' : 'بدون محل') : mb_substr($place, 0, 60)), 'post_content' => $text,
        'meta_input' => $meta,
    ]), true);
    if (is_wp_error($id)) { return $id; }
    do_action('py4filed',$id);
    py137_queue($id);
    return $id;
}

/** Forwards after the reply is out: a slow messenger must not make the citizen wait or resend. */
function py137_queue($id) {
    $finish = '';
    foreach (['litespeed_finish_request', 'fastcgi_finish_request'] as $name) {
        if (function_exists($name)) { $finish = $name; break; }
    }
    if ($finish === '') {
        wp_schedule_single_event(time(), 'py137_forward', [$id, 1]);
        spawn_cron();
        return;
    }
    // WP-Cron can stall for a long time, so it is only the backup here.
    wp_schedule_single_event(time() + 5 * MINUTE_IN_SECONDS, 'py137_forward', [$id, 1]);
    add_action('shutdown', function () use ($id, $finish) {
        ignore_user_abort(true);
        $finish();
        do_action('py137_forward', $id, 1);
        wp_clear_scheduled_hook('py137_forward', [$id, 1]);
    }, 100);
}

function py137_digits($text) {
    return strtr($text, array_combine(
        ['۰', '۱', '۲', '۳', '۴', '۵', '۶', '۷', '۸', '۹', '٠', '١', '٢', '٣', '٤', '٥', '٦', '٧', '٨', '٩'],
        array_merge(range(0, 9), range(0, 9))));
}

/** Reads the app's SMS report, or free text starting with "137". Null for any other message. */
function py137_parse_sms($text) {
    $text = trim(mb_substr(sanitize_textarea_field($text), 0, 1500));
    if (!preg_match('/^(?:گزارش\s*)?(?:137|۱۳۷|١٣٧)(?![0-9۰-۹٠-٩])(?:\s*\(آزمایشی\))?[\s:،\-]*/u', $text, $m)) {
        // In a right-to-left message people also type the number last: "... 137".
        if (!preg_match('/^(.+?)[\s:،.\-]+(?:137|۱۳۷|١٣٧)[\s.!]*$/su', $text, $m)) { return null; }
        $rest = trim($m[1]);
    } else {
        $rest = trim(substr($text, strlen($m[0])));
    }
    // Panels may join the lines, so a field ends where the next label starts.
    $field = function ($name) use ($rest) {
        return preg_match('/(?:^|\s)' . $name . ':\s*(.*?)(?=\s(?:نوع|محل|نقشه|نام|شرح):|$)/su', $rest, $m)
            ? sanitize_text_field($m[1]) : '';
    };
    $plain = function ($v) { return str_replace(['ي', 'ك'], ['ی', 'ک'], $v); };
    $category = 'سایر';
    foreach (PY137_CATEGORIES as $known) {
        if ($plain($field('نوع')) === $plain($known)) { $category = $known; }
    }
    $location = null;
    if (preg_match('/[?&]q=(-?\d{1,2}(?:\.\d+)?),(-?\d{1,3}(?:\.\d+)?)/', py137_digits($field('نقشه')), $m)
        && abs((float) $m[1]) <= 90 && abs((float) $m[2]) <= 180) {
        $location = [round((float) $m[1], 6), round((float) $m[2], 6)];
    }
    // The description is the last field and is free text; it may itself contain a label.
    $details = preg_match('/(?:^|\s)شرح:\s*(.+)$/su', $rest, $m) ? $m[1] : $rest;
    $details = trim(mb_substr($details, 0, 500));
    if (mb_strlen($details) < 5) { return null; }
    return ['category' => $category, 'place' => trim(mb_substr($field('محل'), 0, 150)),
        'name' => trim(mb_substr($field('نام'), 0, 60)), 'details' => $details,
        'location' => $location];
}

/** 989121234567 and 9121234567 are shown the way people dial them. */
function py137_phone($value) {
    $digits = preg_replace('/[^0-9]/', '', py137_digits(is_string($value) ? $value : ''));
    return preg_match('/^(?:0098|98|0)?(9[0-9]{9})$/', $digits, $m) ? '0' . $m[1] : substr($digits, 0, 15);
}

/** The SMS panel only needs a short "OK"; anything else can switch the forwarding off. */
function py137_sms_ok() {
    nocache_headers();
    header('Content-Type: text/plain; charset=utf-8');
    echo 'OK';
    exit;
}

function py137_sms_in(WP_REST_Request $request) {
    $s = py137_settings();
    $ip = isset($_SERVER['REMOTE_ADDR']) ? (string) $_SERVER['REMOTE_ADDR'] : '';
    $key = $request->get_param('key');
    if (!$s['sms_in'] || $s['sms_key'] === '' || !is_string($key) || !hash_equals($s['sms_key'], $key)) {
        if (py137_limited('smskey' . $ip, 30, HOUR_IN_SECONDS)) {
            return new WP_Error('py137_limited', 'درخواست‌ها زیاد است.', ['status' => 429]);
        }
        return new WP_Error('py137_missing', 'پیدا نشد.', ['status' => 404]);
    }
    $body = $request->get_param('body');
    $from = py137_phone($request->get_param('from'));
    $proof='';
    if (is_string($body) && preg_match('/^گزارش\s+۱۳۷\s+PY([a-f0-9]{64})\s+/u',trim($body),$match)) {
        $proof=$match[1];
        $body="گزارش ۱۳۷\n".substr(trim($body),strlen($match[0]));
    }
    $report = is_string($body) ? py137_parse_sms($body) : null;
    // The same line also gets replies to the office's other messages: those are not ours.
    if ($report === null || strlen($from) < 3) { py137_sms_ok(); }
    // A repeated delivery of one SMS is one report. Keyed hash: the number cannot be recovered from it.
    $hash = hash_hmac('sha256', $from . '|' . trim($body) . '|' . gmdate('Y-m-d'), $s['sms_key']);
    if (get_posts(['post_type' => PY137_TYPE, 'post_status' => 'any', 'numberposts' => 1, 'fields' => 'ids',
        'meta_key' => '_py137_request', 'meta_value' => $hash])) { py137_sms_ok(); }
    // A dropped message still stays in the SMS panel's own inbox.
    if (py137_limited('from' . $from, 10, HOUR_IN_SECONDS) || py137_limited('all', 300, HOUR_IN_SECONDS)) { py137_sms_ok(); }
    $place = $report['place'];
    $known = $report['location'] || mb_strlen($place) >= 5;
    $id = py137_insert($report + ['phone' => $from, 'photo' => '', 'request' => $hash, 'sms' => true,
        'duplicate_of' => $known ? py137_find_duplicate($report['category'], $place, $report['location']) : 0]);
    if (is_wp_error($id)) { return new WP_Error('py137_store', 'ذخیره گزارش انجام نشد.', ['status' => 500]); }
    if ($proof!=='') add_post_meta($id,'_py137_sms_proof',$proof,true);
    py137_sms_ok();
}

/** Returns true only when the messenger itself confirmed the message. */
function py137_send($service, $chat, $text, $settings, $extra = []) {
    $token = py137_token($service, $settings);
    if ($service === 'bale') {
        $url = 'https://tapi.bale.ai/bot' . $token . '/sendMessage';
    } else {
        $url = 'https://eitaayar.ir/api/' . $token . '/sendMessage';
    }
    if ($token === '') { return false; }
    $response = wp_remote_post($url, ['timeout' => 10, 'body' => ['chat_id' => $chat, 'text' => $text] + $extra]);
    if (is_wp_error($response)) { return false; }
    $data = json_decode(wp_remote_retrieve_body($response), true);
    return is_array($data) && !empty($data['ok']);
}

/** People and groups that wrote to the plugin's own Bale bot in the last day: [[id, name], …], or null on failure. */
function py137_bale_chats($data) {
    if (!is_array($data) || empty($data['ok']) || !is_array($data['result'] ?? null)) { return null; }
    $out = [];
    foreach ($data['result'] as $update) {
        $chat = $update['message']['chat'] ?? null;
        if (!is_array($chat) || !preg_match('/^-?[0-9]{1,20}$/', (string) ($chat['id'] ?? ''))) { continue; }
        $name = trim(($chat['title'] ?? '') . ' ' . ($chat['first_name'] ?? '') . ' ' . ($chat['last_name'] ?? ''));
        $out[(string) $chat['id']] = [(string) $chat['id'], $name === '' ? 'بدون نام' : mb_substr($name, 0, 60)];
    }
    return array_values($out);
}

/** Returns true only when the messenger confirmed the photo; it also stays in the site's admin panel. */
function py137_send_photo($service, $chat, $caption, $path, $settings) {
    $token = py137_token($service, $settings);
    if ($token === '') { return false; }
    [$url, $field] = $service === 'bale'
        ? ['https://tapi.bale.ai/bot' . $token . '/sendPhoto', 'photo']
        : ['https://eitaayar.ir/api/' . $token . '/sendFile', 'file'];
    $boundary = 'py137' . bin2hex(random_bytes(12));
    $body = '';
    foreach (['chat_id' => $chat, 'caption' => $caption] as $name => $value) {
        $body .= "--$boundary\r\nContent-Disposition: form-data; name=\"$name\"\r\n\r\n$value\r\n";
    }
    $body .= "--$boundary\r\nContent-Disposition: form-data; name=\"$field\"; filename=\"report.jpg\"\r\n"
        . "Content-Type: image/jpeg\r\n\r\n" . file_get_contents($path) . "\r\n--$boundary--\r\n";
    $response = wp_remote_post($url, ['timeout' => 20, 'body' => $body,
        'headers' => ['Content-Type' => 'multipart/form-data; boundary=' . $boundary]]);
    if (is_wp_error($response)) { return false; }
    $data = json_decode(wp_remote_retrieve_body($response), true);
    return is_array($data) && !empty($data['ok']);
}

/** Buttons under a report in Bale; only when the plugin's own bot reports taps back to this site. */
function py137_buttons($service, $id, $settings) {
    if ($service !== 'bale' || $settings['bale_token'] === '' || $settings['bale_hook'] === '') { return []; }
    return ['reply_markup' => json_encode(['inline_keyboard' => [[
        ['text' => 'در حال بررسی', 'callback_data' => "py137:review:$id"],
        ['text' => 'انجام شد', 'callback_data' => "py137:done:$id"],
    ]]], JSON_UNESCAPED_UNICODE)];
}

/** Changes the status and keeps the times the dashboard needs. False when nothing changed. */
function py137_set_status($id, $status) {
    if (!isset(PY137_STATUSES[$status]) || get_post_meta($id, '_py137_status', true) === $status) { return false; }
    update_post_meta($id, '_py137_status', $status);
    if (in_array($status, ['done', 'rejected'], true)) {
        update_post_meta($id, '_py137_closed_at', time());
    } else {
        delete_post_meta($id, '_py137_closed_at');
    }
    return true;
}

/** One call of the plugin's own Bale bot. Returns the decoded answer, or null. */
function py137_bale_call($method, $body, $token) {
    $response = wp_remote_post('https://tapi.bale.ai/bot' . $token . '/' . $method, ['timeout' => 10, 'body' => $body]);
    $data = is_wp_error($response) ? null : json_decode(wp_remote_retrieve_body($response), true);
    return is_array($data) && !empty($data['ok']) ? $data : null;
}

/** Downloads one Bale photo that is not larger than the site accepts. Returns its bytes or ''. */
function py137_bale_file($file_id, $token) {
    $data = py137_bale_call('getFile', ['file_id' => $file_id], $token);
    $path = is_array($data) ? (string) ($data['result']['file_path'] ?? '') : '';
    if (!preg_match('~^[A-Za-z0-9_\-./:]{1,300}$~', $path) || strpos($path, '..') !== false) { return ''; }
    $response = wp_remote_get('https://tapi.bale.ai/file/bot' . $token . '/' . ltrim($path, '/'),
        ['timeout' => 20, 'redirection' => 0, 'limit_response_size' => PY137_MAX_PHOTO + 1]);
    return is_wp_error($response) ? '' : (string) wp_remote_retrieve_body($response);
}

/** May this Bale chat handle this report? Only people the admin made responsible for its kind. */
function py137_may_handle($chat, $id, $settings) {
    if (get_post_type($id) !== PY137_TYPE) { return false; }
    $kind = (string) get_post_meta($id, '_py137_category', true);
    return in_array(['bale', $chat], py137_recipients_for($settings['recipients'], $kind), true);
}

function py137_bale_in(WP_REST_Request $request) {
    $s = py137_settings();
    if ($s['bale_token'] === '' || $s['bale_hook'] === '' || !hash_equals($s['bale_hook'], (string) $request['key'])) {
        return new WP_Error('py137_missing', 'پیدا نشد.', ['status' => 404]);
    }
    $update = $request->get_json_params();
    if (is_array($update)) { py137_bale_update($update, $s); }
    // Always accepted: an error here would make Bale repeat the same update.
    return new WP_REST_Response(['ok' => true], 200);
}

/** A tapped button or a photo sent by an official. */
function py137_bale_update($update, $s) {
    $tap = $update['callback_query'] ?? null;
    if (is_array($tap)) {
        $chat = (string) ($tap['message']['chat']['id'] ?? $tap['from']['id'] ?? '');
        $answer = 'این دکمه دیگر معتبر نیست.';
        $changed = false;
        if (preg_match('/^py137:(review|done):([0-9]{1,12})$/', (string) ($tap['data'] ?? ''), $m)) {
            $id = (int) $m[2];
            if (py137_may_handle($chat, $id, $s)) {
                $changed = py137_set_status($id, $m[1]);
                $answer = ($changed ? 'ثبت شد: ' : 'قبلاً ثبت شده بود: ') . PY137_STATUSES[$m[1]];
            } else {
                $answer = 'شما مسئول این گزارش نیستید.';
            }
        }
        py137_bale_call('answerCallbackQuery', ['callback_query_id' => (string) ($tap['id'] ?? ''), 'text' => $answer], $s['bale_token']);
        if ($changed) {
            py137_send('bale', $chat, "گزارش 137-$id: " . PY137_STATUSES[$m[1]]
                . "\nشهروند این وضعیت را در پیام‌یار می‌بیند." . ($m[1] === 'done'
                    ? "\nبرای عکس بعد از تعمیر، عکس را در پاسخ به همین پیام بفرستید." : ''), $s);
        }
        return;
    }
    $message = $update['message'] ?? null;
    if (!is_array($message)) { return; }
    py137_remember_chat($message);
    $photos = $message['photo'] ?? null;
    if (!is_array($photos) || !$photos) { return; }
    $chat = (string) ($message['chat']['id'] ?? '');
    $known = array_filter(py137_recipients($s['recipients']), function ($r) use ($chat) { return $r === ['bale', $chat]; });
    if (!$known) { return; }
    $reply = is_array($message['reply_to_message'] ?? null) ? $message['reply_to_message'] : [];
    $id = 0;
    foreach ([$message['caption'] ?? '', $reply['text'] ?? '', $reply['caption'] ?? ''] as $text) {
        // The report's own code is always before the citizen's words.
        if (is_string($text) && preg_match('/137-([0-9]{1,12})/', py137_digits($text), $m)) { $id = (int) $m[1]; break; }
    }
    if (!$id) {
        py137_send('bale', $chat, 'برای ثبت عکس بعد از تعمیر، آن را در پاسخ به پیام همان گزارش بفرستید یا کد گزارش (مثل 137-25) را زیر عکس بنویسید.', $s);
        return;
    }
    if (!py137_may_handle($chat, $id, $s)) {
        py137_send('bale', $chat, "گزارش 137-$id پیدا نشد یا به شما ارجاع نشده است.", $s);
        return;
    }
    $best = null;
    foreach ($photos as $photo) {
        if (!is_array($photo) || !is_string($photo['file_id'] ?? null)) { continue; }
        $w = (int) ($photo['width'] ?? 0);
        if ($w > 2000 || (int) ($photo['height'] ?? 0) > 2000 || (int) ($photo['file_size'] ?? 0) > PY137_MAX_PHOTO) { continue; }
        if ($best === null || $w > (int) ($best['width'] ?? 0)) { $best = $photo; }
    }
    // Bale repeats an update it got no quick answer for.
    $mark = md5((string) ($best['file_unique_id'] ?? $best['file_id'] ?? ''));
    if ($best && get_post_meta($id, '_py137_after_mark', true) === $mark) { return; }
    $name = $best ? py137_store_jpeg(py137_bale_file($best['file_id'], $s['bale_token'])) : '';
    if ($name === '') {
        py137_send('bale', $chat, "عکس گزارش 137-$id ذخیره نشد؛ دوباره به‌صورت عکس معمولی (نه فایل) بفرستید.", $s);
        return;
    }
    $old = py137_photo_path($id, '_py137_after');
    update_post_meta($id, '_py137_after', $name);
    update_post_meta($id, '_py137_after_mark', $mark);
    if ($old !== '') { wp_delete_file($old); }
    py137_set_status($id, 'done');
    py137_send('bale', $chat, "عکس بعد از تعمیر برای گزارش 137-$id ثبت شد و وضعیت آن «رفع شد» است.", $s);
}

/** The last people who wrote to the bot: with a webhook, getUpdates no longer lists them. */
function py137_remember_chat($message) {
    $found = py137_bale_chats(['ok' => true, 'result' => [['message' => $message]]]);
    if (!$found) { return; }
    $old = get_option(PY137_CHATS, []);
    $list = is_array($old) ? $old : [];
    if (in_array($found[0], $list, true)) { return; }
    $list = array_filter($list, function ($c) use ($found) { return $c[0] !== $found[0][0]; });
    array_unshift($list, $found[0]);
    update_option(PY137_CHATS, array_slice(array_values($list), 0, 20), false);
}

add_action('py137_forward', function ($id, $try) {
    $post = get_post($id);
    if (!$post || $post->post_type !== PY137_TYPE) { return; }
    $settings = py137_settings();
    $done = get_post_meta($id, '_py137_done', true);
    $done = is_array($done) ? $done : [];
    $photo_done = get_post_meta($id, '_py137_photo_done', true);
    $photo_done = is_array($photo_done) ? $photo_done : [];
    $path = py137_photo_path($id);
    $failed = [];
    $kind = (string) get_post_meta($id, '_py137_category', true);
    foreach (py137_recipients_for($settings['recipients'], $kind) as [$service, $chat]) {
        $key = $service . ':' . $chat;
        // Text and photo are tracked apart: a lost photo is retried without repeating the text.
        if (in_array($key, $done, true)) {
            // Already has the text.
        } elseif (py137_send($service, $chat, "گزارش ۱۳۷ شهرداری بشرویه\nکد: 137-$id\n" . preg_replace('/^(نام|تماس):[^\n]*\n/m','',$post->post_content), $settings,
            py137_buttons($service, $id, $settings))) {
            $done[] = $key;
            update_post_meta($id, '_py137_done', $done);
        } else {
            $failed[] = $key;
            continue;
        }
        if ($path === '' || in_array($key, $photo_done, true)) { continue; }
        if (py137_send_photo($service, $chat, "عکس گزارش 137-$id", $path, $settings)) {
            $photo_done[] = $key;
            update_post_meta($id, '_py137_photo_done', $photo_done);
        } else {
            $failed[] = $key . ' (عکس)';
        }
    }
    update_post_meta($id, '_py137_failed', $failed);
    if ($failed && $try < PY137_MAX_TRIES) {
        wp_schedule_single_event(time() + 5 * MINUTE_IN_SECONDS * $try, 'py137_forward', [$id, $try + 1]);
    }
}, 10, 2);

add_filter('manage_' . PY137_TYPE . '_posts_columns', function ($columns) {
    $columns['py137_status'] = 'وضعیت';
    $columns['py137'] = 'ارسال به مسئولان';
    return $columns;
});
add_action('manage_' . PY137_TYPE . '_posts_custom_column', function ($column, $id) {
    if ($column === 'py137_status') {
        $status = (string) get_post_meta($id, '_py137_status', true);
        echo esc_html(PY137_STATUSES[$status] ?? PY137_STATUSES['new']);
        $original = (int) get_post_meta($id, '_py137_dup_of', true);
        if ($original) { echo '<br>' . esc_html('تکرار 137-' . $original); }
        return;
    }
    if ($column !== 'py137') { return; }
    $done = (array) (get_post_meta($id, '_py137_done', true) ?: []);
    $failed = (array) (get_post_meta($id, '_py137_failed', true) ?: []);
    echo esc_html('موفق: ' . count($done) . ' / ناموفق: ' . count($failed));
    if ($failed) { echo '<br><code dir="ltr">' . esc_html(implode(', ', $failed)) . '</code>'; }
}, 10, 2);

add_action('add_meta_boxes_' . PY137_TYPE, function () {
    add_meta_box('py137_box', 'رسیدگی به گزارش', 'py137_box', PY137_TYPE, 'side', 'high');
});

function py137_box($post) {
    $status = (string) get_post_meta($post->ID, '_py137_status', true);
    $original = (int) get_post_meta($post->ID, '_py137_dup_of', true);
    wp_nonce_field('py137_box_' . $post->ID, 'py137_nonce');
    if ($original) {
        echo '<p>' . esc_html("تکرار گزارش 137-$original است؛ شهروند وضعیت همان گزارش را می‌بیند.") . ' <a href="'
            . esc_url(admin_url('post.php?action=edit&post=' . $original)) . '">باز کردن</a></p>';
    }
    echo '<p><label>وضعیت<br><select name="py137_status" style="width:100%">';
    foreach (PY137_STATUSES as $key => $label) {
        echo '<option value="' . esc_attr($key) . '" ' . selected($status, $key, false) . '>' . esc_html($label) . '</option>';
    }
    echo '</select></label></p><p><label>توضیح برای شهروند (در برنامه دیده می‌شود)<br><textarea name="py137_note" rows="3" maxlength="300" style="width:100%">'
        . esc_textarea((string) get_post_meta($post->ID, '_py137_note', true)) . '</textarea></label></p>';
    if (py137_photo_path($post->ID) !== '') {
        $url = wp_nonce_url(admin_url('admin-post.php?action=py137_photo&id=' . $post->ID), 'py137_photo_' . $post->ID);
        echo '<p><a href="' . esc_url($url) . '" target="_blank" rel="noopener"><img alt="عکس گزارش" style="max-width:100%" src="' . esc_url($url) . '"></a></p>';
    }
    if (py137_photo_path($post->ID, '_py137_after') !== '') {
        $url = wp_nonce_url(admin_url('admin-post.php?action=py137_photo&after=1&id=' . $post->ID), 'py137_photo_' . $post->ID);
        echo '<p><strong>بعد از تعمیر</strong><br><a href="' . esc_url($url) . '" target="_blank" rel="noopener"><img alt="عکس بعد از تعمیر" style="max-width:100%" src="' . esc_url($url) . '"></a></p>';
    }
}

add_action('save_post_' . PY137_TYPE, function ($id) {
    if (!isset($_POST['py137_nonce'], $_POST['py137_status']) || !current_user_can('manage_options')
        || !wp_verify_nonce(sanitize_text_field(wp_unslash($_POST['py137_nonce'])), 'py137_box_' . $id)) { return; }
    $status = sanitize_key(wp_unslash($_POST['py137_status']));
    py137_set_status($id, $status);
    $note = sanitize_textarea_field(wp_unslash($_POST['py137_note'] ?? ''));
    update_post_meta($id, '_py137_note', wp_slash(mb_substr($note, 0, 300)));
});

add_action('admin_menu', function () {
    add_submenu_page('edit.php?post_type=' . PY137_TYPE, 'داشبورد ۱۳۷', 'داشبورد', 'manage_options',
        'py137-dashboard', 'py137_dashboard_page');
    add_submenu_page('edit.php?post_type=' . PY137_TYPE, 'تنظیمات ۱۳۷', 'تنظیمات', 'manage_options',
        'py137-settings', 'py137_settings_page');
});

require __DIR__ . '/dashboard.php';

/** Connects or disconnects the buttons of the plugin's own bot. Returns a line for the admin, or ''. */
function py137_sync_hook(&$s, $before, $wanted) {
    $moved = $before['bale_hook'] !== '' && $before['bale_token'] !== $s['bale_token'];
    if ($before['bale_hook'] !== '' && $before['bale_token'] !== '' && ($moved || !$wanted)) {
        py137_bale_call('deleteWebhook', [], $before['bale_token']);
    }
    $s['bale_hook'] = '';
    if (!$wanted) { return ''; }
    if ($s['bale_token'] === '') { return 'برای دکمه‌های بله، توکن رباتِ جداگانهٔ همین سامانه لازم است؛ ربات مشترک سایت تغییر داده نمی‌شود.'; }
    $key = $before['bale_hook'] !== '' && !$moved ? $before['bale_hook'] : bin2hex(random_bytes(20));
    if (!py137_bale_call('setWebhook', ['url' => rest_url('payamyar-137/v1/bale/' . $key)], $s['bale_token'])) {
        return 'بله اتصال دکمه‌ها را نپذیرفت؛ توکن و باز بودن سایت با https را بررسی کنید.';
    }
    $s['bale_hook'] = $key;
    return 'دکمه‌های بله فعال شد؛ زیر گزارش‌های تازه دیده می‌شوند.';
}

function py137_settings_page() {
    if (!current_user_can('manage_options')) { return; }
    $s = py137_settings();
    if (isset($_POST['py137_save'])) {
        check_admin_referer('py137_save');
        $in = wp_unslash($_POST);
        $before = $s;
        $s['enabled'] = empty($in['enabled']) ? 0 : 1;
        $s['sms_in'] = empty($in['sms_in']) ? 0 : 1;
        $s['site_bale'] = empty($in['site_bale']) ? 0 : 1;
        if (($s['sms_in'] && $s['sms_key'] === '') || !empty($in['new_sms_key'])) { $s['sms_key'] = bin2hex(random_bytes(20)); }
        $number = preg_replace('/[^0-9+]/', '', (string) ($in['sms_number'] ?? ''));
        $s['sms_number'] = preg_match('/^\+?[0-9]{3,15}$/', $number) ? $number : '';
        foreach (['bale_token', 'eitaa_token'] as $key) {
            // Tokens are never printed back; an empty box keeps the stored one.
            $token = preg_replace('/[^A-Za-z0-9:_\-]/', '', (string) ($in[$key] ?? ''));
            if ($token !== '') { $s[$key] = $token; }
            if (!empty($in['clear_' . $key])) { $s[$key] = ''; }
        }
        $s['recipients'] = sanitize_textarea_field((string) ($in['recipients'] ?? ''));
        $hook_note = py137_sync_hook($s, $before, !empty($in['bale_buttons']));
        update_option(PY137_OPTION, $s, false);
        echo '<div class="notice notice-success"><p>ذخیره شد.</p></div>';
        if ($hook_note !== '') { echo '<div class="notice notice-' . ($s['bale_hook'] === '' ? 'error' : 'info') . '"><p>' . esc_html($hook_note) . '</p></div>'; }
        foreach (preg_split('/\R/', $s['recipients']) as $line) {
            if (strpos($line, '|') !== false && py137_recipients($line) && !py137_line_kinds($line)) {
                echo '<div class="notice notice-warning"><p>' . esc_html('نوع خرابی این خط شناخته نشد و همهٔ گزارش‌ها برایش می‌رود: ' . $line) . '</p></div>';
            }
        }
        if (!empty($in['find_chats'])) {
            // Only the plugin's own bot: reading the site bot's messages could disturb its other uses.
            $answer = $s['bale_token'] === '' || $s['bale_hook'] !== '' ? null : wp_remote_get('https://tapi.bale.ai/bot' . $s['bale_token'] . '/getUpdates', ['timeout' => 10]);
            $chats = $answer === null || is_wp_error($answer) ? null : py137_bale_chats(json_decode(wp_remote_retrieve_body($answer), true));
            if ($s['bale_hook'] !== '') { $chats = (array) get_option(PY137_CHATS, []); }
            $lines = $chats === null ? ['پاسخی از ربات نیامد؛ توکن ربات بله را در همین صفحه بررسی کنید.']
                : ($chats ? array_map(function ($c) { return 'bale:' . $c[0] . ' — ' . $c[1]; }, $chats)
                    : ['هنوز کسی به ربات پیام نداده است. یک پیام به ربات بفرستید و دوباره بزنید.']);
            echo '<div class="notice notice-info"><p>' . implode('<br>', array_map('esc_html', $lines)) . '</p></div>';
        }
        if (!empty($in['test'])) {
            foreach (py137_recipients($s['recipients']) as [$service, $chat]) {
                $ok = py137_send($service, $chat, 'پیام آزمایشی سامانه ۱۳۷ پیام‌یار', $s);
                echo '<div class="notice notice-' . ($ok ? 'success' : 'error') . '"><p>'
                    . esc_html($service . ':' . $chat . ' — ' . ($ok ? 'رسید' : 'نرسید')) . '</p></div>';
            }
        }
    }
    ?>
    <div class="wrap"><h1>تنظیمات سامانه ۱۳۷ شهرداری بشرویه</h1>
    <form method="post"><?php wp_nonce_field('py137_save'); ?>
    <table class="form-table">
      <tr><th>فعال</th><td><label><input type="checkbox" name="enabled" value="1" <?php checked($s['enabled'], 1); ?>> دریافت گزارش اینترنتی</label></td></tr>
      <tr><th>شماره دریافت پیامک</th><td><input dir="ltr" name="sms_number" value="<?php echo esc_attr($s['sms_number']); ?>">
        <p class="description">این شماره عمومی است و در برنامه به کاربر نشان داده می‌شود.</p></td></tr>
      <tr><th>اعلان گزارش پیامکی</th><td><label><input type="checkbox" name="sms_in" value="1" <?php checked($s['sms_in'], 1); ?>> پیامک‌های رسیده به این خط را به گیرندگان بله و ایتا بفرست</label>
        <?php if ($s['sms_in'] && $s['sms_key'] !== '') : ?>
        <p><input dir="ltr" readonly style="width:100%" onclick="this.select()" value="<?php echo esc_attr(rest_url('payamyar-137/v1/sms') . '?key=' . $s['sms_key'] . '&to=$TO$&from=$FROM$&body=$TEXT$'); ?>"></p>
        <p class="description">این آدرس محرمانه را در پنل ملی پیامک، «تنظیمات ← انتقال ترافیک»، برای همین خط ثبت کنید. فقط پیامک‌هایی که با «گزارش ۱۳۷» یا «۱۳۷» شروع یا با «۱۳۷» تمام شوند ثبت می‌شوند. شماره فرستنده در پیام به گیرندگان می‌آید؛ فقط افراد مسئول را گیرنده کنید.</p>
        <label><input type="checkbox" name="new_sms_key" value="1"> ساخت آدرس تازه (آدرس قبلی از کار می‌افتد)</label>
        <?php endif; ?></td></tr>
      <tr><th>ربات بله سایت</th><td><label><input type="checkbox" name="site_bale" value="1" <?php checked($s['site_bale'], 1); ?>> اگر توکن زیر خالی است، از ربات بله‌ای که در تنظیمات سایت ثبت شده استفاده کن</label></td></tr>
      <?php foreach (['bale_token' => 'توکن ربات بله', 'eitaa_token' => 'توکن ایتایار'] as $key => $label) : ?>
      <tr><th><?php echo esc_html($label); ?></th><td><input dir="ltr" type="password" autocomplete="new-password" name="<?php echo esc_attr($key); ?>"
        placeholder="<?php echo $s[$key] === '' ? 'تنظیم نشده' : 'ذخیره شده'; ?>">
        <label><input type="checkbox" name="clear_<?php echo esc_attr($key); ?>" value="1"> حذف</label></td></tr>
      <?php endforeach; ?>
      <tr><th>دکمه‌های بله</th><td><label><input type="checkbox" name="bale_buttons" value="1" <?php checked($s['bale_hook'] !== ''); ?>> زیر هر گزارش دکمه‌های «در حال بررسی» و «انجام شد» بگذار و عکس بعد از تعمیر را از بله بگیر</label>
        <p class="description">به توکن ربات جداگانهٔ همین سامانه نیاز دارد. اگر آن ربات جای دیگری هم استفاده می‌شود، روشن نکنید؛ پیام‌هایش از آن به بعد به این سایت می‌آید.</p></td></tr>
      <tr><th>گیرندگان</th><td><textarea dir="ltr" name="recipients" rows="8" cols="50" placeholder="bale:123456789&#10;eitaa:my_channel"><?php echo esc_textarea($s['recipients']); ?></textarea>
        <p class="description">هر گیرنده در یک خط. افزودن یا حذف هر خط، دسترسی آن فرد یا گروه را می‌دهد یا می‌گیرد (حداکثر ۲۰).</p>
        <p class="description">ارجاع خودکار: نوع خرابی را پس از «|» بنویسید تا فقط همان‌ها برایش برود. خط بدون نوع، همه را می‌گیرد. اگر نوعی مسئول نداشته باشد، برای همه می‌رود.<br>
        <code dir="rtl">bale:123456789 | روشنایی</code><br><code dir="rtl">bale:987654321 | زباله، فضای سبز</code><br>
        نوع‌ها: <?php echo esc_html(implode(' / ', PY137_CATEGORIES)); ?></p>
        <label><input type="checkbox" name="find_chats" value="1"> پس از ذخیره، شناسه کسانی را که به ربات بله پیام داده‌اند نشان بده</label></td></tr>
      <tr><th>آزمایش</th><td><label><input type="checkbox" name="test" value="1"> پس از ذخیره، به همه گیرندگان پیام آزمایشی بفرست</label></td></tr>
    </table>
    <p><button class="button button-primary" name="py137_save" value="1">ذخیره</button></p>
    </form></div>
    <?php
}
