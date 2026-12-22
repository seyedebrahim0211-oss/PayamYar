<?php
/**
 * Plugin Name: PayamYar 137 (Trial)
 * Description: دریافت گزارش‌های آزمایشی سامانه ۱۳۷ از پیام‌یار و ارسال آن به بله و ایتا برای افرادی که مدیر تعیین می‌کند.
 * Version: 0.1.0
 * Requires at least: 5.8
 * Requires PHP: 7.4
 */
if (!defined('ABSPATH')) { exit; }

const PY137_OPTION = 'py137_settings';
const PY137_TYPE = 'py137_report';
const PY137_MAX_TRIES = 5;
const PY137_MAX_PHOTO = 1536000; // bytes, after base64 decoding
const PY137_NEAR_METERS = 50;
const PY137_CATEGORIES = ['آسفالت و چالهٔ معبر', 'روشنایی', 'زباله و نظافت', 'آب‌گرفتگی و جوی',
    'فضای سبز', 'تابلو و ترافیک', 'سایر'];
const PY137_STATUSES = ['new' => 'ثبت شد', 'review' => 'در حال بررسی', 'done' => 'رفع شد', 'rejected' => 'رد شد'];

function py137_settings() {
    return wp_parse_args(get_option(PY137_OPTION, []), [
        'enabled' => 0, 'sms_number' => '', 'bale_token' => '', 'eitaa_token' => '', 'recipients' => '',
    ]);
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
            return ['enabled' => (bool) $s['enabled'], 'sms_number' => $s['enabled'] ? $s['sms_number'] : ''];
        },
    ]);
    // Public on purpose: citizens have no account. Protected by validation and rate limits.
    register_rest_route('payamyar-137/v1', '/reports', [
        'methods' => 'POST', 'permission_callback' => '__return_true', 'callback' => 'py137_create',
    ]);
    // Codes are easy to guess, so the status needs the report's own 128-bit key.
    register_rest_route('payamyar-137/v1', '/reports/(?P<id>\d+)', [
        'methods' => 'GET', 'permission_callback' => '__return_true', 'callback' => 'py137_status',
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

/** Stores a freshly drawn copy, never the uploaded bytes. Returns the file name or ''. */
function py137_store_photo($base64) {
    if (!is_string($base64) || $base64 === '' || strlen($base64) > PY137_MAX_PHOTO * 4 / 3 + 4
        || !function_exists('imagecreatefromstring')) { return ''; }
    $bytes = base64_decode($base64, true);
    if ($bytes === false) { return ''; }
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

function py137_photo_path($id) {
    $name = (string) get_post_meta($id, '_py137_photo', true);
    if (!preg_match('/^[a-f0-9]{48}\.jpg$/', $name)) { return ''; }
    $path = trailingslashit(wp_upload_dir()['basedir']) . 'payamyar-137/' . $name;
    return is_file($path) ? $path : '';
}

add_action('before_delete_post', function ($id) {
    if (get_post_type($id) === PY137_TYPE && ($path = py137_photo_path($id)) !== '') { wp_delete_file($path); }
});

add_action('admin_post_py137_photo', function () {
    $id = isset($_GET['id']) ? absint($_GET['id']) : 0;
    check_admin_referer('py137_photo_' . $id);
    $path = current_user_can('manage_options') && get_post_type($id) === PY137_TYPE ? py137_photo_path($id) : '';
    if ($path === '') { wp_die('عکس در دسترس نیست.', '', ['response' => 404]); }
    nocache_headers();
    header('Content-Type: image/jpeg');
    header('X-Content-Type-Options: nosniff');
    header('Content-Length: ' . filesize($path));
    readfile($path);
    exit;
});

function py137_status(WP_REST_Request $request) {
    $ip = isset($_SERVER['REMOTE_ADDR']) ? (string) $_SERVER['REMOTE_ADDR'] : '';
    if (py137_limited('status' . $ip, 300, HOUR_IN_SECONDS)) {
        return new WP_Error('py137_limited', 'درخواست‌ها زیاد است.', ['status' => 429]);
    }
    $id = absint($request['id']);
    $key = (string) $request->get_header('x_payamyar_report');
    $stored = get_post_type($id) === PY137_TYPE ? (string) get_post_meta($id, '_py137_request', true) : '';
    // One answer for "no such report" and "wrong key": nothing can be learned by guessing.
    if (!preg_match('/^[a-f0-9]{32}$/', $key) || $stored === '' || !hash_equals($stored, hash('sha256', $key))) {
        return new WP_Error('py137_missing', 'گزارش پیدا نشد.', ['status' => 404]);
    }
    // A repeated report follows the first one, so its sender also hears when it is fixed.
    $original = (int) get_post_meta($id, '_py137_dup_of', true);
    $source = $original && get_post_type($original) === PY137_TYPE ? $original : $id;
    $status = (string) get_post_meta($source, '_py137_status', true);
    $response = new WP_REST_Response(['status' => isset(PY137_STATUSES[$status]) ? $status : 'new',
        'note' => (string) get_post_meta($source, '_py137_note', true)], 200);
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
            'duplicate' => (bool) get_post_meta($existing[0], '_py137_dup_of', true)], 200);
    }

    $ip = isset($_SERVER['REMOTE_ADDR']) ? (string) $_SERVER['REMOTE_ADDR'] : '';
    if (py137_limited('ip' . $ip, 10, HOUR_IN_SECONDS) || py137_limited('all', 300, HOUR_IN_SECONDS)) {
        return new WP_Error('py137_limited', 'تعداد گزارش‌ها زیاد است.', ['status' => 429]);
    }

    $category = py137_line($request, 'category', 60);
    $place = py137_line($request, 'place', 150);
    $details = py137_field($request, 'details', 500);
    $phone = py137_line($request, 'phone', 16);
    $location = py137_location($request);
    if (!in_array($category, PY137_CATEGORIES, true) || $location === false || (!$location && mb_strlen($place) < 5) || mb_strlen($details) < 5 ||
        ($phone !== '' && !preg_match('/^\+?[0-9]{3,15}$/', $phone))) {
        return new WP_Error('py137_invalid', 'اطلاعات گزارش کامل نیست.', ['status' => 400]);
    }
    $duplicate_of = py137_find_duplicate($category, $place, $location);
    $photo = py137_store_photo($request->get_param('photo'));
    $text = "نوع: $category" . ($place === '' ? '' : "\nمحل: $place")
        . ($location ? "\nنقشه: https://maps.google.com/?q={$location[0]},{$location[1]}" : '')
        . "\nشرح: $details" . ($phone === '' ? '' : "\nتماس: $phone")
        . ($duplicate_of ? "\nاحتمالاً تکرار گزارش 137-$duplicate_of" : '');
    $meta = ['_py137_request' => hash('sha256', $request_id), '_py137_category' => $category, '_py137_status' => 'new'];
    if ($location) { $meta['_py137_lat'] = $location[0]; $meta['_py137_lng'] = $location[1]; }
    if (mb_strlen($place) >= 5) { $meta['_py137_place'] = py137_place_key($category, $place); }
    if ($photo !== '') { $meta['_py137_photo'] = $photo; }
    if ($duplicate_of) { $meta['_py137_dup_of'] = $duplicate_of; }
    $id = wp_insert_post(wp_slash([
        'post_type' => PY137_TYPE, 'post_status' => 'private',
        'post_title' => $category . ' — ' . ($place === '' ? 'موقعیت روی نقشه' : mb_substr($place, 0, 60)), 'post_content' => $text,
        'meta_input' => $meta,
    ]), true);
    if (is_wp_error($id)) {
        return new WP_Error('py137_store', 'ذخیره گزارش انجام نشد.', ['status' => 500]);
    }
    // Forward in the background: a slow messenger must not make the citizen wait or resend.
    wp_schedule_single_event(time(), 'py137_forward', [$id, 1]);
    spawn_cron();
    return new WP_REST_Response(['code' => '137-' . $id, 'duplicate' => $duplicate_of > 0], 201);
}

