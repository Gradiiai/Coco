<?php
// Employees page (included by index.php, never opened directly: private/ is closed to the web).
// Uses $staff, $newcode, $icon, avatar(), h() from index.php.
$csrf = h($_SESSION['csrf']);
$ingest = 'https://' . $_SERVER['HTTP_HOST'] . '/api/ingest.php';
function seen(?string $utc): string {
    if (!$utc) return '<span class="status off">Not set up yet</span>';
    $mins = (time() - strtotime($utc . ' UTC')) / 60;
    if ($mins < 30) return '<span class="status on">Online</span>';
    return '<span class="muted">' . h(date('j M, H:i', strtotime($utc . ' UTC'))) . '</span>';
}
?>
<?php if ($newcode): ?>
<section class="card done">
  <div class="head"><h2>✓ <?= h($newcode['name']) ?> is ready to set up</h2></div>
  <p>This is <?= h($newcode['name']) ?>'s <b>setup code</b>. It is shown only now: copy it before leaving this page. Lost it? Make a new one from the list below.</p>
  <div class="code"><code id="code"><?= h($newcode['token']) ?></code>
    <button type="button" class="pill" onclick="navigator.clipboard.writeText(document.getElementById('code').textContent);this.textContent='Copied'">Copy</button></div>
  <h3>Install on their laptop</h3>
  <ol class="steps">
    <li><b>Windows:</b> run the Coco installer, then the company setup with this code. The Windows installer is being prepared.</li>
    <li><b>Mac:</b> in Terminal, from the Coco folder:
      <pre>MONITORING_URL=<?= h($ingest) ?> \
MONITORING_TOKEN=<?= h($newcode['token']) ?> \
SARVAM_KEY=&lt;company Sarvam key&gt; \
./scripts/company-setup.sh Coco.app</pre></li>
    <li>On first launch, they allow the microphone, speech recognition and accessibility. Their row fills in within 15 minutes.</li>
  </ol>
</section>
<?php endif; ?>

<section class="card" id="add">
  <div class="head"><h2>Add employee</h2></div>
  <form class="addform" method="post">
    <input type="hidden" name="csrf" value="<?= $csrf ?>"><input type="hidden" name="action" value="add">
    <label>Name<input name="name" required maxlength="120" placeholder="Priya Sharma"></label>
    <label>Role<input name="role" maxlength="120" placeholder="Backend Developer"></label>
    <label>Email<input name="email" type="email" maxlength="190" placeholder="priya@gradii.ai"></label>
    <label>Gradii HR code<input name="hr_code" maxlength="60" placeholder="Biometric code in hr.gradii.ai"></label>
    <button class="primary"><?= $icon['plus'] ?> Add employee</button>
  </form>
  <p class="note">Add only people who agreed to work tracking. Each person gets their own setup code; removing them stops their laptop from sending at once.</p>
</section>

