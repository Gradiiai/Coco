<?php
// Settings: the Gradii HR link (uKnowva key), the office location, and the company policy.
$pol = policy();
$hasKey = setting('uknowva_key') !== '';
$last = db()->query("SELECT at, hr_status, hr_message FROM punches WHERE hr_status IN ('sent','failed') ORDER BY id DESC LIMIT 1")->fetch();
$noCode = (int)db()->query("SELECT COUNT(*) FROM employees WHERE active = 1 AND TRIM(hr_code) = ''")->fetchColumn();

layout_start('settings', 'Settings', 'Gradii HR link, office location and the company policy every laptop follows');
if ($flash) echo '<div class="flash">' . icon('check') . h($flash) . '</div>';
?>
<section class="card" id="hr">
  <div class="cardhead"><h2><?= icon('link') ?> Gradii HR link</h2><?= $hasKey ? badge('Connected', 'green') : badge('Not connected', 'amber') ?></div>
  <p class="lead">Coco's Punch in and Punch out reach hr.gradii.ai through this server, with uKnowva's attendance API key. The key stays here: it is never shown again or sent to any laptop.</p>
  <?php if ($last && $hasKey): ?>
    <p class="status-line <?= $last['hr_status'] === 'sent' ? 'ok' : 'bad' ?>">
      Last punch sent to Gradii HR at <?= h(date('j M, H:i', strtotime($last['at'] . ' UTC'))) ?>:
      <b><?= $last['hr_status'] === 'sent' ? 'accepted' : 'refused' ?></b><?= $last['hr_status'] === 'failed' && $last['hr_message'] ? ' — “' . h($last['hr_message']) . '”' : '' ?>
    </p>
  <?php endif; ?>
  <form method="post" class="form row">
    <?= form_fields('hrlink', 'settings') ?>
    <label class="wide">uKnowva attendance API key<input name="uknowva_key" type="password" autocomplete="off" maxlength="500"
      placeholder="<?= $hasKey ? 'Saved. Paste a new key to replace it' : 'Paste the bearer token from uKnowva' ?>"></label>
    <button class="btn primary"><?= $hasKey ? 'Replace key' : 'Connect' ?></button>
    <?php if ($hasKey): ?><label class="check"><input type="checkbox" name="forget_key" value="1"> Disconnect (forget the key)</label><?php endif; ?>
  </form>
  <ul class="hints">
    <li>Get the key in hr.gradii.ai's admin (APIs / API integration, token for the attendance API), or ask helpdesk@uknowva.com for an API bearer token for <b>hr.gradii.ai</b>.</li>
    <li>Each employee also needs their <b>Gradii HR code</b> (their hr.gradii.ai username, which uKnowva uses as the biometric code) on the Employees page<?= $noCode ? ': <a href="?page=employees">' . $noCode . ' still missing</a>' : '' ?>.</li>
    <li>Check it works: punch in from Coco, then look at Overview → Gradii HR column (Synced or Failed, with uKnowva's reason).</li>
  </ul>
</section>

<section class="card" id="office">
  <div class="cardhead"><h2>Office location</h2><?= setting('office_lat') !== '' ? badge('Set', 'green') : badge('Not set', 'amber') ?></div>
  <p class="lead">A Mac punch within this distance of the office is marked Office, otherwise Remote. Location is read once, at the moment of the punch. Windows punches show “Location off”.</p>
  <form method="post" class="form row">
    <?= form_fields('office', 'settings') ?>
    <label>Latitude<input name="office_lat" maxlength="20" inputmode="decimal" value="<?= h(setting('office_lat')) ?>" placeholder="28.459497"></label>
    <label>Longitude<input name="office_lon" maxlength="20" inputmode="decimal" value="<?= h(setting('office_lon')) ?>" placeholder="77.026634"></label>
    <label>Radius (metres)<input name="office_radius" type="number" min="50" max="5000" value="<?= h(setting('office_radius', '300')) ?>"></label>
    <button class="btn primary">Save location</button>
  </form>
  <p class="muted small">Find the numbers in Google Maps: right-click the office, the first line is “latitude, longitude”.</p>
</section>

<section class="card" id="policy">
  <div class="cardhead"><h2>Company policy</h2><span class="muted">Every laptop applies it within the hour</span></div>
  <form method="post" class="form">
    <?= form_fields('policy', 'settings') ?>
    <fieldset><legend>Pills shown in Coco</legend>
      <div class="chips">
      <?php foreach (POLICY_PILLS as $pid => $label): ?>
        <label class="chip"><input type="checkbox" name="pills[]" value="<?= h($pid) ?>" <?= in_array($pid, $pol['pills'], true) ? 'checked' : '' ?>> <?= h($label) ?></label>
      <?php endforeach; ?>
      </div>
    </fieldset>
    <fieldset><legend>Features</legend>
      <div class="toggles">
        <label class="toggle"><input type="checkbox" name="tracking" value="1" <?= $pol['tracking'] ? 'checked' : '' ?>><span></span><div><b>Work tracking</b><small>Active time, apps and meeting time, sent every 15 minutes</small></div></label>
        <label class="toggle"><input type="checkbox" name="punch_reminders" value="1" <?= $pol['punch_reminders'] ? 'checked' : '' ?>><span></span><div><b>Punch reminders</b><small>Morning, lunch and end-of-day cards (a click still does the punch)</small></div></label>
        <label class="toggle"><input type="checkbox" name="voice" value="1" <?= $pol['voice'] ? 'checked' : '' ?>><span></span><div><b>Mochi speaks</b><small>Voice replies and greetings (Mac)</small></div></label>
      </div>
    </fieldset>
    <div class="form row">
      <label>Minimum Coco version<input name="min_version" maxlength="20" value="<?= h($pol['min_version']) ?>" placeholder="0.6.1"></label>
      <label class="wide">Announcement on every laptop<input name="announcement" maxlength="280" value="<?= h($pol['announcement']['text'] ?? '') ?>" placeholder="Office closed on Friday for Guru Nanak Jayanti"></label>
    </div>
    <div><button class="btn primary">Save policy</button></div>
  </form>
  <p class="muted small">An announcement shows once on each laptop: change the text to send a new one, empty it to stop. Laptops below the minimum version are told to ask for the update.</p>
</section>
<?php layout_end();
