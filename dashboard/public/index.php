<?php
// Coco Team: the week at a glance (active hours per employee per day), today's people,
// and the team's top apps and websites. Totals only, from employees who agreed to tracking.
require __DIR__ . '/private/db.php';
date_default_timezone_set('Asia/Kolkata');
session_set_cookie_params(['lifetime' => 0, 'secure' => true, 'httponly' => true, 'samesite' => 'Strict']);
session_start();
header("Content-Security-Policy: default-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data:; script-src 'unsafe-inline'");
header('X-Frame-Options: DENY');

if (isset($_GET['logout'])) { session_destroy(); header('Location: ./'); exit; }

function page_head(): void { ?>
<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Coco Team</title><style><?php include __DIR__ . '/style.css.php'; ?></style></head><body>
<?php }

$error = '';
if (empty($_SESSION['admin'])) {
    if ($_SERVER['REQUEST_METHOD'] === 'POST') {
        $ok = hash_equals(ADMIN_USER, (string)($_POST['user'] ?? ''))
           && password_verify((string)($_POST['password'] ?? ''), ADMIN_PASSWORD_HASH);
        if ($ok) { session_regenerate_id(true); $_SESSION['admin'] = true; header('Location: ./'); exit; }
        sleep(2);   // slows down guessing
        $error = 'Wrong user or password.';
    }
    page_head(); ?>
    <form class="login" method="post">
      <div class="logo">C</div>
      <h1>Coco Team</h1>
      <?php if ($error) echo '<p class="err">' . h($error) . '</p>'; ?>
      <input name="user" placeholder="User" autocomplete="username" required>
      <input name="password" type="password" placeholder="Password" autocomplete="current-password" required>
      <button>Sign in</button>
    </form></body></html><?php
    exit;
}

