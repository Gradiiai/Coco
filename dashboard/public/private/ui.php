<?php
// Shared pieces of the dashboard pages: icons, avatars, times, the layout around every page.
// Included by index.php only (private/ is closed to the web).

const PAGES = [
    'overview'   => ['Overview', 'home'],
    'attendance' => ['Attendance', 'cal'],
    'employees'  => ['Employees', 'users'],
    'devices'    => ['Devices', 'laptop'],
    'settings'   => ['Settings', 'gear'],
    'log'        => ['Activity log', 'list'],
];

const ACTION_LABELS = [
    'employee.add' => 'Employee added', 'employee.newcode' => 'New setup code', 'employee.remove' => 'Employee removed',
    'employee.delete' => 'Employee deleted', 'employee.restore' => 'Employee restored', 'employee.edit' => 'Employee edited',
    'hrlink.save' => 'Gradii HR link saved', 'policy.save' => 'Company policy saved',
];

function icon(string $name): string {
    static $paths = [
        'home'   => '<path d="M3 11l9-7 9 7v9a1 1 0 0 1-1 1h-5v-6H9v6H4a1 1 0 0 1-1-1z"/>',
        'cal'    => '<rect x="3.5" y="5" width="17" height="15" rx="3"/><path d="M3.5 10h17M8 3v4M16 3v4"/>',
        'users'  => '<circle cx="9" cy="8" r="3.5"/><path d="M2.5 20c.8-3.5 3.4-5.5 6.5-5.5s5.7 2 6.5 5.5"/><path d="M16 4.5a3.5 3.5 0 0 1 0 7M18 14.8c1.8.7 3 2.5 3.5 5.2"/>',
        'laptop' => '<rect x="4" y="5" width="16" height="11" rx="2"/><path d="M2 19h20"/>',
        'gear'   => '<circle cx="12" cy="12" r="3"/><path d="M19.4 15a1.7 1.7 0 0 0 .3 1.8l.1.1a2 2 0 1 1-2.8 2.8l-.1-.1a1.7 1.7 0 0 0-1.8-.3 1.7 1.7 0 0 0-1 1.5V21a2 2 0 1 1-4 0v-.1a1.7 1.7 0 0 0-1.1-1.5 1.7 1.7 0 0 0-1.8.3l-.1.1a2 2 0 1 1-2.8-2.8l.1-.1a1.7 1.7 0 0 0 .3-1.8 1.7 1.7 0 0 0-1.5-1H3a2 2 0 1 1 0-4h.1a1.7 1.7 0 0 0 1.5-1.1 1.7 1.7 0 0 0-.3-1.8l-.1-.1a2 2 0 1 1 2.8-2.8l.1.1a1.7 1.7 0 0 0 1.8.3H9a1.7 1.7 0 0 0 1-1.5V3a2 2 0 1 1 4 0v.1a1.7 1.7 0 0 0 1 1.5 1.7 1.7 0 0 0 1.8-.3l.1-.1a2 2 0 1 1 2.8 2.8l-.1.1a1.7 1.7 0 0 0-.3 1.8V9a1.7 1.7 0 0 0 1.5 1H21a2 2 0 1 1 0 4h-.1a1.7 1.7 0 0 0-1.5 1z"/>',
        'list'   => '<path d="M8 6h13M8 12h13M8 18h13M3.5 6h.01M3.5 12h.01M3.5 18h.01"/>',
        'plus'   => '<path d="M12 5v14M5 12h14"/>',
        'out'    => '<path d="M14 4h4a2 2 0 0 1 2 2v12a2 2 0 0 1-2 2h-4M10 16l-4-4 4-4M6 12h10"/>',
        'check'  => '<path d="M5 12.5l4.5 4.5L19 7.5"/>',
        'link'   => '<path d="M10 14a4 4 0 0 0 5.7 0l3-3a4 4 0 0 0-5.7-5.7l-1 1M14 10a4 4 0 0 0-5.7 0l-3 3a4 4 0 0 0 5.7 5.7l1-1"/>',
        'clock'  => '<circle cx="12" cy="12" r="8.5"/><path d="M12 7.5V12l3 2"/>',
        'left'   => '<path d="M15 5l-7 7 7 7"/>',
        'right'  => '<path d="M9 5l7 7-7 7"/>',
        'alert'  => '<path d="M12 4l9 16H3z"/><path d="M12 10v4M12 17h.01"/>',
    ];
    return '<svg class="i" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round">'
        . ($paths[$name] ?? '') . '</svg>';
}

