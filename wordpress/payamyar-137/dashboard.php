<?php
// Manager's dashboard: numbers, map and places with most reports. Administrators only.
if (!defined('ABSPATH')) { exit; }

const PY137_MARKS = ['new' => ['#dc3c3d', 'circle'], 'review' => ['#fbb315', 'square'],
    'done' => ['#0aac23', 'triangle'], 'rejected' => ['#777777', 'cross']];

function py137_fa($value) {
    return strtr((string) $value, ['0' => '۰', '1' => '۱', '2' => '۲', '3' => '۳', '4' => '۴',
        '5' => '۵', '6' => '۶', '7' => '۷', '8' => '۸', '9' => '۹', '.' => '٫']);
}

function py137_duration($seconds) {
    if ($seconds === null) { return '—'; }
    if ($seconds < 3600) { return py137_fa(max(1, (int) round($seconds / 60))) . ' دقیقه'; }
    if ($seconds < 2 * 86400) { return py137_fa(round($seconds / 3600, 1)) . ' ساعت'; }
    return py137_fa(round($seconds / 86400, 1)) . ' روز';
}

/** "خیابان امام، کوچه ۲" and "خيابان امام" belong to the same area. */
function py137_area($place) {
    $first = trim(preg_split('/[،,\-–—\/]|\s(?:کوچه|پلاک|روبه|نبش|جنب|نزدیک)/u', str_replace(['ي', 'ك'], ['ی', 'ک'], $place))[0]);
    return $first === '' ? trim($place) : preg_replace('/\s+/u', ' ', $first);
}

/** Pure arithmetic over rows of [id, category, status, created, closed, place, lat, lng, dup]. */
function py137_stats($rows) {
    $out = ['total' => count($rows), 'open' => 0, 'done' => 0, 'dup' => 0, 'average' => null, 'median' => null,
        'categories' => [], 'areas' => []];
    $times = [];
    foreach ($rows as $r) {
        $c = $out['categories'][$r['category']] ?? ['n' => 0, 'open' => 0, 'times' => []];
        $c['n']++;
        // A repeated report shows need, but it is closed together with the first one.
        if ($r['dup']) { $out['dup']++; }
        elseif (in_array($r['status'], ['done', 'rejected'], true)) {
            if ($r['status'] === 'done') {
                $out['done']++;
                // Reports closed before version 0.6 have no closing time and are left out of the average.
                if ($r['closed'] > 0 && $r['closed'] >= $r['created']) { $times[] = $c['times'][] = $r['closed'] - $r['created']; }
            }
        } else { $out['open']++; $c['open']++; }
        $out['categories'][$r['category']] = $c;
        $area = $r['place'] !== '' ? py137_area($r['place']) : 'بدون نام محل (فقط موقعیت)';
        $out['areas'][$area] = ($out['areas'][$area] ?? 0) + 1;
    }
    foreach ($out['categories'] as $name => $c) {
        $out['categories'][$name]['average'] = $c['times'] ? array_sum($c['times']) / count($c['times']) : null;
    }
    if ($times) {
        sort($times);
        $n = count($times);
        $out['average'] = array_sum($times) / $n;
        $out['median'] = $n % 2 ? $times[($n - 1) / 2] : ($times[$n / 2 - 1] + $times[$n / 2]) / 2;
    }
    uasort($out['categories'], function ($a, $b) { return $b['n'] - $a['n']; });
    arsort($out['areas']);
    $out['timed'] = count($times);
    return $out;
}

/** Web-mercator pixel of a coordinate at a zoom level. */
function py137_pixel($lat, $lng, $zoom) {
    $size = 256 * 2 ** $zoom;
    $lat = max(-85, min(85, $lat));
    return [($lng + 180) / 360 * $size, (1 - asinh(tan(deg2rad($lat))) / M_PI) / 2 * $size];
}

/** Zoom, tiles and point positions for a map of $w x $h. Points far from the town are left out and counted. */
function py137_map($points, $w, $h) {
    if (!$points) { return null; }
    $lats = array_column($points, 'lat'); $lngs = array_column($points, 'lng');
    sort($lats); sort($lngs);
    $middle = [$lats[intdiv(count($lats), 2)], $lngs[intdiv(count($lngs), 2)]];
    $near = array_values(array_filter($points, function ($p) use ($middle) {
        return py137_meters($middle, [$p['lat'], $p['lng']]) <= 30000;
    }));
    $lats = array_column($near, 'lat'); $lngs = array_column($near, 'lng');
    for ($zoom = 17; $zoom > 3; $zoom--) {
        [$x1, $y1] = py137_pixel(max($lats), min($lngs), $zoom);
        [$x2, $y2] = py137_pixel(min($lats), max($lngs), $zoom);
        if ($x2 - $x1 <= $w - 60 && $y2 - $y1 <= $h - 60) { break; }
    }
    $left = ($x1 + $x2 - $w) / 2; $top = ($y1 + $y2 - $h) / 2;
    $tiles = [];
    for ($tx = (int) floor($left / 256); $tx * 256 < $left + $w; $tx++) {
        for ($ty = (int) floor($top / 256); $ty * 256 < $top + $h; $ty++) {
            $max = 2 ** $zoom;
            if ($ty < 0 || $ty >= $max) { continue; }
            $tiles[] = ['url' => "https://tile.openstreetmap.org/$zoom/" . (($tx % $max + $max) % $max) . "/$ty.png",
                'x' => $tx * 256 - $left, 'y' => $ty * 256 - $top];
        }
    }
    foreach ($near as $i => $p) {
        [$x, $y] = py137_pixel($p['lat'], $p['lng'], $zoom);
        $near[$i] += ['x' => round($x - $left, 1), 'y' => round($y - $top, 1)];
    }
    return ['zoom' => $zoom, 'tiles' => $tiles, 'points' => $near, 'far' => count($points) - count($near)];
}