<section class="card">
  <div class="head"><h2>Employees</h2><span class="muted">&nbsp;<?= count(array_filter($staff, fn($e) => $e['active'])) ?> active</span></div>
  <?php if (!$staff): ?><div class="empty">No employees yet. Add the first one above.</div><?php endif; ?>
  <div class="list">
  <?php foreach ($staff as $e): ?>
    <div class="emp<?= $e['active'] ? '' : ' gone' ?>">
      <?= avatar($e['name']) ?>
      <div class="info"><b><?= h($e['name']) ?></b><span class="muted small"><?= h($e['role'] ?: '—') ?><?= $e['email'] ? ' · ' . h($e['email']) : '' ?><?= !empty($e['hr_code']) ? ' · HR ' . h($e['hr_code']) : ' · no HR code' ?></span></div>
      <div class="when"><?= $e['active'] ? seen($e['seen']) : '<span class="status off">Removed</span>' ?></div>
      <details class="actions"><summary class="pill">Manage</summary>
        <div class="menu">
          <form method="post" class="addform">
            <input type="hidden" name="csrf" value="<?= $csrf ?>"><input type="hidden" name="action" value="edit"><input type="hidden" name="id" value="<?= (int)$e['id'] ?>">
            <label>Name<input name="name" required maxlength="120" value="<?= h($e['name']) ?>"></label>
            <label>Role<input name="role" maxlength="120" value="<?= h($e['role']) ?>"></label>
            <label>Email<input name="email" type="email" maxlength="190" value="<?= h($e['email']) ?>"></label>
            <label>Gradii HR code<input name="hr_code" maxlength="60" value="<?= h($e['hr_code'] ?? '') ?>" placeholder="Biometric code"></label>
            <button class="pill">Save</button>
          </form>
          <form method="post" onsubmit="return confirm('Make a new setup code? The old one stops working.')">
            <input type="hidden" name="csrf" value="<?= $csrf ?>"><input type="hidden" name="action" value="newcode"><input type="hidden" name="id" value="<?= (int)$e['id'] ?>">
            <button class="pill">New setup code</button>
          </form>
          <?php if ($e['active']): ?>
          <form method="post" onsubmit="return confirm('Remove <?= h(addslashes($e['name'])) ?>? Their laptop stops sending; their past days stay.')">
            <input type="hidden" name="csrf" value="<?= $csrf ?>"><input type="hidden" name="action" value="remove"><input type="hidden" name="id" value="<?= (int)$e['id'] ?>">
            <button class="pill danger">Remove</button>
          </form>
          <?php else: ?>
          <form method="post">
            <input type="hidden" name="csrf" value="<?= $csrf ?>"><input type="hidden" name="action" value="restore"><input type="hidden" name="id" value="<?= (int)$e['id'] ?>">
            <button class="pill">Restore</button>
          </form>
          <form method="post" onsubmit="return confirm('Delete <?= h(addslashes($e['name'])) ?> and all their days for good?')">
            <input type="hidden" name="csrf" value="<?= $csrf ?>"><input type="hidden" name="action" value="delete"><input type="hidden" name="id" value="<?= (int)$e['id'] ?>">
            <button class="pill danger">Delete permanently</button>
          </form>
          <?php endif; ?>
        </div>
      </details>
    </div>
  <?php endforeach; ?>
  </div>
</section>

<section class="card" id="hr">
  <div class="head"><h2>Gradii HR link</h2>
    <?php if (setting('uknowva_key') !== ''): ?><span class="status on">Connected</span><?php else: ?><span class="status off">Not connected</span><?php endif; ?></div>
  <p class="note" style="margin:0 0 12px">Coco's Punch in and Punch out go to hr.gradii.ai through this dashboard. Paste the attendance API key from uKnowva (HR admin → APIs) once: it stays on this server and is never shown again. Give each employee their Gradii HR code above.</p>
  <form class="addform" method="post">
    <input type="hidden" name="csrf" value="<?= $csrf ?>"><input type="hidden" name="action" value="hrlink">
    <label>uKnowva API key<input name="uknowva_key" type="password" autocomplete="off" maxlength="500" placeholder="<?= setting('uknowva_key') !== '' ? 'Saved — paste a new one to replace it' : 'Paste the key' ?>"></label>
    <label>Office latitude<input name="office_lat" maxlength="20" value="<?= h(setting('office_lat')) ?>" placeholder="12.971599"></label>
    <label>Office longitude<input name="office_lon" maxlength="20" value="<?= h(setting('office_lon')) ?>" placeholder="77.594566"></label>
    <label>Office radius (m)<input name="office_radius" type="number" min="50" max="5000" value="<?= h(setting('office_radius', '300')) ?>"></label>
    <button class="primary">Save</button>
  </form>
  <p class="note">Location is read once, at the moment of each punch, and shown here as Office or Remote. No tracking in between.</p>
</section>

