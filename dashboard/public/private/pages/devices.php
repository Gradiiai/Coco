<?php
// Devices: every laptop that checked in, its Coco version and when it was last seen.
$pol = policy();
$devices = db()->query('SELECT d.*, e.name, e.active FROM devices d JOIN employees e ON e.id = d.employee_id ORDER BY d.last_seen DESC LIMIT 500')->fetchAll();
$latest = '';
foreach ($devices as $d) if ($d['app_version'] !== '' && version_compare($d['app_version'], $latest ?: '0', '>')) $latest = $d['app_version'];
$online = count(array_filter($devices, fn($d) => (time() - strtotime($d['last_seen'] . ' UTC')) < 90 * 60));

layout_start('devices', 'Devices', count($devices) . ' laptop' . (count($devices) === 1 ? '' : 's') . ' · ' . $online . ' seen in the last 90 min'
    . ($latest ? ' · newest Coco ' . h($latest) : ''));
?>
<section class="card flush">
  <?php if (!$devices): ?><p class="empty">Laptops appear here after Coco's first check-in (when it starts, then every hour).</p><?php else: ?>
  <div class="tablewrap"><table class="table">
    <thead><tr><th>Employee</th><th>Computer</th><th>System</th><th>Coco</th><th>Last seen</th></tr></thead>
    <tbody>
    <?php foreach ($devices as $d): $old = version_older($d['app_version'], $pol['min_version'] ?: $latest); ?>
      <tr class="<?= $d['active'] ? '' : 'gone' ?>">
        <td><div class="who"><?= avatar($d['name']) ?><div><b><?= h($d['name']) ?></b></div></div></td>
        <td><?= h($d['device']) ?></td>
        <td class="muted"><?= h($d['os'] ?: '—') ?></td>
        <td><?= badge(($d['app_version'] ?: '?') . ($old ? ' · update needed' : ''), $old ? 'amber' : 'green') ?></td>
        <td class="muted"><?= h(seen($d['last_seen'])) ?></td>
      </tr>
    <?php endforeach; ?>
    </tbody>
  </table></div>
  <?php endif; ?>
</section>
<p class="foot">Coco never updates itself. To require a version, set the minimum in Settings → Company policy: laptops below it are told to ask for the update.</p>
<?php layout_end();
