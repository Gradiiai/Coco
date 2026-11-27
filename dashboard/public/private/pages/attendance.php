<?php
// Attendance: one week, one row per employee — punch in/out and active hours per day.
$day = preg_match('/^\d{4}-\d{2}-\d{2}$/', $_GET['day'] ?? '') ? $_GET['day'] : date('Y-m-d');
$todayStr = date('Y-m-d');
$monday = date('Y-m-d', strtotime('monday this week', strtotime($day)));
$days = [];
for ($i = 0; $i < 7; $i++) $days[] = date('Y-m-d', strtotime("$monday +$i day"));

$staff = db()->query('SELECT * FROM employees WHERE active = 1 ORDER BY name')->fetchAll();
$act = db()->prepare("SELECT account, day, SUM(active_seconds) a, SUM(meeting_seconds) m FROM activity
    WHERE day BETWEEN ? AND ? AND account LIKE 'emp-%' GROUP BY account, day");
$act->execute([$days[0], $days[6]]);
$hours = [];
foreach ($act->fetchAll() as $r) $hours[$r['account']][$r['day']] = ['a' => (int)$r['a'], 'm' => (int)$r['m']];

$pq = db()->prepare('SELECT employee_id, kind, at FROM punches WHERE at >= ? AND at < ? ORDER BY at');
$pq->execute([gmdate('Y-m-d H:i:s', strtotime("$days[0] 00:00:00")), gmdate('Y-m-d H:i:s', strtotime("$days[6] 00:00:00 +1 day"))]);
$punch = [];
foreach ($pq->fetchAll() as $r) {
    $d = date('Y-m-d', strtotime($r['at'] . ' UTC'));
    $p = &$punch[(int)$r['employee_id']][$d];
    if ($r['kind'] === 'in' && empty($p['in'])) $p['in'] = $r['at'];
    if ($r['kind'] === 'out') $p['out'] = $r['at'];
    unset($p);
}

$prev = date('Y-m-d', strtotime("$monday -7 day"));
$next = date('Y-m-d', strtotime("$monday +7 day"));
$range = date('j M', strtotime($days[0])) . ' – ' . date('j M Y', strtotime($days[6]));
$nav = '<a class="btn icon" href="?page=attendance&day=' . h($prev) . '" aria-label="Previous week">' . icon('left') . '</a>'
     . '<form method="get" class="datepick"><input type="hidden" name="page" value="attendance"><input type="date" name="day" value="' . h($day) . '" onchange="this.form.submit()" aria-label="Pick a day"></form>'
     . '<a class="btn icon" href="?page=attendance&day=' . h($next) . '" aria-label="Next week">' . icon('right') . '</a>'
     . '<a class="btn" href="?page=attendance">This week</a>';
layout_start('attendance', 'Attendance', h($range), $nav);
?>
<section class="card flush">
  <?php if (!$staff): ?><p class="empty">No employees yet. <a href="?page=employees#add">Add the first one</a>.</p><?php else: ?>
  <div class="tablewrap"><table class="table week">
    <thead><tr><th>Employee</th>
      <?php foreach ($days as $d): $wk = (int)date('N', strtotime($d)) >= 6; ?>
        <th class="<?= $d === $todayStr ? 'today' : '' ?><?= $wk ? ' weekend' : '' ?>"><?= date('D', strtotime($d)) ?> <span><?= date('j', strtotime($d)) ?></span></th>
      <?php endforeach; ?><th>Week</th></tr></thead>
    <tbody>
    <?php foreach ($staff as $e): $acc = 'emp-' . $e['id']; $total = 0; ?>
      <tr>
        <td><div class="who"><?= avatar($e['name']) ?><div><b><?= h($e['name']) ?></b><span><?= h($e['role'] ?: '—') ?></span></div></div></td>
        <?php foreach ($days as $d):
            $wk = (int)date('N', strtotime($d)) >= 6;
            $a = $hours[$acc][$d]['a'] ?? 0; $m = $hours[$acc][$d]['m'] ?? 0; $total += $a;
            $p = $punch[(int)$e['id']][$d] ?? null;
            $lvl = $a >= 6 * 3600 ? 'full' : ($a >= 3 * 3600 ? 'mid' : 'low'); ?>
          <td class="<?= $d === $todayStr ? 'today' : '' ?><?= $wk ? ' weekend' : '' ?>">
            <?php if ($a || $p): ?>
              <div class="daycell">
                <?php if ($a): ?><b class="lvl <?= $lvl ?>"><?= duration($a) ?></b><?php endif; ?>
                <?php if ($p): ?><span><?= !empty($p['in']) ? clock($p['in']) : '—' ?> → <?= !empty($p['out']) ? clock($p['out']) : '…' ?></span><?php endif; ?>
                <?php if ($m): ?><span><?= duration($m) ?> meetings</span><?php endif; ?>
              </div>
            <?php else: ?><span class="muted">—</span><?php endif; ?>
          </td>
        <?php endforeach; ?>
        <td><b><?= $total ? duration($total) : '—' ?></b></td>
      </tr>
    <?php endforeach; ?>
    </tbody>
  </table></div>
  <?php endif; ?>
</section>
<div class="legend">
  <span><i class="key full"></i>6 h or more</span><span><i class="key mid"></i>3–6 h</span><span><i class="key low"></i>under 3 h</span>
  <span>Active time counts only while the laptop is in use (idle after 2 minutes). Punch times are India time.</span>
</div>
<?php layout_end();