<?php
$pol = policy();
$devices = db()->query('SELECT d.*, e.name FROM devices d JOIN employees e ON e.id = d.employee_id ORDER BY d.last_seen DESC LIMIT 200')->fetchAll();
$latest = '';
foreach ($devices as $d) if ($d['app_version'] !== '' && version_compare($d['app_version'], $latest ?: '0', '>')) $latest = $d['app_version'];
$changes = db()->query('SELECT * FROM audit ORDER BY id DESC LIMIT 15')->fetchAll();
?>
<section class="card" id="policy">
  <div class="head"><h2>Company policy</h2><span class="status on">Applies within the hour</span></div>
  <p class="note" style="margin:0 0 12px">Every laptop reads this when Coco starts and every hour after. Employees can still change their own settings until the next check.</p>
  <form method="post" class="policy">
    <input type="hidden" name="csrf" value="<?= $csrf ?>"><input type="hidden" name="action" value="policy">
    <div class="policy-group"><b>Pills in the notch</b>
      <div class="chips">
      <?php foreach (POLICY_PILLS as $pid => $label): ?>
        <label class="chip"><input type="checkbox" name="pills[]" value="<?= h($pid) ?>" <?= in_array($pid, $pol['pills'], true) ? 'checked' : '' ?>> <?= h($label) ?></label>
      <?php endforeach; ?>
      </div>
    </div>
    <div class="policy-group"><b>Features</b>
      <div class="chips">
        <label class="chip"><input type="checkbox" name="voice" value="1" <?= $pol['voice'] ? 'checked' : '' ?>> Mochi speaks (voice replies and greetings)</label>
        <label class="chip"><input type="checkbox" name="tracking" value="1" <?= $pol['tracking'] ? 'checked' : '' ?>> Work tracking</label>
        <label class="chip"><input type="checkbox" name="punch_reminders" value="1" <?= $pol['punch_reminders'] ? 'checked' : '' ?>> Punch reminders (morning, lunch, evening)</label>
      </div>
    </div>
    <div class="addform">
      <label>Minimum Coco version<input name="min_version" maxlength="20" value="<?= h($pol['min_version']) ?>" placeholder="0.6.1"></label>
      <label style="flex:3">Announcement in every notch<input name="announcement" maxlength="280" value="<?= h($pol['announcement']['text'] ?? '') ?>" placeholder="Office closed on Monday for Guru Nanak Jayanti"></label>
      <button class="primary">Save policy</button>
    </div>
  </form>
  <p class="note">An announcement shows once on each laptop; change the text to send a new one, or empty it to stop. Laptops below the minimum version are told to update.</p>
</section>

<section class="card" id="devices">
  <div class="head"><h2>Devices</h2><span class="muted small"><?= count($devices) ?> laptop<?= count($devices) === 1 ? '' : 's' ?><?= $latest ? ' · newest Coco ' . h($latest) : '' ?></span></div>
  <?php if (!$devices): ?><p class="empty">Laptops appear here after Coco's first check-in.</p><?php else: ?>
  <div class="list">
  <?php foreach ($devices as $d):
      $old = version_older($d['app_version'], $pol['min_version'] ?: $latest);
      $mins = (time() - strtotime($d['last_seen'] . ' UTC')) / 60; ?>
    <div class="emp">
      <div class="info"><b><?= h($d['name']) ?></b><span class="muted small"><?= h($d['device']) ?> · <?= h($d['os'] ?: 'unknown OS') ?></span></div>
      <span class="status <?= $old ? 'off' : 'on' ?>">Coco <?= h($d['app_version'] ?: '?') ?><?= $old ? ' · update needed' : '' ?></span>
      <span class="muted small"><?= $mins < 90 ? 'online' : 'seen ' . h(date('d M H:i', strtotime($d['last_seen'] . ' UTC'))) ?></span>
    </div>
  <?php endforeach; ?>
  </div>
  <?php endif; ?>
</section>

<section class="card" id="audit">
  <div class="head"><h2>Recent changes</h2><span class="muted small">Kept for the record</span></div>
  <?php if (!$changes): ?><p class="empty">Changes made on this dashboard show here.</p><?php else: ?>
  <div class="list">
  <?php foreach ($changes as $c): ?>
    <div class="emp"><div class="info"><b><?= h($c['action']) ?></b><span class="muted small"><?= h($c['detail']) ?></span></div>
      <span class="muted small"><?= h(date('d M H:i', strtotime($c['at'] . ' UTC'))) ?> UTC</span></div>
  <?php endforeach; ?>
  </div>
  <?php endif; ?>
</section>
