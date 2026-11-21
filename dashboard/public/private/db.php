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
    // The employee's code in uKnowva (hr.gradii.ai), added after the first version.
    $has = $pdo->query("SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE()
        AND TABLE_NAME = 'employees' AND COLUMN_NAME = 'hr_code'")->fetchColumn();
    if (!$has) $pdo->exec("ALTER TABLE employees ADD COLUMN hr_code VARCHAR(60) NOT NULL DEFAULT ''");
    return $pdo;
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
