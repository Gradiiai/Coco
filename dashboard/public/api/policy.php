<?php
// The company policy a laptop reads at start and every hour (Coco → CompanyPolicy).
// Only an employee's own setup code is accepted; the laptop also reports its Coco version.
require __DIR__ . '/../private/db.php';
header('Content-Type: application/json');
header('Cache-Control: no-store');

function fail(int $code, string $msg) { http_response_code($code); echo json_encode(['error' => $msg]); exit; }

$auth = $_SERVER['HTTP_AUTHORIZATION'] ?? $_SERVER['REDIRECT_HTTP_AUTHORIZATION'] ?? '';
if (!preg_match('/^Bearer\s+(.+)$/', $auth, $m)) fail(401, 'bad token');
$emp = db()->prepare('SELECT id FROM employees WHERE token_sha256 = ? AND active = 1');
$emp->execute([hash('sha256', trim($m[1]))]);
$id = (int)$emp->fetchColumn();
if (!$id) fail(401, 'bad token');

$in = [
    'device' => $_GET['device'] ?? '?',
    'os' => $_GET['os'] ?? '',
    'version' => $_GET['version'] ?? '',
];
seen_device($id, $in);
echo json_encode(policy() + ['ok' => true]);