/** Returns true only when the messenger itself confirmed the message. */
function py137_send($service, $chat, $text, $settings) {
    if ($service === 'bale') {
        $token = $settings['bale_token'];
        $url = 'https://tapi.bale.ai/bot' . $token . '/sendMessage';
    } else {
        $token = $settings['eitaa_token'];
        $url = 'https://eitaayar.ir/api/' . $token . '/sendMessage';
    }
    if ($token === '') { return false; }
    $response = wp_remote_post($url, ['timeout' => 10, 'body' => ['chat_id' => $chat, 'text' => $text]]);
    if (is_wp_error($response)) { return false; }
    $data = json_decode(wp_remote_retrieve_body($response), true);
    return is_array($data) && !empty($data['ok']);
}

/** Best effort after the text was delivered; the photo also stays in the site's admin panel. */
function py137_send_photo($service, $chat, $caption, $path, $settings) {
    $token = $settings[$service === 'bale' ? 'bale_token' : 'eitaa_token'];
    if ($token === '') { return; }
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
    wp_remote_post($url, ['timeout' => 20, 'body' => $body,
        'headers' => ['Content-Type' => 'multipart/form-data; boundary=' . $boundary]]);
}

add_action('py137_forward', function ($id, $try) {
    $post = get_post($id);
    if (!$post || $post->post_type !== PY137_TYPE) { return; }
    $settings = py137_settings();
    $done = get_post_meta($id, '_py137_done', true);
    $done = is_array($done) ? $done : [];
    $failed = [];
    foreach (py137_recipients($settings['recipients']) as [$service, $chat]) {
        $key = $service . ':' . $chat;
        if (in_array($key, $done, true)) { continue; } // Never message the same person twice.
        if (py137_send($service, $chat, "گزارش ۱۳۷ (آزمایشی)\nکد: 137-$id\n" . $post->post_content, $settings)) {
            $done[] = $key;
            update_post_meta($id, '_py137_done', $done);
            if (($path = py137_photo_path($id)) !== '') { py137_send_photo($service, $chat, "عکس گزارش 137-$id", $path, $settings); }
        } else {
            $failed[] = $key;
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
}

add_action('save_post_' . PY137_TYPE, function ($id) {
    if (!isset($_POST['py137_nonce'], $_POST['py137_status']) || !current_user_can('manage_options')
        || !wp_verify_nonce(sanitize_text_field(wp_unslash($_POST['py137_nonce'])), 'py137_box_' . $id)) { return; }
    $status = sanitize_key(wp_unslash($_POST['py137_status']));
    if (isset(PY137_STATUSES[$status])) { update_post_meta($id, '_py137_status', $status); }
    $note = sanitize_textarea_field(wp_unslash($_POST['py137_note'] ?? ''));
    update_post_meta($id, '_py137_note', wp_slash(mb_substr($note, 0, 300)));
});

add_action('admin_menu', function () {
    add_submenu_page('edit.php?post_type=' . PY137_TYPE, 'تنظیمات ۱۳۷', 'تنظیمات', 'manage_options',
        'py137-settings', 'py137_settings_page');
});

function py137_settings_page() {
    if (!current_user_can('manage_options')) { return; }
    $s = py137_settings();
    if (isset($_POST['py137_save'])) {
        check_admin_referer('py137_save');
        $in = wp_unslash($_POST);
        $s['enabled'] = empty($in['enabled']) ? 0 : 1;
        $number = preg_replace('/[^0-9+]/', '', (string) ($in['sms_number'] ?? ''));
        $s['sms_number'] = preg_match('/^\+?[0-9]{3,15}$/', $number) ? $number : '';
        foreach (['bale_token', 'eitaa_token'] as $key) {
            // Tokens are never printed back; an empty box keeps the stored one.
            $token = preg_replace('/[^A-Za-z0-9:_\-]/', '', (string) ($in[$key] ?? ''));
            if ($token !== '') { $s[$key] = $token; }
            if (!empty($in['clear_' . $key])) { $s[$key] = ''; }
        }
        $s['recipients'] = sanitize_textarea_field((string) ($in['recipients'] ?? ''));
        update_option(PY137_OPTION, $s, false);
        echo '<div class="notice notice-success"><p>ذخیره شد.</p></div>';
        if (!empty($in['test'])) {
            foreach (py137_recipients($s['recipients']) as [$service, $chat]) {
                $ok = py137_send($service, $chat, 'پیام آزمایشی سامانه ۱۳۷ پیام‌یار', $s);
                echo '<div class="notice notice-' . ($ok ? 'success' : 'error') . '"><p>'
                    . esc_html($service . ':' . $chat . ' — ' . ($ok ? 'رسید' : 'نرسید')) . '</p></div>';
            }
        }
    }
    ?>
    <div class="wrap"><h1>تنظیمات سامانه ۱۳۷ (آزمایشی)</h1>
    <form method="post"><?php wp_nonce_field('py137_save'); ?>
    <table class="form-table">
      <tr><th>فعال</th><td><label><input type="checkbox" name="enabled" value="1" <?php checked($s['enabled'], 1); ?>> دریافت گزارش اینترنتی</label></td></tr>
      <tr><th>شماره دریافت پیامک</th><td><input dir="ltr" name="sms_number" value="<?php echo esc_attr($s['sms_number']); ?>">
        <p class="description">این شماره عمومی است و در برنامه به کاربر نشان داده می‌شود.</p></td></tr>
      <?php foreach (['bale_token' => 'توکن ربات بله', 'eitaa_token' => 'توکن ایتایار'] as $key => $label) : ?>
      <tr><th><?php echo esc_html($label); ?></th><td><input dir="ltr" type="password" autocomplete="new-password" name="<?php echo esc_attr($key); ?>"
        placeholder="<?php echo $s[$key] === '' ? 'تنظیم نشده' : 'ذخیره شده'; ?>">
        <label><input type="checkbox" name="clear_<?php echo esc_attr($key); ?>" value="1"> حذف</label></td></tr>
      <?php endforeach; ?>
      <tr><th>گیرندگان</th><td><textarea dir="ltr" name="recipients" rows="8" cols="50" placeholder="bale:123456789&#10;eitaa:my_channel"><?php echo esc_textarea($s['recipients']); ?></textarea>
        <p class="description">هر گیرنده در یک خط. افزودن یا حذف هر خط، دسترسی آن فرد یا گروه را می‌دهد یا می‌گیرد (حداکثر ۲۰).</p></td></tr>
      <tr><th>آزمایش</th><td><label><input type="checkbox" name="test" value="1"> پس از ذخیره، به همه گیرندگان پیام آزمایشی بفرست</label></td></tr>
    </table>
    <p><button class="button button-primary" name="py137_save" value="1">ذخیره</button></p>
    </form></div>
    <?php
}
