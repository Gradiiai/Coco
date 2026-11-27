<?php
// Activity log: every change made on this dashboard, newest first.
$changes = db()->query('SELECT * FROM audit ORDER BY id DESC LIMIT 200')->fetchAll();
$names = [];
foreach (db()->query('SELECT id, name FROM employees')->fetchAll() as $e) $names['#' . $e['id']] = $e['name'];

layout_start('log', 'Activity log', 'Every change made on this dashboard, kept for the record');
?>
<section class="card flush">
  <?php if (!$changes): ?><p class="empty">Changes made on this dashboard show here.</p><?php else: ?>
  <div class="tablewrap"><table class="table">
    <thead><tr><th>When (India time)</th><th>What</th><th>Details</th><th>From</th></tr></thead>
    <tbody>
    <?php foreach ($changes as $c): $detail = $names[$c['detail']] ?? $c['detail']; ?>
      <tr>
        <td class="muted nowrap"><?= h(date('j M Y, H:i', strtotime($c['at'] . ' UTC'))) ?></td>
        <td><b><?= h(ACTION_LABELS[$c['action']] ?? $c['action']) ?></b></td>
        <td><?= h($detail) ?></td>
        <td class="muted"><?= h($c['ip']) ?></td>
      </tr>
    <?php endforeach; ?>
    </tbody>
  </table></div>
  <?php endif; ?>
</section>
<?php layout_end();
