<?php
// Overview: what still needs setting up, today's numbers, who is in, and where the time goes.
$today = date('Y-m-d');
$dayStartUtc = gmdate('Y-m-d H:i:s', strtotime("$today 00:00:00"));
$dayEndUtc = gmdate('Y-m-d H:i:s', strtotime("$today 00:00:00 +1 day"));

$staff = db()->query('SELECT * FROM employees WHERE active = 1 ORDER BY name')->fetchAll();
$deviceCount = (int)db()->query('SELECT COUNT(*) FROM devices')->fetchColumn();
$setUp = [];
foreach (db()->query('SELECT DISTINCT employee_id FROM devices')->fetchAll() as $r) $setUp[(int)$r['employee_id']] = true;

$act = db()->prepare("SELECT * FROM activity WHERE day = ? AND account LIKE 'emp-%'");
$act->execute([$today]);
$activity = []; $apps = [];
foreach ($act->fetchAll() as $r) {
    $a = &$activity[$r['account']];
    $a['a'] = ($a['a'] ?? 0) + (int)$r['active_seconds'];
    $a['m'] = ($a['m'] ?? 0) + (int)$r['meeting_seconds'];
    $a['first'] = min($a['first'] ?? '9999', $r['first_active'] ?? '9999');
    $a['last'] = max($a['last'] ?? '', $r['last_active'] ?? '');
    unset($a);
    foreach (json_decode($r['apps'] ?? '{}', true) ?: [] as $k => $v) $apps[$k] = ($apps[$k] ?? 0) + (int)$v;
}
arsort($apps);

$pq = db()->prepare('SELECT * FROM punches WHERE at >= ? AND at < ? ORDER BY at');
$pq->execute([$dayStartUtc, $dayEndUtc]);
$punch = []; $hrSent = 0; $hrFailed = []; $hrWaiting = 0;
foreach ($pq->fetchAll() as $r) {
    $p = &$punch[(int)$r['employee_id']];
    if ($r['kind'] === 'in' && empty($p['in'])) { $p['in'] = $r['at']; $p['place'] = $r['place']; }
    if ($r['kind'] === 'out') $p['out'] = $r['at'];
    $p['hr'] = $r['hr_status'];
    unset($p);
    if ($r['hr_status'] === 'sent') $hrSent++;
    elseif ($r['hr_status'] === 'failed') $hrFailed[] = $r['hr_message'];
    else $hrWaiting++;
}

$inNow = 0; $teamActive = 0;
foreach ($punch as $p) if (!empty($p['in']) && empty($p['out'])) $inNow++;
foreach ($activity as $a) $teamActive += $a['a'];
$pol = policy();
$oldDevices = 0;
if ($pol['min_version'] !== '') {
    foreach (db()->query('SELECT app_version FROM devices')->fetchAll() as $d) if (version_older($d['app_version'], $pol['min_version'])) $oldDevices++;
}

// What an admin still has to do, in order.
$hasKey = setting('uknowva_key') !== '';
$noHrCode = array_filter($staff, fn($e) => trim($e['hr_code'] ?? '') === '');
$notSetUp = array_filter($staff, fn($e) => empty($setUp[(int)$e['id']]));
$steps = [
    ['Add your employees', count($staff) > 0, 'employees', 'Each person gets a setup code for their laptop.'],
    ['Connect Gradii HR', $hasKey, 'settings', 'Paste the uKnowva attendance API key so punches reach hr.gradii.ai.'],
    ['Give everyone their Gradii HR code', count($staff) > 0 && !$noHrCode, 'employees',
        $noHrCode ? count($noHrCode) . ' without one: ' . implode(', ', array_map(fn($e) => $e['name'], array_slice($noHrCode, 0, 3))) . (count($noHrCode) > 3 ? '…' : '') : 'Their hr.gradii.ai username (uKnowva matches punches by it).'],
    ['Set the office location', setting('office_lat') !== '' && setting('office_lon') !== '', 'settings', 'Mac punches then show Office or Remote.'],
    ['Install Coco on every laptop', count($staff) > 0 && !$notSetUp, 'employees',
        $notSetUp ? count($notSetUp) . ' not set up yet: ' . implode(', ', array_map(fn($e) => $e['name'], array_slice($notSetUp, 0, 3))) . (count($notSetUp) > 3 ? '…' : '') : 'Every employee has checked in.'],
];
$todo = count(array_filter($steps, fn($s) => !$s[1]));

layout_start('overview', 'Overview', h(date('l, j F Y')),
    '<a class="btn" href="?page=attendance">' . icon('cal') . ' Attendance</a><a class="btn primary" href="?page=employees#add">' . icon('plus') . ' Add employee</a>');
if ($flash) echo '<div class="flash">' . icon('check') . h($flash) . '</div>';
?>

