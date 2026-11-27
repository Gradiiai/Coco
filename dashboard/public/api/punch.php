<?php
// Punch in / punch out from Coco (PunchClock). Each employee's own setup code identifies them;
// the time is the server's, never the laptop's. Location comes once, with the punch, and is
// turned into Office or Remote here. The punch is then passed to uKnowva (hr.gradii.ai) with the
// HR key kept in this dashboard's settings: no HR key is on any laptop.
require __DIR__ . '/../private/db.php';
date_default_timezone_set('Asia/Kolkata');
header('Content-Type: application/json');

function fail(int $code, string $msg) { http_response_code($code); echo json_encode(['error' => $msg]); exit; }

if ($_SERVER['REQUEST_METHOD'] !== 'POST') fail(405, 'POST only');
$auth = $_SERVER['HTTP_AUTHORIZATION'] ?? $_SERVER['REDIRECT_HTTP_AUTHORIZATION'] ?? '';
if (!preg_match('/^Bearer\s+(.+)$/', $auth, $m)) fail(401, 'bad token');
$emp = db()->prepare('SELECT id, name, hr_code FROM employees WHERE token_sha256 = ? AND active = 1');
$emp->execute([hash('sha256', trim($m[1]))]);
$emp = $emp->fetch();
if (!$emp) fail(401, 'bad token');   // the shared company token can't say who is punching

$in = json_decode(file_get_contents('php://input', false, null, 0, 20000), true);
if (!is_array($in)) fail(400, 'bad body');
$kind = ($in['type'] ?? '') === 'out' ? 'out' : (($in['type'] ?? '') === 'in' ? 'in' : '');
if (!$kind) fail(400, 'bad type');

// One punch in and one punch out a minute at most (a double click, a retry).
$recent = db()->prepare('SELECT place, hr_status FROM punches WHERE employee_id = ? AND kind = ? AND at > UTC_TIMESTAMP() - INTERVAL 1 MINUTE ORDER BY id DESC LIMIT 1');
$recent->execute([$emp['id'], $kind]);
if ($r = $recent->fetch()) { echo json_encode(['ok' => true, 'place' => $r['place'], 'hr' => $r['hr_status'], 'repeat' => true]); exit; }

$lat = is_numeric($in['lat'] ?? null) ? max(-90, min(90, (float)$in['lat'])) : null;
$lon = is_numeric($in['lon'] ?? null) ? max(-180, min(180, (float)$in['lon'])) : null;
$acc = is_numeric($in['accuracy'] ?? null) ? max(0, min(100000, (int)$in['accuracy'])) : null;

$place = 'Location off';
$oLat = setting('office_lat'); $oLon = setting('office_lon'); $radius = (int)setting('office_radius', '300');
if ($lat !== null && $lon !== null) {
    $place = 'Remote';
    if (is_numeric($oLat) && is_numeric($oLon)
        && distance_m($lat, $lon, (float)$oLat, (float)$oLon) <= $radius + min((int)$acc, 500)) {
        $place = 'Office';
    }
}

$now = time();
$stmt = db()->prepare('INSERT INTO punches (employee_id, kind, at, lat, lon, accuracy, place, device) VALUES (?,?,?,?,?,?,?,?)');
$stmt->execute([$emp['id'], $kind, gmdate('Y-m-d H:i:s', $now), $lat, $lon, $acc, $place,
    mb_substr(trim((string)($in['device'] ?? '')), 0, 120)]);
$punchId = (int)db()->lastInsertId();

// ── uKnowva: its documented attendance push (Bearer key, employee code, punch time) ──────
$hr = 'not-linked'; $hrMsg = '';
$key = setting('uknowva_key');
$base = setting('uknowva_url', 'https://hr.gradii.ai');
if ($key !== '' && $emp['hr_code'] !== '' && preg_match('#^https://#', $base)) {
    $ch = curl_init(rtrim($base, '/') . '/api.php/hrm/syncattendanceshiftwise/fetchAttendanceFromAttendanceServer');
    curl_setopt_array($ch, [
        CURLOPT_POST => true,
        CURLOPT_POSTFIELDS => http_build_query(['biometriccode' => $emp['hr_code'], 'logDate' => date('Y-m-d H:i:s', $now)]),
        CURLOPT_HTTPHEADER => ['Authorization: Bearer ' . $key],
        CURLOPT_RETURNTRANSFER => true,
        CURLOPT_TIMEOUT => 12,
    ]);
    $body = curl_exec($ch);
    $code = (int)curl_getinfo($ch, CURLINFO_HTTP_CODE);
    curl_close($ch);
    $res = is_string($body) ? json_decode($body, true) : null;
    $hr = ($code === 200 && is_array($res) && !empty($res['status'])) ? 'sent' : 'failed';
    // uKnowva's own reply, kept for every punch (accepted ones too): it says what it did with it.
    $hrMsg = mb_substr(is_string($body) && $body !== '' ? 'HTTP ' . $code . ' ' . trim($body) : 'HTTP ' . $code . ' (no reply)', 0, 250);
}
db()->prepare('UPDATE punches SET hr_status = ?, hr_message = ? WHERE id = ?')->execute([$hr, $hrMsg, $punchId]);

echo json_encode(['ok' => true, 'place' => $place, 'hr' => $hr]);
