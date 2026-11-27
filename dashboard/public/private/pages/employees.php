<?php
// Employees: the list (with their Gradii HR code and whether Coco is set up), add, edit,
// new setup code, remove / restore / delete. A new code is shown once, right after it is made.
$staff = db()->query("SELECT e.*, (SELECT MAX(d.last_seen) FROM devices d WHERE d.employee_id = e.id) AS seen,
    (SELECT COUNT(*) FROM devices d WHERE d.employee_id = e.id) AS laptops
    FROM employees e ORDER BY e.active DESC, e.name")->fetchAll();
$active = count(array_filter($staff, fn($e) => $e['active']));

layout_start('employees', 'Employees', $active . ' active' . (count($staff) > $active ? ' · ' . (count($staff) - $active) . ' removed' : ''),
    '<a class="btn primary" href="#add">' . icon('plus') . ' Add employee</a>');
if ($flash) echo '<div class="flash">' . icon('check') . h($flash) . '</div>';
?>

<?php if ($newcode): ?>
<section class="card newcode">
  <div class="cardhead"><h2><?= icon('check') ?> Setup code for <?= h($newcode['name']) ?></h2></div>
  <p>Copy it now: it is shown only once. Lost it? Use <b>New setup code</b> in the list.</p>
  <div class="code"><code id="code"><?= h($newcode['token']) ?></code>
    <button type="button" class="btn small" onclick="navigator.clipboard.writeText(document.getElementById('code').textContent);this.textContent='Copied'">Copy</button></div>
  <div class="two">
    <div><h3>Windows</h3><ol>
      <li>Run <b>Coco-Windows-setup.exe</b> (on “Windows protected your PC”: More info → Run anyway).</li>
      <li>In Coco: <b>Settings → Integrations → Gradii → Company</b>, paste the code, <b>Link this computer</b>.</li>
      <li>Same page, <b>Gradii HR</b>: sign in with their hr.gradii.ai account for leaves.</li></ol></div>
    <div><h3>Mac</h3><ol>
      <li>In Terminal, from the Coco folder:<pre>MONITORING_URL=https://<?= h($_SERVER['HTTP_HOST']) ?>/api/ingest.php \
MONITORING_TOKEN=<?= h($newcode['token']) ?> \
./scripts/company-setup.sh Coco.app</pre></li>
      <li>On first launch, allow the microphone, speech recognition and accessibility.</li></ol></div>
  </div>
  <p class="muted">Their row shows “Set up” within a few minutes of linking.</p>
</section>
<?php endif; ?>

<section class="card flush">
  <?php if (!$staff): ?><p class="empty">No employees yet. Add the first one below.</p><?php else: ?>
  <div class="tablewrap"><table class="table">
    <thead><tr><th>Employee</th><th>Email</th><th>Gradii HR code</th><th>Coco</th><th>Last seen</th><th></th></tr></thead>
    <tbody>
    <?php foreach ($staff as $e): $id = (int)$e['id']; ?>
      <tr class="<?= $e['active'] ? '' : 'gone' ?>">
        <td><div class="who"><?= avatar($e['name']) ?><div><b><?= h($e['name']) ?></b><span><?= h($e['role'] ?: '—') ?></span></div></div></td>
        <td><?= $e['email'] ? h($e['email']) : '<span class="muted">—</span>' ?></td>
        <td><?= trim($e['hr_code'] ?? '') !== '' ? '<code>' . h($e['hr_code']) . '</code>' : badge('Missing', 'amber') ?></td>
        <td><?= !$e['active'] ? badge('Removed') : ($e['laptops'] ? badge('Set up', 'green') : badge('Not set up', 'amber')) ?></td>
        <td class="muted"><?= h(seen($e['seen'])) ?></td>
        <td class="right">
          <details class="menu">
            <summary class="btn small">Manage</summary>
            <div class="pop">
              <form method="post" class="form">
                <?= form_fields('edit', 'employees', ['id' => $id]) ?>
                <label>Name<input name="name" required maxlength="120" value="<?= h($e['name']) ?>"></label>
                <label>Role<input name="role" maxlength="120" value="<?= h($e['role']) ?>"></label>
                <label>Email<input name="email" type="email" maxlength="190" value="<?= h($e['email']) ?>"></label>
                <label>Gradii HR code<input name="hr_code" maxlength="60" value="<?= h($e['hr_code'] ?? '') ?>" placeholder="Their hr.gradii.ai username, e.g. priya.sharma"></label>
                <button class="btn primary">Save</button>
              </form>
              <div class="poprow">
                <form method="post" onsubmit="return confirm('Make a new setup code for <?= h(addslashes($e['name'])) ?>? The old one stops working.')">
                  <?= form_fields('newcode', 'employees', ['id' => $id]) ?><button class="btn small">New setup code</button></form>
                <?php if ($e['active']): ?>
                <form method="post" onsubmit="return confirm('Remove <?= h(addslashes($e['name'])) ?>? Their laptop stops sending; their past days stay.')">
                  <?= form_fields('remove', 'employees', ['id' => $id]) ?><button class="btn small danger">Remove</button></form>
                <?php else: ?>
                <form method="post"><?= form_fields('restore', 'employees', ['id' => $id]) ?><button class="btn small">Restore</button></form>
                <form method="post" onsubmit="return confirm('Delete <?= h(addslashes($e['name'])) ?> and all their days for good?')">
                  <?= form_fields('delete', 'employees', ['id' => $id]) ?><button class="btn small danger">Delete for good</button></form>
                <?php endif; ?>
              </div>
            </div>
          </details>
        </td>
      </tr>
    <?php endforeach; ?>
    </tbody>
  </table></div>
  <?php endif; ?>
</section>

<section class="card" id="add">
  <div class="cardhead"><h2>Add employee</h2></div>
  <form method="post" class="form row">
    <?= form_fields('add', 'employees') ?>
    <label>Name<input name="name" required maxlength="120" placeholder="Priya Sharma"></label>
    <label>Role<input name="role" maxlength="120" placeholder="Backend Developer"></label>
    <label>Email<input name="email" type="email" maxlength="190" placeholder="priya@gradii.ai"></label>
    <label>Gradii HR code<input name="hr_code" maxlength="60" placeholder="Their hr.gradii.ai username, e.g. priya.sharma"></label>
    <button class="btn primary"><?= icon('plus') ?> Add</button>
  </form>
  <p class="muted small">Add only people who agreed to work tracking. Each person gets their own setup code; removing them stops their laptop from sending at once.</p>
</section>
<?php layout_end();