<?php if ($todo): ?>
<section class="card setup">
  <div class="cardhead"><h2>Finish setting up</h2><span class="muted"><?= count($steps) - $todo ?> of <?= count($steps) ?> done</span></div>
  <div class="progress"><i style="width:<?= round((count($steps) - $todo) * 100 / count($steps)) ?>%"></i></div>
  <ol class="steps">
  <?php foreach ($steps as [$label, $done, $go, $hint]): ?>
    <li class="<?= $done ? 'done' : '' ?>">
      <span class="tick"><?= $done ? icon('check') : '' ?></span>
      <div><b><?= h($label) ?></b><span class="muted"><?= h($hint) ?></span></div>
      <?php if (!$done): ?><a class="btn small" href="?page=<?= $go ?>">Open</a><?php endif; ?>
    </li>
  <?php endforeach; ?>
  </ol>
</section>
<?php endif; ?>

<div class="kpis">
  <div class="kpi"><span>Employees</span><b><?= count($staff) ?></b><small><?= count($staff) - count($notSetUp) ?> with Coco installed</small></div>
  <div class="kpi"><span>Punched in now</span><b><?= $inNow ?></b><small><?= count($punch) ?> punched today</small></div>
  <div class="kpi"><span>Team active time today</span><b><?= duration($teamActive) ?></b><small><?= count($activity) ?> people active</small></div>
  <div class="kpi <?= $hrFailed ? 'warn' : '' ?>"><span>Sent to Gradii HR today</span><b><?= $hrSent ?></b>
    <small><?= $hrFailed ? count($hrFailed) . ' failed' : ($hrWaiting ? $hrWaiting . ' waiting (HR not connected)' : ($hasKey ? 'All punches synced' : 'Gradii HR not connected')) ?></small></div>
</div>

<?php if ($hrFailed): ?>
<div class="alert"><?= icon('alert') ?><div><b>Gradii HR refused <?= count($hrFailed) ?> punch<?= count($hrFailed) > 1 ? 'es' : '' ?> today.</b>
  <span>uKnowva said: “<?= h($hrFailed[count($hrFailed) - 1] ?: 'no reason given') ?>”. Check the API key in Settings and each person's Gradii HR code.</span></div></div>
<?php endif; ?>
<?php if ($oldDevices): ?>
<div class="alert"><?= icon('alert') ?><div><b><?= $oldDevices ?> laptop<?= $oldDevices > 1 ? 's' : '' ?> below Coco <?= h($pol['min_version']) ?>.</b> <span>See Devices.</span></div></div>
<?php endif; ?>

<section class="card">
  <div class="cardhead"><h2>Today</h2><span class="muted">Punches and active time</span></div>
  <?php if (!$staff): ?><p class="empty">No employees yet. <a href="?page=employees#add">Add the first one</a>.</p><?php else: ?>
  <div class="tablewrap"><table class="table">
    <thead><tr><th>Employee</th><th>Punch in</th><th>Punch out</th><th>Where</th><th>Gradii HR</th><th>Active</th><th>Meetings</th><th>First – last activity</th></tr></thead>
    <tbody>
    <?php foreach ($staff as $e):
        $p = $punch[(int)$e['id']] ?? []; $a = $activity['emp-' . $e['id']] ?? null;
        $hr = $p['hr'] ?? ''; ?>
      <tr>
        <td><div class="who"><?= avatar($e['name']) ?><div><b><?= h($e['name']) ?></b><span><?= h($e['role'] ?: '—') ?></span></div></div></td>
        <td><?= !empty($p['in']) ? '<b>' . clock($p['in']) . '</b>' : '<span class="muted">—</span>' ?></td>
        <td><?= !empty($p['out']) ? clock($p['out']) : (!empty($p['in']) ? badge('Working', 'green') : '<span class="muted">—</span>') ?></td>
        <td><?= !empty($p['place']) ? h($p['place']) : '<span class="muted">—</span>' ?></td>
        <td><?= $hr === 'sent' ? badge('Synced', 'green') : ($hr === 'failed' ? badge('Failed', 'red') : ($hr !== '' ? badge('Waiting', 'amber') : '<span class="muted">—</span>')) ?></td>
        <td><?= $a ? duration($a['a']) : '<span class="muted">—</span>' ?></td>
        <td><?= $a && $a['m'] ? duration($a['m']) : '<span class="muted">—</span>' ?></td>
        <td class="muted"><?= $a && $a['first'] !== '9999' ? clock($a['first']) . ' – ' . clock($a['last']) : '—' ?></td>
      </tr>
    <?php endforeach; ?>
    </tbody>
  </table></div>
  <?php endif; ?>
</section>

<section class="card"><div class="cardhead"><h2>Top apps today</h2></div><?= bars($apps, '#6366f1') ?></section>
<p class="foot">Totals from employees who agreed to work tracking: active time, apps and meeting time. No screenshots, keystrokes or page contents.</p>
<?php layout_end();
