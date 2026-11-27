<?php
// Coco Admin (coco.gradii.ai): attendance, work-tracking totals, employees and their setup codes,
// devices, the Gradii HR link and the company policy. One admin account (private/config.php).
// The laptops never use these pages: they talk to api/ (ingest, punch, policy).
require __DIR__ . '/private/db.php';
require __DIR__ . '/private/ui.php';
date_default_timezone_set('Asia/Kolkata');
session_set_cookie_params(['lifetime' => 0, 'secure' => true, 'httponly' => true, 'samesite' => 'Strict']);
session_start();
header("Content-Security-Policy: default-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data:; script-src 'unsafe-inline'");
header('X-Frame-Options: DENY');
header('Referrer-Policy: same-origin');

if (isset($_GET['logout'])) { session_destroy(); header('Location: ./'); exit; }

// ── Sign in ─────────────────────────────────────────────────────────────────────────────
if (empty($_SESSION['admin'])) {
    $error = '';
    if ($_SERVER['REQUEST_METHOD'] === 'POST') {
        $ok = hash_equals(ADMIN_USER, (string)($_POST['user'] ?? ''))
           && password_verify((string)($_POST['password'] ?? ''), ADMIN_PASSWORD_HASH);
        if ($ok) { session_regenerate_id(true); $_SESSION['admin'] = true; header('Location: ./'); exit; }
        sleep(2);   // slows down guessing
        $error = 'Wrong user or password.';
    }
    page_head('Sign in'); ?>
    <form class="login" method="post">
      <div class="brand"><span class="logo">C</span><div><b>Coco Admin</b><span>Gradii</span></div></div>
      <h1>Sign in</h1>
      <?php if ($error) echo '<p class="err">' . h($error) . '</p>'; ?>
      <label>User<input name="user" autocomplete="username" required autofocus></label>
      <label>Password<input name="password" type="password" autocomplete="current-password" required></label>
      <button class="btn primary">Sign in</button>
    </form></body></html><?php
    exit;
}

// ── Changes (every form posts here, then comes back to its page) ────────────────────────
if (empty($_SESSION['csrf'])) $_SESSION['csrf'] = bin2hex(random_bytes(16));
if ($_SERVER['REQUEST_METHOD'] === 'POST') {
    if (!hash_equals($_SESSION['csrf'], (string)($_POST['csrf'] ?? ''))) { http_response_code(400); exit('Bad request'); }
    $action = $_POST['action'] ?? '';
    $id = (int)($_POST['id'] ?? 0);
    $clip = fn($k, $n) => mb_substr(trim((string)($_POST[$k] ?? '')), 0, $n);
    $flash = '';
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
        $flash = 'Employee removed. Their laptop stops sending at once.';
    } elseif ($action === 'delete' && $id) {
        // Only someone already removed; their days go too.
        $ok = db()->prepare('DELETE FROM employees WHERE id = ? AND active = 0');
        $ok->execute([$id]);
        if ($ok->rowCount()) {
            db()->prepare('DELETE FROM activity WHERE account = ?')->execute(['emp-' . $id]);
            db()->prepare('DELETE FROM punches WHERE employee_id = ?')->execute([$id]);
            db()->prepare('DELETE FROM devices WHERE employee_id = ?')->execute([$id]);
            audit('employee.delete', '#' . $id);
            $flash = 'Employee and all their days deleted.';
        }
    } elseif ($action === 'restore' && $id) {
        db()->prepare('UPDATE employees SET active = 1 WHERE id = ?')->execute([$id]);
        audit('employee.restore', '#' . $id);
        $flash = 'Employee restored.';
    } elseif ($action === 'edit' && $id && $clip('name', 120) !== '') {
        db()->prepare('UPDATE employees SET name = ?, role = ?, email = ?, hr_code = ? WHERE id = ?')
            ->execute([$clip('name', 120), $clip('role', 120), $clip('email', 190), $clip('hr_code', 60), $id]);
        audit('employee.edit', '#' . $id);
        $flash = 'Saved.';
    } elseif ($action === 'hrlink') {
        // The uKnowva key is write-only: kept on this server, never shown again.
        if ($clip('uknowva_key', 500) !== '') set_setting('uknowva_key', $clip('uknowva_key', 500));
        if (!empty($_POST['forget_key'])) set_setting('uknowva_key', '');
        audit('hrlink.save', $clip('uknowva_key', 500) !== '' ? 'key replaced' : (!empty($_POST['forget_key']) ? 'key removed' : 'no change'));
        $flash = $clip('uknowva_key', 500) !== '' ? 'uKnowva key saved. Punches now go to Gradii HR.' : 'Saved.';
    } elseif ($action === 'office') {
        foreach (['office_lat' => [-90, 90], 'office_lon' => [-180, 180]] as $k => [$lo, $hi]) {
            $v = $clip($k, 20);
            if ($v === '') set_setting($k, '');
            elseif (is_numeric($v) && $v >= $lo && $v <= $hi) set_setting($k, $v);
        }
        $r = (int)$clip('office_radius', 6);
        if ($r >= 50 && $r <= 5000) set_setting('office_radius', (string)$r);
        audit('hrlink.save', 'office location');
        $flash = 'Office location saved.';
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
        audit('policy.save', 'pills: ' . implode(', ', array_map(fn($p) => POLICY_PILLS[$p], $pills)) . ($note !== '' ? '; announcement' : ''));
        $flash = 'Policy saved. Laptops apply it within the hour.';
    }
    if ($flash) $_SESSION['flash'] = $flash;
    $back = array_key_exists($_POST['back'] ?? '', PAGES) ? $_POST['back'] : 'overview';
    header('Location: ?page=' . $back); exit;
}

// ── Page ────────────────────────────────────────────────────────────────────────────────
$page = $_GET['page'] ?? 'overview';
if ($page === 'week') $page = 'attendance';
if (!array_key_exists($page, PAGES)) $page = 'overview';
$flash = $_SESSION['flash'] ?? '';
unset($_SESSION['flash']);
// A new setup code is shown once, right after it is made: only its hash is kept.
$newcode = $_SESSION['newcode'] ?? null;
unset($_SESSION['newcode']);

include __DIR__ . '/private/pages/' . $page . '.php';