// ── Employees: add, remove, new setup code ─────────────────────────────────────────────
if (empty($_SESSION['csrf'])) $_SESSION['csrf'] = bin2hex(random_bytes(16));
$page = ($_GET['page'] ?? '') === 'employees' ? 'employees' : 'week';
if ($_SERVER['REQUEST_METHOD'] === 'POST') {
    if (!hash_equals($_SESSION['csrf'], (string)($_POST['csrf'] ?? ''))) { http_response_code(400); exit('Bad request'); }
    $action = $_POST['action'] ?? '';
    $id = (int)($_POST['id'] ?? 0);
    $clip = fn($k, $n) => mb_substr(trim((string)($_POST[$k] ?? '')), 0, $n);
    if ($action === 'add' && $clip('name', 120) !== '') {
        $token = bin2hex(random_bytes(20));
        db()->prepare('INSERT INTO employees (name, role, email, hr_code, token_sha256, created_at) VALUES (?,?,?,?,?,UTC_TIMESTAMP())')
            ->execute([$clip('name', 120), $clip('role', 120), $clip('email', 190), $clip('hr_code', 60), hash('sha256', $token)]);
        $_SESSION['newcode'] = ['name' => $clip('name', 120), 'token' => $token];
        audit('employee.add', $clip('name', 120));
    } elseif ($action === 'newcode' && $id) {
        $token = bin2hex(random_bytes(20));
        db()->prepare('UPDATE employees SET token_sha256 = ?, active = 1 WHERE id = ?')->execute([hash('sha256', $token), $id]);
        $n = db()->prepare('SELECT name FROM employees WHERE id = ?'); $n->execute([$id]);
        $_SESSION['newcode'] = ['name' => (string)$n->fetchColumn(), 'token' => $token];
        audit('employee.newcode', '#' . $id);
    } elseif ($action === 'remove' && $id) {
        db()->prepare('UPDATE employees SET active = 0 WHERE id = ?')->execute([$id]);
        audit('employee.remove', '#' . $id);
    } elseif ($action === 'delete' && $id) {
        // Only someone already removed; their days go too.
        $ok = db()->prepare('DELETE FROM employees WHERE id = ? AND active = 0');
        $ok->execute([$id]);
        if ($ok->rowCount()) db()->prepare('DELETE FROM activity WHERE account = ?')->execute(['emp-' . $id]);
        if ($ok->rowCount()) db()->prepare('DELETE FROM punches WHERE employee_id = ?')->execute([$id]);
        if ($ok->rowCount()) db()->prepare('DELETE FROM devices WHERE employee_id = ?')->execute([$id]);
        if ($ok->rowCount()) audit('employee.delete', '#' . $id);
    } elseif ($action === 'restore' && $id) {
        db()->prepare('UPDATE employees SET active = 1 WHERE id = ?')->execute([$id]);
        audit('employee.restore', '#' . $id);
    } elseif ($action === 'edit' && $id && $clip('name', 120) !== '') {
        db()->prepare('UPDATE employees SET name = ?, role = ?, email = ?, hr_code = ? WHERE id = ?')
            ->execute([$clip('name', 120), $clip('role', 120), $clip('email', 190), $clip('hr_code', 60), $id]);
        audit('employee.edit', '#' . $id);
    } elseif ($action === 'hrlink') {
        // The uKnowva key is write-only: kept on this server, never shown again.
        if ($clip('uknowva_key', 500) !== '') set_setting('uknowva_key', $clip('uknowva_key', 500));
        if (!empty($_POST['forget_key'])) set_setting('uknowva_key', '');
        foreach (['office_lat' => [-90, 90], 'office_lon' => [-180, 180]] as $k => [$lo, $hi]) {
            $v = $clip($k, 20);
            if ($v === '') set_setting($k, '');
            elseif (is_numeric($v) && $v >= $lo && $v <= $hi) set_setting($k, $v);
        }
        $r = (int)$clip('office_radius', 6);
        if ($r >= 50 && $r <= 5000) set_setting('office_radius', (string)$r);
        audit('hrlink.save', $clip('uknowva_key', 500) !== '' ? 'key replaced' : 'office settings');
    } elseif ($action === 'policy') {
        // Company policy: what every laptop's Coco applies the next time it checks (within an hour).
        $known = array_keys(POLICY_PILLS);
        $pills = array_values(array_intersect((array)($_POST['pills'] ?? []), $known));
        set_setting('policy_pills', implode(',', $pills));
        foreach (['voice', 'tracking', 'punch_reminders'] as $k) set_setting('policy_' . $k, empty($_POST[$k]) ? '0' : '1');
        $min = $clip('min_version', 20);
        if ($min === '' || preg_match('/^\d+(\.\d+){0,3}$/', $min)) set_setting('policy_min_version', $min);
        $note = $clip('announcement', 280);
        if ($note !== setting('policy_announcement')) {
            set_setting('policy_announcement', $note);
            set_setting('policy_announcement_id', (string)time());
        }
        audit('policy.save', 'pills: ' . implode(',', $pills) . ($note !== '' ? '; announcement' : ''));
    }
    header('Location: ?page=employees'); exit;
}
// Shown once, right after it is made: only its hash is kept.
$newcode = $_SESSION['newcode'] ?? null;
unset($_SESSION['newcode']);