function py137_mark($status, $x, $y) {
    [$color, $shape] = PY137_MARKS[$status] ?? PY137_MARKS['new'];
    $style = 'fill="' . $color . '" stroke="#fff" stroke-width="2"';
    switch ($shape) {
        case 'square': return '<rect x="' . ($x - 7) . '" y="' . ($y - 7) . '" width="14" height="14" rx="2" ' . $style . '/>';
        case 'triangle': return '<path d="M' . $x . ' ' . ($y - 9) . 'l9 16h-18z" ' . $style . '/>';
        case 'cross': return '<path d="M' . ($x - 8) . ' ' . ($y - 3) . 'h5v-5h6v5h5v6h-5v5h-6v-5h-5z" ' . $style . '/>';
        default: return '<circle cx="' . $x . '" cy="' . $y . '" r="8" ' . $style . '/>';
    }
}

function py137_dashboard_rows($days) {
    $posts = get_posts(['post_type' => PY137_TYPE, 'post_status' => 'private', 'numberposts' => 3000,
        'orderby' => 'ID', 'order' => 'DESC', 'date_query' => [['after' => $days . ' days ago']]]);
    $rows = [];
    foreach ($posts as $post) {
        $lat = get_post_meta($post->ID, '_py137_lat', true);
        $lng = get_post_meta($post->ID, '_py137_lng', true);
        $status = (string) get_post_meta($post->ID, '_py137_status', true);
        $rows[] = ['id' => $post->ID, 'category' => (string) get_post_meta($post->ID, '_py137_category', true) ?: 'سایر',
            'status' => isset(PY137_STATUSES[$status]) ? $status : 'new',
            'created' => (int) strtotime($post->post_date_gmt . ' UTC'),
            'closed' => (int) get_post_meta($post->ID, '_py137_closed_at', true),
            // The place line is written by the plugin before the citizen's free text.
            'place' => preg_match('/^محل: (.+)$/mu', $post->post_content, $m) ? trim($m[1]) : '',
            'lat' => is_numeric($lat) ? (float) $lat : null, 'lng' => is_numeric($lng) ? (float) $lng : null,
            'dup' => (int) get_post_meta($post->ID, '_py137_dup_of', true)];
    }
    return $rows;
}

function py137_bars($items) {
    $peak = max(1, max(array_column($items, 'n')));
    echo '<table class="py137-bars"><tbody>';
    foreach ($items as $item) {
        echo '<tr title="' . esc_attr($item['label'] . ': ' . $item['n']) . '"><th scope="row">' . esc_html($item['label']) . '</th><td><span style="width:'
            . esc_attr(round(100 * $item['n'] / $peak, 1)) . '%"></span></td><td class="n">' . esc_html(py137_fa($item['n'])) . '</td>'
            . (isset($item['extra']) ? '<td class="x">' . esc_html($item['extra']) . '</td>' : '') . '</tr>';
    }
    echo '</tbody></table>';
}

