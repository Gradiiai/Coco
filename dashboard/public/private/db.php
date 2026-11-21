<?php
require __DIR__ . '/config.php';

function db(): PDO {
    static $pdo = null;
    if ($pdo) return $pdo;
    $pdo = new PDO('mysql:host=' . DB_HOST . ';dbname=' . DB_NAME . ';charset=utf8mb4', DB_USER, DB_PASS, [
        PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION,
        PDO::ATTR_DEFAULT_FETCH_MODE => PDO::FETCH_ASSOC,
    ]);
    $pdo->exec('CREATE TABLE IF NOT EXISTS activity (
        id INT AUTO_INCREMENT PRIMARY KEY,
        account VARCHAR(100) NOT NULL,
        device VARCHAR(120) NOT NULL,
        employee VARCHAR(120) NOT NULL,
        day DATE NOT NULL,
        first_active DATETIME NULL,
        last_active DATETIME NULL,
        active_seconds INT NOT NULL DEFAULT 0,
        idle_seconds INT NOT NULL DEFAULT 0,
        meeting_seconds INT NOT NULL DEFAULT 0,
        apps JSON NULL,
        domains JSON NULL,
        updated_at DATETIME NOT NULL,
        UNIQUE KEY one_day (account, device, day)
    ) CHARACTER SET utf8mb4');
    $pdo->exec('CREATE TABLE IF NOT EXISTS employees (
        id INT AUTO_INCREMENT PRIMARY KEY,
        name VARCHAR(120) NOT NULL,
        role VARCHAR(120) NOT NULL DEFAULT \'\',
        email VARCHAR(190) NOT NULL DEFAULT \'\',
        token_sha256 CHAR(64) NOT NULL,
        active TINYINT(1) NOT NULL DEFAULT 1,
        created_at DATETIME NOT NULL,
        UNIQUE KEY token (token_sha256)
    ) CHARACTER SET utf8mb4');
    $pdo->exec('CREATE TABLE IF NOT EXISTS punches (
        id INT AUTO_INCREMENT PRIMARY KEY,
        employee_id INT NOT NULL,
        kind ENUM(\'in\',\'out\') NOT NULL,
        at DATETIME NOT NULL,
        lat DECIMAL(9,6) NULL,
        lon DECIMAL(9,6) NULL,
        accuracy INT NULL,
        place VARCHAR(40) NOT NULL DEFAULT \'\',
        device VARCHAR(120) NOT NULL DEFAULT \'\',
        hr_status VARCHAR(20) NOT NULL DEFAULT \'\',
        hr_message VARCHAR(255) NOT NULL DEFAULT \'\',
        KEY by_day (employee_id, at)
    ) CHARACTER SET utf8mb4');
    $pdo->exec('CREATE TABLE IF NOT EXISTS settings (
        name VARCHAR(60) PRIMARY KEY,
        value TEXT NOT NULL
    ) CHARACTER SET utf8mb4');
    // Central control: each laptop's Coco version, and what admins changed.
    $pdo->exec('CREATE TABLE IF NOT EXISTS devices (
        employee_id INT NOT NULL,
        device VARCHAR(120) NOT NULL,
        os VARCHAR(60) NOT NULL DEFAULT \'\',
        app_version VARCHAR(30) NOT NULL DEFAULT \'\',
        last_seen DATETIME NOT NULL,
        PRIMARY KEY (employee_id, device)
    ) CHARACTER SET utf8mb4');
    $pdo->exec('CREATE TABLE IF NOT EXISTS audit (
        id INT AUTO_INCREMENT PRIMARY KEY,
        at DATETIME NOT NULL,
        action VARCHAR(40) NOT NULL,
        detail VARCHAR(255) NOT NULL DEFAULT \'\',
        ip VARCHAR(45) NOT NULL DEFAULT \'\'
    ) CHARACTER SET utf8mb4');
    // The employee's code in uKnowva (hr.gradii.ai), added after the first version.
    $has = $pdo->query("SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE()
        AND TABLE_NAME = 'employees' AND COLUMN_NAME = 'hr_code'")->fetchColumn();
    if (!$has) $pdo->exec("ALTER TABLE employees ADD COLUMN hr_code VARCHAR(60) NOT NULL DEFAULT ''");
    return $pdo;
}

/// One line in the audit log (who did what is "admin": there is one admin account for now).
function audit(string $action, string $detail = ''): void {
    db()->prepare('INSERT INTO audit (at, action, detail, ip) VALUES (UTC_TIMESTAMP(), ?, ?, ?)')
        ->execute([mb_substr($action, 0, 40), mb_substr($detail, 0, 255), mb_substr((string)($_SERVER['REMOTE_ADDR'] ?? ''), 0, 45)]);
}

/// The company policy every laptop reads (api/policy.php), with its defaults.
function policy(): array {
    $pills = array_values(array_filter(array_map('trim', explode(',', setting('policy_pills', 'integration_gradiihr,integration_github')))));
    return [
        'pills' => $pills,
        'voice' => setting('policy_voice', '1') === '1',
        'tracking' => setting('policy_tracking', '1') === '1',
        'punch_reminders' => setting('policy_punch_reminders', '1') === '1',
        'min_version' => setting('policy_min_version', ''),
        'announcement' => setting('policy_announcement', '') === '' ? null
            : ['id' => setting('policy_announcement_id', '0'), 'text' => setting('policy_announcement', '')],
    ];
}

/// Remembers which laptop a request came from, and its Coco version.
function seen_device(int $employeeId, array $in): void {
    $clip = fn($s, $n) => mb_substr(trim((string)$s), 0, $n);
    db()->prepare('INSERT INTO devices (employee_id, device, os, app_version, last_seen) VALUES (?,?,?,?,UTC_TIMESTAMP())
        ON DUPLICATE KEY UPDATE os = VALUES(os), app_version = VALUES(app_version), last_seen = UTC_TIMESTAMP()')
        ->execute([$employeeId, $clip($in['device'] ?? '?', 120), $clip($in['os'] ?? '', 60), $clip($in['version'] ?? '', 30)]);
}

/// "0.6.1" < "0.6.10": compares dotted versions.
function version_older(string $a, string $b): bool {
    return $a !== '' && $b !== '' && version_compare($a, $b, '<');
}

function setting(string $name, string $default = ''): string {
    $s = db()->prepare('SELECT value FROM settings WHERE name = ?');
    $s->execute([$name]);
    $v = $s->fetchColumn();
    return $v === false ? $default : (string)$v;
}

function set_setting(string $name, string $value): void {
    db()->prepare('INSERT INTO settings (name, value) VALUES (?,?) ON DUPLICATE KEY UPDATE value = VALUES(value)')
        ->execute([$name, $value]);
}

/** Metres between two points (haversine). */
function distance_m(float $lat1, float $lon1, float $lat2, float $lon2): float {
    $r = 6371000; $p1 = deg2rad($lat1); $p2 = deg2rad($lat2);
    $a = sin(($p2 - $p1) / 2) ** 2 + cos($p1) * cos($p2) * sin(deg2rad($lon2 - $lon1) / 2) ** 2;
    return 2 * $r * asin(min(1, sqrt($a)));
}

function h($s): string { return htmlspecialchars((string)$s, ENT_QUOTES, 'UTF-8'); }

function duration(int $s): string {
    $h = intdiv($s, 3600); $m = intdiv($s % 3600, 60);
    return $h ? "{$h}h " . str_pad((string)$m, 2, '0', STR_PAD_LEFT) . 'm' : "{$m}m";
}

/// Pills the company policy can turn on, with their names on the dashboard.
const POLICY_PILLS = [
    'integration_gradiihr' => 'Gradii HR', 'integration_github' => 'GitHub', 'integration_coucoudoro' => 'Coucoudoro',
    'integration_mail' => 'Mail', 'integration_whatsapp' => 'WhatsApp', 'integration_notion' => 'Notion',
    'integration_calcom' => 'Cal.com', 'integration_spotify' => 'Spotify', 'integration_music' => 'Apple Music',
    'integration_crypto' => 'Crypto', 'integration_stripe' => 'Stripe', 'integration_vercel' => 'Vercel',
    'integration_n8n' => 'n8n', 'integration_resend' => 'Resend',
];
