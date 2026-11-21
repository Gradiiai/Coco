<?php
// Receives one laptop's day (Coco → ActivityTracker.upload). Totals only: no screenshots,
// keystrokes, titles or page contents ever reach this server.
require __DIR__ . '/../private/db.php';
header('Content-Type: application/json');

function fail(int $code, string $msg) { http_response_code($code); echo json_encode(['error' => $msg]); exit; }

if ($_SERVER['REQUEST_METHOD'] !== 'POST') fail(405, 'POST only');
$auth = $_SERVER['HTTP_AUTHORIZATION'] ?? $_SERVER['REDIRECT_HTTP_AUTHORIZATION'] ?? '';
if (!preg_match('/^Bearer\s+(.+)$/', $auth, $m)) fail(401, 'bad token');
$tokenHash = hash('sha256', trim($m[1]));
// Each employee's own setup code (Employees → Add employee); the shared company token still works.
$emp = db()->prepare('SELECT id, name FROM employees WHERE token_sha256 = ? AND active = 1');
$emp->execute([$tokenHash]);
$emp = $emp->fetch();
if (!$emp && !hash_equals(INGEST_TOKEN_SHA256, $tokenHash)) fail(401, 'bad token');
$raw = file_get_contents('php://input', false, null, 0, 200000);
$in = json_decode($raw, true);
if (!is_array($in) || !is_array($in['activity'] ?? null)) fail(400, 'bad body');
$a = $in['activity'];
$day = $a['day'] ?? '';
if (!preg_match('/^\d{4}-\d{2}-\d{2}$/', $day)) fail(400, 'bad day');

$clip = fn($s, $n) => mb_substr(trim((string)$s), 0, $n);
$time = function ($iso) {
    if (!$iso) return null;
    $t = strtotime($iso);
    return $t ? gmdate('Y-m-d H:i:s', $t) : null;
};
$map = function ($m) {
    if (!is_array($m)) return '{}';
    $out = [];
    foreach (array_slice($m, 0, 300, true) as $k => $v) $out[mb_substr((string)$k, 0, 120)] = max(0, (int)$v);
    return json_encode($out, JSON_UNESCAPED_UNICODE);
};

$stmt = db()->prepare('INSERT INTO activity
    (account, device, employee, day, first_active, last_active, active_seconds, idle_seconds, meeting_seconds, apps, domains, updated_at)
    VALUES (?,?,?,?,?,?,?,?,?,?,?,UTC_TIMESTAMP())
    ON DUPLICATE KEY UPDATE employee=VALUES(employee), first_active=VALUES(first_active), last_active=VALUES(last_active),
      active_seconds=VALUES(active_seconds), idle_seconds=VALUES(idle_seconds), meeting_seconds=VALUES(meeting_seconds),
      apps=VALUES(apps), domains=VALUES(domains), updated_at=UTC_TIMESTAMP()');
$account = $emp ? 'emp-' . $emp['id'] : $clip($in['account'] ?? '?', 100);
$name = $emp ? $emp['name'] : $clip($in['employee'] ?? '?', 120);
$stmt->execute([
    $account, $clip($in['device'] ?? '?', 120), $name, $day,
    $time($a['firstActive'] ?? null), $time($a['lastActive'] ?? null),
    max(0, (int)($a['activeSeconds'] ?? 0)), max(0, (int)($a['idleSeconds'] ?? 0)), max(0, (int)($a['meetingSeconds'] ?? 0)),
    $map($a['apps'] ?? []), $map($a['domains'] ?? []),
]);
if ($emp) seen_device((int)$emp['id'], $in);
echo json_encode(['ok' => true]);