function initials(string $name): string {
    $parts = preg_split('/\s+/', trim($name)) ?: ['?'];
    $s = mb_substr($parts[0], 0, 1) . (isset($parts[1]) ? mb_substr($parts[1], 0, 1) : '');
    return mb_strtoupper($s ?: '?');
}

function avatar(string $name): string {
    $colors = ['#f97316', '#3b82f6', '#22c55e', '#8b5cf6', '#ec4899', '#14b8a6', '#eab308', '#ef4444'];
    $c = $colors[crc32($name) % count($colors)];
    return '<span class="av" style="background:' . $c . '">' . h(initials($name)) . '</span>';
}

/** A UTC database time shown in India time: "09:32". */
function clock(?string $utc): string {
    return ($utc && $utc !== '9999') ? date('H:i', strtotime($utc . ' UTC')) : '—';
}

/** "online", "5 min ago", "23 Nov 17:10", or "Never". */
function seen(?string $utc): string {
    if (!$utc) return 'Never';
    $mins = (int)((time() - strtotime($utc . ' UTC')) / 60);
    if ($mins < 20) return 'Online';
    if ($mins < 60) return "$mins min ago";
    if ($mins < 24 * 60) return intdiv($mins, 60) . ' h ago';
    return date('j M, H:i', strtotime($utc . ' UTC'));
}

function badge(string $text, string $kind = ''): string {
    return '<span class="badge ' . $kind . '">' . h($text) . '</span>';
}

function bars(array $items, string $color, int $n = 6): string {
    if (!$items) return '<p class="empty">Nothing recorded for this day.</p>';
    $max = max(1, max($items));
    $out = '';
    foreach (array_slice($items, 0, $n, true) as $k => $v) {
        $w = max(3, round($v * 100 / $max));
        $out .= '<div class="hbar"><div class="t"><span>' . h($k) . '</span><span class="muted">' . duration((int)$v)
             . '</span></div><div class="track"><i style="width:' . $w . '%;background:' . $color . '"></i></div></div>';
    }
    return $out;
}

/** The hidden fields every form posts: the CSRF token and the page to come back to. */
function form_fields(string $action, string $back, array $extra = []): string {
    $out = '<input type="hidden" name="csrf" value="' . h($_SESSION['csrf']) . '">'
         . '<input type="hidden" name="action" value="' . h($action) . '">'
         . '<input type="hidden" name="back" value="' . h($back) . '">';
    foreach ($extra as $k => $v) $out .= '<input type="hidden" name="' . h($k) . '" value="' . h((string)$v) . '">';
    return $out;
}

function page_head(string $title): void { ?>
<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title><?= h($title) ?> · Coco Admin</title><style><?php include __DIR__ . '/../style.css.php'; ?></style></head><body>
<?php }

/** The sidebar and the page header around a page's content. */
function layout_start(string $page, string $title, string $subtitle = '', string $actions = ''): void {
    page_head($title); ?>
<div class="app">
  <aside class="side">
    <div class="brand"><span class="logo">C</span><div><b>Coco Admin</b><span>Gradii</span></div></div>
    <nav>
      <?php foreach (PAGES as $id => [$label, $ic]): ?>
        <a class="<?= $id === $page ? 'on' : '' ?>" href="?page=<?= $id ?>"><?= icon($ic) ?><span><?= h($label) ?></span></a>
      <?php endforeach; ?>
    </nav>
    <div class="grow"></div>
    <a class="signout" href="?logout=1"><?= icon('out') ?><span>Sign out</span></a>
  </aside>
  <main class="main">
    <header class="pagehead">
      <div><h1><?= h($title) ?></h1><?php if ($subtitle): ?><p><?= $subtitle ?></p><?php endif; ?></div>
      <div class="actions"><?= $actions ?></div>
    </header>
<?php }

function layout_end(): void { ?>
  </main>
</div>
</body></html>
<?php }