function py137_dashboard_page() {
    if (!current_user_can('manage_options')) { return; }
    $days = isset($_GET['days']) ? absint($_GET['days']) : 90;
    if (!in_array($days, [30, 90, 365], true)) { $days = 90; }
    $rows = py137_dashboard_rows($days);
    $s = py137_stats($rows);
    $base = admin_url('edit.php?post_type=' . PY137_TYPE . '&page=py137-dashboard&days=');
    ?>
    <style>
      .py137-tiles{display:grid;grid-template-columns:repeat(auto-fit,minmax(170px,1fr));gap:12px;margin:16px 0}
      .py137-tiles div,.py137-card{background:#fff;border:1px solid #dcdcde;border-radius:8px;padding:14px 16px}
      .py137-tiles b{display:block;font-size:26px;line-height:1.5;color:#1d2327}.py137-tiles span{color:#50575e}
      .py137-grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(340px,1fr));gap:12px;margin-top:12px}
      .py137-bars{width:100%;border-spacing:0 6px}.py137-bars th{text-align:start;font-weight:400;width:36%}
      .py137-bars td span{display:block;height:12px;background:#2a6fbb;border-radius:4px 0 0 4px}
      .py137-bars .n{width:44px}.py137-bars .x{width:92px;color:#50575e}
      .py137-map{direction:ltr;width:100%;max-width:960px;height:auto;background:#eef1f4;border-radius:8px;display:block}
      .py137-legend{display:flex;flex-wrap:wrap;gap:16px;margin:10px 0}.py137-legend span{display:inline-flex;align-items:center;gap:5px}
    </style>
    <div class="wrap"><h1>داشبورد سامانه ۱۳۷</h1>
    <p><?php foreach ([30 => '۳۰ روز', 90 => '۹۰ روز', 365 => 'یک سال'] as $d => $label) : ?>
      <a class="button <?php echo $d === $days ? 'button-primary' : ''; ?>" href="<?php echo esc_url($base . $d); ?>"><?php echo esc_html($label); ?></a>
    <?php endforeach; ?></p>
    <?php if (!$rows) { echo '<p>در این بازه گزارشی ثبت نشده است.</p></div>'; return; } ?>
    <div class="py137-tiles">
      <div><span>همهٔ گزارش‌ها</span><b><?php echo esc_html(py137_fa($s['total'])); ?></b><span><?php echo esc_html(py137_fa($s['dup'])); ?> مورد تکراری</span></div>
      <div><span>باز (رسیدگی‌نشده)</span><b><?php echo esc_html(py137_fa($s['open'])); ?></b></div>
      <div><span>رفع‌شده</span><b><?php echo esc_html(py137_fa($s['done'])); ?></b></div>
      <div><span>میانگین زمان رفع</span><b><?php echo esc_html(py137_duration($s['average'])); ?></b>
        <span>میانه: <?php echo esc_html(py137_duration($s['median'])); ?> • از <?php echo esc_html(py137_fa($s['timed'])); ?> گزارش</span></div>
    </div>
    <div class="py137-card"><h2>نقشهٔ خرابی‌ها</h2><?php
    $map = py137_map(array_values(array_filter($rows, function ($r) { return $r['lat'] !== null && $r['lng'] !== null; })), 960, 460);
    if (!$map) { echo '<p>هنوز گزارشی با موقعیت ثبت نشده است.</p>'; } else {
        echo '<div class="py137-legend">';
        foreach (PY137_STATUSES as $key => $label) {
            echo '<span><svg width="22" height="22" aria-hidden="true">' . py137_mark($key, 11, 11) . '</svg>' . esc_html($label) . '</span>';
        }
        echo '</div><svg class="py137-map" viewBox="0 0 960 460" role="img" aria-label="نقشهٔ گزارش‌ها">';
        foreach ($map['tiles'] as $t) {
            echo '<image href="' . esc_url($t['url']) . '" x="' . esc_attr($t['x']) . '" y="' . esc_attr($t['y']) . '" width="256" height="256"/>';
        }
        foreach ($map['points'] as $p) {
            echo '<a href="' . esc_url(admin_url('post.php?action=edit&post=' . $p['id'])) . '"><title>'
                . esc_html('137-' . $p['id'] . ' — ' . $p['category'] . ' — ' . PY137_STATUSES[$p['status']] . ($p['place'] === '' ? '' : ' — ' . $p['place']))
                . '</title>' . py137_mark($p['status'], $p['x'], $p['y']) . '</a>';
        }
        echo '</svg><p class="description">برای باز کردن هر گزارش روی نشان آن بزنید. تصویر زمینه: © <a href="https://www.openstreetmap.org/copyright" target="_blank" rel="noopener">OpenStreetMap</a>؛ اگر باز نشود، نشان‌ها بدون نقشه دیده می‌شوند. فقط شمارهٔ خانه‌های نقشه از مرورگر شما فرستاده می‌شود، نه گزارش‌ها.'
            . ($map['far'] ? ' ' . esc_html(py137_fa($map['far'])) . ' گزارش بیش از ۳۰ کیلومتر دور است و روی نقشه نیست.' : '') . '</p>';
    } ?></div>
    <div class="py137-grid">
      <div class="py137-card"><h2>محله‌ها و خیابان‌های پرگزارش</h2><?php
        $areas = [];
        foreach (array_slice($s['areas'], 0, 10, true) as $name => $n) { $areas[] = ['label' => (string) $name, 'n' => $n]; }
        py137_bars($areas); ?>
        <p class="description">از متنی که شهروند برای «محل» نوشته ساخته می‌شود؛ نوشتن متفاوت یک نام، آن را جدا می‌شمارد.</p></div>
      <div class="py137-card"><h2>نوع خرابی و میانگین زمان رفع</h2><?php
        $kinds = [];
        foreach ($s['categories'] as $name => $c) { $kinds[] = ['label' => $name, 'n' => $c['n'], 'extra' => py137_duration($c['average'])]; }
        py137_bars($kinds); ?></div>
    </div></div>
    <?php
}