$staff = db()->query("SELECT e.*, (SELECT MAX(a.updated_at) FROM activity a WHERE a.account = CONCAT('emp-', e.id)) AS seen
    FROM employees e ORDER BY e.active DESC, e.name")->fetchAll();

// ── Data ────────────────────────────────────────────────────────────────────────────────
$day = preg_match('/^\d{4}-\d{2}-\d{2}$/', $_GET['day'] ?? '') ? $_GET['day'] : date('Y-m-d');
$todayStr = date('Y-m-d');
$monday = date('Y-m-d', strtotime('monday this week', strtotime($day)));
$days = [];
for ($i = 0; $i < 7; $i++) $days[] = date('Y-m-d', strtotime("$monday +$i day"));

$stmt = db()->prepare("SELECT * FROM activity WHERE day BETWEEN ? AND ? AND account <> 'setup-test'");
$stmt->execute([$days[0], $days[6]]);
$byPerson = [];   // account → ['name'=>, 'device'=>, 'role'=>, 'days'=>[day=>['a'=>,'m'=>]]]
foreach ($staff as $e) {
    if (!$e['active']) continue;
    $byPerson['emp-' . $e['id']] = ['name' => $e['name'], 'device' => $e['role'] ?: 'Not set up yet', 'days' => [], 'staff' => true];
}
$teamApps = []; $teamSites = []; $todayPeople = [];
foreach ($stmt->fetchAll() as $r) {
    $acc = $r['account'];
    $p = &$byPerson[$acc];
    $p['name'] = $r['employee'];
    if (empty($p['staff'])) $p['device'] = $r['device'];
    $d = &$p['days'][$r['day']];
    $d['a'] = ($d['a'] ?? 0) + (int)$r['active_seconds'];
    $d['m'] = ($d['m'] ?? 0) + (int)$r['meeting_seconds'];
    unset($d);
    if ($r['day'] === $day) {
        foreach (json_decode($r['apps'] ?? '{}', true) ?: [] as $k => $v) $teamApps[$k] = ($teamApps[$k] ?? 0) + (int)$v;
        foreach (json_decode($r['domains'] ?? '{}', true) ?: [] as $k => $v) $teamSites[$k] = ($teamSites[$k] ?? 0) + (int)$v;
        $t = &$todayPeople[$acc];
        $t['name'] = $r['employee'];
        $t['a'] = ($t['a'] ?? 0) + (int)$r['active_seconds'];
        $t['m'] = ($t['m'] ?? 0) + (int)$r['meeting_seconds'];
        $t['first'] = min($t['first'] ?? '9999', $r['first_active'] ?? '9999');
        $t['last'] = max($t['last'] ?? '', $r['last_active'] ?? '');
        unset($t);
    }
    unset($p);
}
// Punches of the chosen day (IST), first in and last out per employee.
$pq = db()->prepare("SELECT p.*, e.name FROM punches p JOIN employees e ON e.id = p.employee_id
    WHERE p.at >= ? AND p.at < ? ORDER BY p.at");
$pq->execute([gmdate('Y-m-d H:i:s', strtotime("$day 00:00:00")), gmdate('Y-m-d H:i:s', strtotime("$day 00:00:00 +1 day"))]);
$punchOf = [];
foreach ($pq->fetchAll() as $r) {
    $acc = 'emp-' . $r['employee_id'];
    $pp = &$punchOf[$acc];
    if ($r['kind'] === 'in' && empty($pp['in'])) { $pp['in'] = $r['at']; $pp['place'] = $r['place']; $pp['hr'] = $r['hr_status']; }
    if ($r['kind'] === 'out') $pp['out'] = $r['at'];
    unset($pp);
    if (!isset($todayPeople[$acc])) $todayPeople[$acc] = ['name' => $r['name'], 'a' => 0, 'm' => 0, 'first' => null, 'last' => null];
}
uasort($byPerson, fn($x, $y) => strcasecmp($x['name'], $y['name']));
uasort($todayPeople, fn($x, $y) => $y['a'] <=> $x['a']);
arsort($teamApps); arsort($teamSites);

// ── Helpers ─────────────────────────────────────────────────────────────────────────────
function initials(string $name): string {
    $parts = preg_split('/\s+/', trim($name)) ?: ['?'];
    $s = mb_substr($parts[0], 0, 1) . (isset($parts[1]) ? mb_substr($parts[1], 0, 1) : '');
    return mb_strtoupper($s ?: '?');
}
function avatar(string $name, string $extra = ''): string {
    $colors = ['#f97316', '#3b82f6', '#22c55e', '#8b5cf6', '#ec4899', '#14b8a6', '#eab308', '#ef4444'];
    $c = $colors[crc32($name) % count($colors)];
    return '<span class="av ' . $extra . '" style="background:' . $c . '">' . h(initials($name)) . '</span>';
}
function clock(?string $utc): string {
    return ($utc && $utc !== '9999') ? date('H:i', strtotime($utc . ' UTC')) : '—';
}
function bars(array $items, string $color, int $n = 6): string {
    if (!$items) return '<div class="empty">Nothing yet for this day.</div>';
    $max = max(1, max($items));
    $out = '';
    foreach (array_slice($items, 0, $n, true) as $k => $v) {
        $w = max(4, round($v * 100 / $max));
        $out .= '<div class="hbar"><div class="t"><span>' . h($k) . '</span><span class="muted">' . duration((int)$v)
             . '</span></div><div class="track"><div class="fill" style="width:' . $w . '%;background:' . $color . '"></div></div></div>';
    }
    return $out;
}
$icon = [
  'home'  => '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8"><path d="M3 11l9-7 9 7v9a1 1 0 0 1-1 1h-5v-6H9v6H4a1 1 0 0 1-1-1z"/></svg>',
  'users' => '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8"><circle cx="9" cy="8" r="3.5"/><path d="M2.5 20c.8-3.5 3.4-5.5 6.5-5.5s5.7 2 6.5 5.5"/><path d="M16 4.5a3.5 3.5 0 0 1 0 7M18 14.8c1.8.7 3 2.5 3.5 5.2"/></svg>',
  'flag'  => '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8"><path d="M5 21V4M5 4h11l-2 4 2 4H5"/></svg>',
  'cal'   => '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8"><rect x="3.5" y="5" width="17" height="15" rx="3"/><path d="M3.5 10h17M8 3v4M16 3v4"/></svg>',
  'chart' => '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8"><rect x="3.5" y="3.5" width="17" height="17" rx="4"/><path d="M8 16v-4M12 16V8M16 16v-6"/></svg>',
  'plus'  => '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><path d="M12 5v14M5 12h14"/></svg>',
  'out'   => '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8"><path d="M14 4h4a2 2 0 0 1 2 2v12a2 2 0 0 1-2 2h-4M10 16l-4-4 4-4M6 12h10"/></svg>',
];
$prevWeek = date('Y-m-d', strtotime("$day -7 day"));
$nextWeek = date('Y-m-d', strtotime("$day +7 day"));
$people = array_values($byPerson);

page_head(); ?>
<div class="shell">
  <aside class="side">
    <div class="logo">C</div>
    <div class="grow"></div>
    <a class="ico<?= $page === 'week' ? ' on' : '' ?>" href="./" title="Dashboard"><?= $icon['home'] ?></a>
    <a class="ico<?= $page === 'employees' ? ' on' : '' ?>" href="?page=employees" title="Employees"><?= $icon['users'] ?></a>
    <a class="ico" href="./#apps" title="Apps and websites"><?= $icon['chart'] ?></a>
    <div class="grow"></div>
    <a class="ico" href="?logout=1" title="Sign out"><?= $icon['out'] ?></a>
  </aside>

  <main class="main">
    <nav class="top">
      <a class="pill<?= $page === 'week' ? ' on' : '' ?>" href="./"><?= $icon['home'] ?> Dashboard</a>
      <a class="pill<?= $page === 'employees' ? ' on' : '' ?>" href="?page=employees"><?= $icon['users'] ?> Employees</a>
      <a class="pill" href="./#apps"><?= $icon['flag'] ?> Reports</a>
      <span class="spacer"></span>
      <span class="faces">
        <?php foreach (array_slice($people, 0, 4) as $p) echo avatar($p['name']); ?>
        <?php if (count($people) > 4) echo '<span class="av more">' . (count($people) - 4) . '+</span>'; ?>
      </span>
      <a class="pill add" href="?page=employees#add"><?= $icon['plus'] ?> Add Employee</a>
      <a class="pill" href="?logout=1"><?= $icon['out'] ?> Sign out</a>
    </nav>
<?php if ($page === 'employees'): include __DIR__ . '/private/employees.php'; else: ?>

    <section class="card" id="week">
      <div class="head">
        <h2>Week at a glance</h2>
        <span class="spacer"></span>
        <a class="pill" href="?day=<?= h($prevWeek) ?>" aria-label="Previous week">‹</a>
        <form class="pill" method="get"><?= $icon['cal'] ?>
          <input type="date" name="day" aria-label="Day" value="<?= h($day) ?>" onchange="this.form.submit()">
        </form>
        <a class="pill" href="?day=<?= h($nextWeek) ?>" aria-label="Next week">›</a>
        <a class="pill" href="?">Today</a>
      </div>
      <div class="grid">
        <table>
          <thead><tr><th style="text-align:left">Employees</th>
          <?php foreach ($days as $d):
              $wk = (int)date('N', strtotime($d)) >= 6; ?>
            <th class="day<?= $d === $todayStr ? ' today' : '' ?><?= $wk ? ' weekend' : '' ?>"><?= date('D', strtotime($d)) ?><b><?= date('j', strtotime($d)) ?></b></th>
          <?php endforeach; ?></tr></thead>
          <tbody>
          <?php if (!$people): ?>
            <tr><td colspan="8"><div class="empty">No activity this week yet. Laptops send their day every 15 minutes once Coco is installed with work tracking.</div></td></tr>
          <?php endif; ?>
          <?php foreach ($people as $p): ?>
            <tr>
              <td><div class="who"><?= avatar($p['name']) ?><div><b><?= h($p['name']) ?></b><span class="muted small"><?= h($p['device']) ?></span></div></div></td>
              <?php foreach ($days as $d):
                  $wk = (int)date('N', strtotime($d)) >= 6;
                  $a = $p['days'][$d]['a'] ?? 0; $m = $p['days'][$d]['m'] ?? 0;
                  $cls = $a >= 6 * 3600 ? 'full' : ($a >= 3 * 3600 ? 'mid' : 'low'); ?>
                <td><div class="cell<?= $wk ? ' weekend' : '' ?><?= $d === $todayStr ? ' today' : '' ?>">
                  <?php if ($a > 0): ?><div class="bar <?= $cls ?>"><b><?= duration($a) ?></b><?php if ($m > 0): ?><span class="m"><?= duration($m) ?> meetings</span><?php endif; ?></div><?php endif; ?>
                </div></td>
              <?php endforeach; ?>
            </tr>
          <?php endforeach; ?>
          </tbody>
        </table>
      </div>
      <div class="legend">
        <span><i class="dot" style="background:var(--green)"></i>6 h or more</span>
        <span><i class="dot" style="background:var(--blue)"></i>3–6 h</span>
        <span><i class="dot" style="background:var(--amber)"></i>under 3 h</span>
        <span>Active time only: idle after 2 minutes without input.</span>
      </div>
    </section>

    <div class="row3">
      <section class="card" id="people">
        <div class="head"><h3><?= h(date('l, j F', strtotime($day))) ?></h3></div>
        <?php if (!$todayPeople): ?><div class="empty">No one active on this day.</div><?php endif; ?>
        <div class="today-list">
          <?php foreach ($todayPeople as $acc => $t): $pu = $punchOf[$acc] ?? null; ?>
            <div class="person"><?= avatar($t['name']) ?><b><?= h($t['name']) ?></b>
              <?php if ($t['first']): ?><span class="muted small"><?= clock($t['first']) ?> – <?= clock($t['last']) ?></span><br><?php endif; ?>
              <?php if ($pu): ?><span class="tag" title="<?= h($pu['hr'] === 'sent' ? 'Sent to Gradii HR' : 'Not in Gradii HR yet') ?>">🕘 In <?= $pu['in'] ? clock($pu['in']) : '—' ?> · Out <?= !empty($pu['out']) ? clock($pu['out']) : '—' ?></span>
              <?php if (!empty($pu['place'])): ?><span class="tag">📍 <?= h($pu['place']) ?></span><?php endif; ?><br><?php endif; ?>
              <span class="tag">⏱ <?= duration($t['a']) ?> active</span>
              <?php if ($t['m'] > 0): ?><span class="tag">🎥 <?= duration($t['m']) ?></span><?php endif; ?>
            </div>
          <?php endforeach; ?>
        </div>
      </section>
      <section class="card" id="apps">
        <div class="head"><h3>Top apps</h3></div>
        <?= bars($teamApps, 'linear-gradient(90deg,#a78bfa,#7c3aed)') ?>
      </section>
      <section class="card">
        <div class="head"><h3>Top websites</h3></div>
        <?= bars($teamSites, 'linear-gradient(90deg,#60a5fa,#2563eb)') ?>
      </section>
    </div>
    <p class="note">Totals shared by employees who agreed to work tracking: active hours, apps, website domains and meeting time. No screenshots, keystrokes or page contents.</p>
<?php endif; ?>
  </main>
</div>
</body></html>
