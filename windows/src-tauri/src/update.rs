// "Coco 0.6.2 is out" in the island, and on Windows one click to install it.
//
// Coco (Gradii) updates from Gradii only, never from GitHub: the upstream
// updater would install the official Coucou over Coco (it did on the Mac,
// 2026-11-20). The feed is two files on coco.gradii.ai:
//
//   /updates/windows.manifest      JSON: app, platform, version, notes, assets
//                                  (name, url, size, sha256)
//   /updates/windows.manifest.sig  Base64 Ed25519 signature of those exact bytes
//
// The manifest is trusted only when its signature checks against the public
// key built into Coco (src-tauri/coco-update-key.pub). The private key never
// leaves the publisher's Mac Keychain (windows/scripts/coco-update.mjs), so a
// compromised web server can't push an installer: it can only withhold one.
// Without a key in the build, the updater stays off (fails closed).
//
// Coco looks at launch and every 6 hours (company app: on unless turned off in
// Settings → General → Updates). The installer this copy came from — the
// per-user setup.exe in %LOCALAPPDATA%\Coco, the per-machine .msi under
// Program Files\Coco — is downloaded from coco.gradii.ai only (no redirects),
// checked against the signed SHA-256 and size, then run after a click on
// "Update now"; Coco quits and the installer starts it again.
//
// The rules are pure functions below, unit-tested at the bottom of the file.

use std::path::{Path, PathBuf};
use std::sync::{Mutex, MutexGuard, OnceLock, PoisonError};
use std::time::Duration;

use reqwest::Url;
use serde::{Deserialize, Serialize};
use serde_json::Value;
use tauri::{AppHandle, Emitter};

use crate::i18n::t;
use crate::island::WINDOW_LABEL;

/// The only host Coco's updates come from.
pub const UPDATE_HOST: &str = "coco.gradii.ai";
/// Where "What's new" goes when no release is known.
pub const RELEASES_PAGE: &str = "https://coco.gradii.ai/";

/// This platform's feed. Linux builds aren't handed out by Gradii: they only
/// learn a version is out.
#[cfg(windows)]
pub const PLATFORM: &str = "windows";
#[cfg(not(windows))]
pub const PLATFORM: &str = "linux";

/// The Ed25519 public key (32 bytes, Base64) that signs the feed, written by
/// `node scripts/coco-update.mjs init`. Empty: the updater stays off.
const UPDATE_PUBLIC_KEY: &str = include_str!("../coco-update-key.pub");

/// The updater is off when this build carries no signing key.
pub fn self_update_disabled() -> bool {
    public_key().is_none()
}

fn public_key() -> Option<Vec<u8>> {
    use base64::Engine;
    let line = UPDATE_PUBLIC_KEY.lines().map(str::trim).find(|l| !l.is_empty() && !l.starts_with('#'))?;
    base64::engine::general_purpose::STANDARD.decode(line).ok().filter(|k| k.len() == 32)
}

fn feed_url(file: &str) -> String {
    format!("https://{UPDATE_HOST}/updates/{PLATFORM}.{file}")
}

/// Once allowed, a look every 6 hours.
pub const CHECK_INTERVAL: i64 = 6 * 3600;
/// "Later", or the card shown once: that version stays quiet for a day. A newer one shows at once.
pub const SNOOZE: i64 = 24 * 3600;
/// The first look, after launch: never on top of the greeting.
const FIRST_TICK: Duration = Duration::from_secs(30);
/// How often the schedule is looked at; the feed is only fetched when `should_check` says so.
const TICK: Duration = Duration::from_secs(3600);
/// An installer bigger than this is not Coco's (0.5.0's .msi is 14 MB).
const MAX_INSTALLER: u64 = 512 * 1024 * 1024;

// ── Releases ──────────────────────────────────────────────────────────────────

#[derive(Clone, Debug, PartialEq)]
pub struct Asset {
    pub name: String,
    pub url: String,
    pub size: u64,
    /// The signed SHA-256 of the file, `sha256:<hex>`.
    pub digest: Option<String>,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Release {
    pub version: String,
    pub tag: String,
    pub page_url: String,
    /// The first "What's new" line, without its Markdown.
    pub headline: Option<String>,
    pub assets: Vec<Asset>,
}

/// "0.6.2" (2 to 4 numeric parts); "0.6.2-beta", "v0.6", "1" → false.
pub fn valid_version(v: &str) -> bool {
    let parts: Vec<&str> = v.split('.').collect();
    (2..=4).contains(&parts.len()) && parts.iter().all(|p| !p.is_empty() && p.len() <= 9 && p.bytes().all(|b| b.is_ascii_digit()))
}

fn numbers(v: &str) -> Vec<u64> {
    v.split('.').map(|p| p.parse().unwrap_or(0)).collect()
}

/// Numeric comparison: 0.10.0 is newer than 0.9.3, 0.5.1 than 0.5.
pub fn is_newer(a: &str, than: &str) -> bool {
    let (x, y) = (numbers(a), numbers(than));
    for i in 0..x.len().max(y.len()) {
        let (l, r) = (x.get(i).copied().unwrap_or(0), y.get(i).copied().unwrap_or(0));
        if l != r {
            return l > r;
        }
    }
    false
}

/// GitHub hosts, for the WhatsApp gateway download (whatsapp/install.rs). Never
/// Coco's own updates: those come from `UPDATE_HOST` only.
pub fn allowed_host(host: Option<&str>) -> bool {
    let Some(h) = host.map(str::to_ascii_lowercase) else { return false };
    h == "github.com" || h == "api.github.com" || h.ends_with(".githubusercontent.com")
}

pub fn allowed_url(url: &str) -> bool {
    Url::parse(url).is_ok_and(|u| u.scheme() == "https" && allowed_host(u.host_str()))
}

/// Only coco.gradii.ai, over https, serves Coco's updates.
pub fn update_url_ok(url: &str) -> bool {
    Url::parse(url).is_ok_and(|u| {
        u.scheme() == "https" && u.host_str().is_some_and(|h| h.eq_ignore_ascii_case(UPDATE_HOST)) && u.port().is_none()
    })
}

/// Whether `sig_b64` is the Ed25519 signature of exactly `manifest` by `key`.
pub fn signature_ok(manifest: &[u8], sig_b64: &[u8], key: &[u8]) -> bool {
    use base64::Engine;
    let Ok(text) = std::str::from_utf8(sig_b64) else { return false };
    let Ok(sig) = base64::engine::general_purpose::STANDARD.decode(text.trim()) else { return false };
    ring::signature::UnparsedPublicKey::new(&ring::signature::ED25519, key).verify(manifest, &sig).is_ok()
}

/// The release a signed manifest describes, for this platform only. Assets
/// that aren't served from coco.gradii.ai or have no valid SHA-256 are dropped.
pub fn parse_manifest(json: &[u8], platform: &str) -> Option<Release> {
    let v: Value = serde_json::from_slice(json).ok()?;
    if v.get("app")?.as_str()? != "coco" || v.get("platform")?.as_str()? != platform {
        return None;
    }
    let version = v.get("version")?.as_str()?.to_string();
    if !valid_version(&version) {
        return None;
    }
    let page_url = v
        .get("page")
        .and_then(Value::as_str)
        .filter(|u| update_url_ok(u))
        .unwrap_or(RELEASES_PAGE)
        .to_string();
    let headline = v
        .get("notes")
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|n| !n.is_empty())
        .map(|n| if n.chars().count() > 70 { format!("{}…", n.chars().take(68).collect::<String>()) } else { n.to_string() });
    let assets = v
        .get("assets")
        .and_then(Value::as_array)
        .map(|list| {
            list.iter()
                .filter_map(|a| {
                    let url = a.get("url")?.as_str()?.to_string();
                    let name = a.get("name")?.as_str()?.to_string();
                    let sha = a.get("sha256")?.as_str()?;
                    let digest = parse_digest(&format!("sha256:{sha}"))?;
                    update_url_ok(&url).then(|| Asset {
                        name,
                        url,
                        size: a.get("size").and_then(Value::as_u64).unwrap_or(0),
                        digest: Some(format!("sha256:{digest}")),
                    })
                })
                .collect()
        })
        .unwrap_or_default();
    Some(Release { tag: version.clone(), version, page_url, headline, assets })
}

/// "sha256:E823…" → the 64 lowercase hex digits; anything else → None.
pub fn parse_digest(digest: &str) -> Option<String> {
    let hex = digest.strip_prefix("sha256:")?;
    (hex.len() == 64 && hex.bytes().all(|b| b.is_ascii_hexdigit())).then(|| hex.to_ascii_lowercase())
}

// ── How this copy was installed ───────────────────────────────────────────────

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub enum InstallKind {
    /// The per-user setup.exe (NSIS): %LOCALAPPDATA%\Coco.
    Setup,
    /// The per-machine .msi (WiX): Program Files\Coco.
    Msi,
    /// Anything else — the portable exe, a build, Linux: the release page only.
    Manual,
}

/// The install folder's name, lowercase: tauri.conf.json's productName.
const INSTALL_DIR: &str = "coco";

/// A Windows path for comparing: backslashes, no trailing one, lowercase.
fn win_path(p: &str) -> String {
    p.replace('/', "\\").trim_end_matches('\\').to_lowercase()
}

/// The installer that put `exe` where it is, from its folder alone: Tauri's
/// NSIS installer (per user) uses %LOCALAPPDATA%\Coco, its MSI (per machine)
/// Program Files\Coco (the product name in tauri.conf.json). `has_uninstaller` is whether NSIS's uninstall.exe sits
/// next to it, so a portable exe someone copied into that folder isn't taken
/// for an installed one.
#[cfg_attr(not(windows), allow(dead_code))]
pub fn install_kind(exe: &str, has_uninstaller: bool, local_app_data: Option<&str>, program_files: &[String]) -> InstallKind {
    let exe = win_path(exe);
    let Some((dir, _)) = exe.rsplit_once('\\') else { return InstallKind::Manual };
    if let Some(local) = local_app_data.filter(|l| !l.trim().is_empty()) {
        if dir == format!("{}\\{INSTALL_DIR}", win_path(local)) {
            return if has_uninstaller { InstallKind::Setup } else { InstallKind::Manual };
        }
    }
    if program_files.iter().filter(|p| !p.trim().is_empty()).any(|p| dir == format!("{}\\{INSTALL_DIR}", win_path(p))) {
        return InstallKind::Msi;
    }
    InstallKind::Manual
}

/// The release asset for an install kind: exactly the name scripts/pack.mjs
/// gives it, nothing else.
pub fn asset_name(kind: InstallKind, version: &str) -> Option<String> {
    match kind {
        InstallKind::Setup => Some(format!("Coco-Windows-{version}-setup.exe")),
        InstallKind::Msi => Some(format!("Coco-Windows-{version}.msi")),
        InstallKind::Manual => None,
    }
}

pub fn pick_asset(release: &Release, kind: InstallKind) -> Option<&Asset> {
    let name = asset_name(kind, &release.version)?;
    release.assets.iter().find(|a| a.name == name && update_url_ok(&a.url))
}

/// What runs the downloaded installer. The setup.exe with Tauri's own update
/// flags: `/P` passive (a progress bar, no questions), `/UPDATE` (no "reinstall
/// or uninstall?" step, the old uninstaller never runs, shortcuts are left as
/// they are), `/R` (start Coco again once done). The MSI through msiexec,
/// passive, with Tauri's `AUTOLAUNCHAPP` to start it again; being per machine
/// it asks for admin rights, as installing it by hand does.
pub fn installer_command(kind: InstallKind, file: &Path, system_root: Option<&str>) -> Option<(PathBuf, Vec<String>)> {
    let file_arg = file.to_string_lossy().to_string();
    match kind {
        InstallKind::Setup => Some((file.to_path_buf(), vec!["/P".into(), "/UPDATE".into(), "/R".into()])),
        InstallKind::Msi => {
            let msiexec = match system_root.filter(|r| !r.trim().is_empty()) {
                Some(root) => PathBuf::from(format!("{}\\System32\\msiexec.exe", root.trim_end_matches(['\\', '/']))),
                None => PathBuf::from("msiexec.exe"),
            };
            Some((msiexec, vec!["/i".into(), file_arg, "/passive".into(), "AUTOLAUNCHAPP=True".into()]))
        }
        InstallKind::Manual => None,
    }
}

// ── Schedule ──────────────────────────────────────────────────────────────────

/// A clock set back counts as due, so a wrong date can't stop the checks for good.
fn due(last: Option<i64>, now: i64, interval: i64) -> bool {
    last.is_none_or(|last| now - last >= interval || now < last)
}

pub fn should_check(last: Option<i64>, now: i64) -> bool {
    due(last, now, CHECK_INTERVAL)
}

/// Whether Mochi says "Coco X is out": newer than what runs, and not shown
/// or put off for that version in the last day.
pub fn should_announce(version: &str, current: &str, snoozed_version: Option<&str>, snoozed_at: Option<i64>, now: i64) -> bool {
    if !is_newer(version, current) {
        return false;
    }
    !(snoozed_version == Some(version) && !due(snoozed_at, now, SNOOZE))
}

// ── State ─────────────────────────────────────────────────────────────────────

/// update.json in the config folder. Not secrets.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
struct Prefs {
    /// None or true: Coco looks at coco.gradii.ai on its own (a company app, on
    /// by default). false: turned off in Settings, only "Check now".
    consent: Option<bool>,
    last_check: Option<i64>,
    snoozed_version: Option<String>,
    snoozed_at: Option<i64>,
    asked_at: Option<i64>,
}

#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(tag = "kind", rename_all = "camelCase")]
pub enum Phase {
    Idle,
    Downloading { fraction: f64 },
    Verifying,
    Installing,
    Error { message: String },
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub enum CheckState {
    None,
    Checking,
    UpToDate,
    Unreachable,
}

#[derive(Clone, Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct LatestView {
    version: String,
    headline: Option<String>,
    page_url: String,
}

/// What the island and the settings window show.
#[derive(Clone, Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Status {
    consent: Option<bool>,
    current: String,
    latest: Option<LatestView>,
    /// "Update now" can install it here (Windows, setup.exe or MSI install).
    can_install: bool,
    phase: Phase,
    check: CheckState,
    platform: &'static str,
}

struct Inner {
    prefs: Prefs,
    latest: Option<Release>,
    phase: Phase,
    check: CheckState,
}

impl Inner {
    fn busy(&self) -> bool {
        matches!(self.phase, Phase::Downloading { .. } | Phase::Verifying | Phase::Installing)
    }
}

fn state() -> MutexGuard<'static, Inner> {
    static S: OnceLock<Mutex<Inner>> = OnceLock::new();
    S.get_or_init(|| {
        Mutex::new(Inner { prefs: load_prefs(), latest: None, phase: Phase::Idle, check: CheckState::None })
    })
    .lock()
    .unwrap_or_else(PoisonError::into_inner)
}

pub fn current_version() -> &'static str {
    env!("CARGO_PKG_VERSION")
}

fn now() -> i64 {
    std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_secs() as i64).unwrap_or(0)
}

fn prefs_path() -> PathBuf {
    crate::platform::config_dir().join("update.json")
}

fn load_prefs() -> Prefs {
    std::fs::read(prefs_path()).ok().and_then(|b| serde_json::from_slice(&b).ok()).unwrap_or_default()
}

fn save_prefs(prefs: &Prefs) {
    let path = prefs_path();
    let Some(dir) = path.parent() else { return };
    let temp = path.with_extension(format!("json.coucou-{}", std::process::id()));
    let written = crate::platform::ensure_private_dir(dir)
        .and_then(|()| serde_json::to_vec(prefs).map_err(std::io::Error::other))
        .and_then(|json| std::fs::write(&temp, json))
        .and_then(|()| std::fs::rename(&temp, &path));
    if let Err(err) = written {
        let _ = std::fs::remove_file(&temp);
        crate::log::line(format!("update: could not save update.json: {err}"));
    }
}

/// How this copy was installed, for "Update now".
pub fn this_install() -> InstallKind {
    #[cfg(windows)]
    {
        let Ok(exe) = std::env::current_exe() else { return InstallKind::Manual };
        let has_uninstaller = exe.parent().is_some_and(|d| d.join("uninstall.exe").is_file());
        let env = |k: &str| std::env::var(k).ok();
        let program_files: Vec<String> =
            ["ProgramFiles", "ProgramW6432", "ProgramFiles(x86)"].iter().filter_map(|k| env(k)).collect();
        install_kind(&exe.to_string_lossy(), has_uninstaller, env("LOCALAPPDATA").as_deref(), &program_files)
    }
    // Linux: AppImage, .deb, .rpm and the Arch package update the way they were installed.
    #[cfg(not(windows))]
    {
        InstallKind::Manual
    }
}

fn can_install(latest: Option<&Release>) -> bool {
    let kind = this_install();
    latest.is_some_and(|r| pick_asset(r, kind).is_some())
}

pub fn status() -> Status {
    let s = state();
    let latest = s.latest.as_ref().filter(|r| is_newer(&r.version, current_version()));
    Status {
        consent: Some(s.prefs.consent.unwrap_or(true)),
        current: current_version().to_string(),
        latest: latest.map(|r| LatestView {
            version: r.version.clone(),
            headline: r.headline.clone(),
            page_url: r.page_url.clone(),
        }),
        can_install: can_install(latest),
        phase: s.phase.clone(),
        check: s.check,
        platform: if cfg!(windows) { "windows" } else { "linux" },
    }
}

/// Tells both windows, and the tray's "Update Coco to X…".
fn changed(app: &AppHandle) {
    let status = status();
    crate::tray::set_update(app, status.latest.as_ref().map(|l| l.version.as_str()));
    let _ = app.emit("update-status", status);
}

/// Asks the island to open its update card: "ask", "announce" or "show". The
/// island opens it only when nothing else waits there, and says so with
/// `update_shown`.
fn offer(app: &AppHandle, kind: &str) {
    let _ = app.emit_to(WINDOW_LABEL, "update-offer", kind.to_string());
}

fn set_phase(app: &AppHandle, phase: Phase) {
    state().phase = phase;
    changed(app);
}

// ── Schedule loop ─────────────────────────────────────────────────────────────

/// At launch: a first look 30 s in, then every hour (the feed only every 6 h).
/// The task sleeps in between: nothing runs while nothing is due.
pub fn start(app: AppHandle) {
    remove_old_downloads();
    if self_update_disabled() {
        crate::log::line("update: no signing key in this build, updates are off");
        let _ = app;
        return;
    }
    tauri::async_runtime::spawn(async move {
        tokio::time::sleep(FIRST_TICK).await;
        let mut launch = true;
        loop {
            tick(&app, launch).await;
            launch = false;
            tokio::time::sleep(TICK).await;
        }
    });
}

async fn tick(app: &AppHandle, launch: bool) {
    // Paused means paused: no call out, no card.
    if crate::integrations::PAUSED.load(std::sync::atomic::Ordering::Relaxed) {
        return;
    }
    let (consent, last_check) = {
        let s = state();
        (s.prefs.consent.unwrap_or(true), s.prefs.last_check)
    };
    match consent {
        true if launch || should_check(last_check, now()) => check(app, false).await,
        true => announce_if_due(app),
        false => {}
    }
}

fn announce_if_due(app: &AppHandle) {
    let due = {
        let s = state();
        !s.busy()
            && s.latest.as_ref().is_some_and(|r| {
                should_announce(&r.version, current_version(), s.prefs.snoozed_version.as_deref(), s.prefs.snoozed_at, now())
            })
    };
    if due {
        offer(app, "announce");
    }
}

// ── Check ─────────────────────────────────────────────────────────────────────

/// The client for coco.gradii.ai: no cookies (reqwest keeps none), no
/// redirects (a redirect elsewhere is refused, not followed).
fn update_client(timeout: Duration) -> Result<reqwest::Client, String> {
    reqwest::Client::builder()
        .connect_timeout(Duration::from_secs(15))
        .timeout(timeout)
        .user_agent(concat!("Coco/", env!("CARGO_PKG_VERSION")))
        .redirect(reqwest::redirect::Policy::none())
        .build()
        .map_err(|e| e.to_string())
}

async fn fetch_small(client: &reqwest::Client, url: &str) -> Result<Vec<u8>, String> {
    let response = client.get(url).header("Cache-Control", "no-cache").send().await.map_err(|e| e.to_string())?;
    if response.status().as_u16() != 200 {
        return Err(format!("HTTP {} for {url}", response.status().as_u16()));
    }
    crate::net::read_capped(response, crate::net::MAX_BODY).await
}

/// The signed manifest. A missing feed (404) is "up to date"; a bad
/// signature is an error, never a release.
async fn fetch_latest() -> Result<Option<Release>, String> {
    let key = public_key().ok_or("no signing key")?;
    let client = update_client(Duration::from_secs(30))?;
    let manifest = match fetch_small(&client, &feed_url("manifest")).await {
        Err(e) if e.starts_with("HTTP 404") => return Ok(None),
        other => other?,
    };
    let sig = fetch_small(&client, &feed_url("manifest.sig")).await?;
    if !signature_ok(&manifest, &sig, &key) {
        return Err("the manifest's signature doesn't match Coco's key".into());
    }
    Ok(parse_manifest(&manifest, PLATFORM))
}

/// One look at the feed. `manual`: "Check now" in Settings, which opens the
/// card when a new version is out.
pub async fn check(app: &AppHandle, manual: bool) {
    if self_update_disabled() {
        let _ = (app, manual);
        return;
    }
    {
        let mut s = state();
        if s.busy() || s.check == CheckState::Checking {
            return;
        }
        s.check = CheckState::Checking;
    }
    changed(app);
    let result = fetch_latest().await;
    let newer = {
        let mut s = state();
        s.prefs.last_check = Some(now());
        save_prefs(&s.prefs);
        match result {
            Err(err) => {
                crate::log::line(format!("update: feed unreachable: {err}"));
                s.check = CheckState::Unreachable;
                false
            }
            Ok(Some(release)) if is_newer(&release.version, current_version()) => {
                if s.latest.as_ref().map(|r| &r.version) != Some(&release.version) {
                    crate::log::line(format!("update: {} is out (running {})", release.version, current_version()));
                }
                s.latest = Some(release);
                s.check = CheckState::None;
                true
            }
            Ok(_) => {
                s.latest = None;
                s.check = CheckState::UpToDate;
                if matches!(s.phase, Phase::Error { .. }) {
                    s.phase = Phase::Idle;
                }
                false
            }
        }
    };
    changed(app);
    if newer {
        if manual {
            offer(app, "show");
        } else {
            announce_if_due(app);
        }
    }
}

// ── Install (Windows) ─────────────────────────────────────────────────────────

/// Old downloads left in the temp folder by an update that ran: Coucou quits
/// before the installer is done with its file, so they go at the next launch.
fn remove_old_downloads() {
    let Ok(entries) = std::fs::read_dir(std::env::temp_dir()) else { return };
    for entry in entries.flatten() {
        if entry.file_name().to_string_lossy().starts_with("coucou-update-") {
            let _ = std::fs::remove_dir_all(entry.path());
        }
    }
}

/// "Update now": downloads, checks and runs the installer, then quits.
pub fn install(app: &AppHandle) {
    if self_update_disabled() {
        let _ = app;
        return;
    }
    let kind = this_install();
    let release = {
        let mut s = state();
        if s.busy() {
            return;
        }
        let Some(release) = s.latest.clone().filter(|r| is_newer(&r.version, current_version())) else { return };
        if pick_asset(&release, kind).is_none() {
            // Nothing to install here: the card offers the release page instead.
            return;
        }
        s.phase = Phase::Downloading { fraction: 0.0 };
        release
    };
    changed(app);
    let app = app.clone();
    tauri::async_runtime::spawn(async move {
        match run(&app, &release, kind).await {
            Ok(()) => {
                crate::log::line(format!("update: running the {kind:?} installer for {}, quitting", release.version));
                set_phase(&app, Phase::Installing);
                // Long enough for the card to say so; the installer closes a Coucou still open.
                tokio::time::sleep(Duration::from_millis(1200)).await;
                app.exit(0);
            }
            Err(message) => {
                crate::log::line(format!("update: failed: {message}"));
                set_phase(&app, Phase::Error { message });
            }
        }
    });
}

async fn run(app: &AppHandle, release: &Release, kind: InstallKind) -> Result<(), String> {
    let asset = pick_asset(release, kind).ok_or_else(|| t("The download failed. Try again, or ask Gradii for the new installer."))?;
    let expected = asset
        .digest
        .as_deref()
        .and_then(parse_digest)
        .ok_or_else(|| t("The update has no checksum, so nothing was installed."))?;
    if asset.size == 0 || asset.size > MAX_INSTALLER {
        return Err(t("The download isn't the file Gradii published for this version, so nothing was installed."));
    }
    let nonce = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.subsec_nanos()).unwrap_or(0);
    let dir = std::env::temp_dir().join(format!("coucou-update-{}-{nonce}", std::process::id()));
    std::fs::create_dir_all(&dir).map_err(|_| t("The download failed. Try again, or ask Gradii for the new installer."))?;
    let path = dir.join(&asset.name);

    let got = download(app, asset, &path).await.inspect_err(|_| {
        let _ = std::fs::remove_dir_all(&dir);
    })?;
    set_phase(app, Phase::Verifying);
    if got != expected {
        let _ = std::fs::remove_dir_all(&dir);
        return Err(t("The download isn't the file Gradii published for this version, so nothing was installed."));
    }

    let system_root = std::env::var("SystemRoot").ok();
    let (program, args) = installer_command(kind, &path, system_root.as_deref())
        .ok_or_else(|| t("The download failed. Try again, or ask Gradii for the new installer."))?;
    std::process::Command::new(program).args(args).spawn().map_err(|err| {
        crate::log::line(format!("update: could not start the installer: {err}"));
        t("Windows blocked the installer. Get the new version from its release page instead.")
    })?;
    Ok(())
}

/// Streams the asset to `path` from coco.gradii.ai only, hashing as it comes, with the
/// progress on the card. Returns the SHA-256 of exactly `asset.size` bytes.
async fn download(app: &AppHandle, asset: &Asset, path: &Path) -> Result<String, String> {
    use std::io::Write;
    let failed = || t("The download failed. Try again, or ask Gradii for the new installer.");
    if !update_url_ok(&asset.url) {
        return Err(failed());
    }
    let mut response = update_client(Duration::from_secs(900))?
        .get(&asset.url)
        .header("Accept", "application/octet-stream")
        .send()
        .await
        .map_err(|_| failed())?;
    if response.status().as_u16() != 200 || response.url().scheme() != "https" || !update_url_ok(response.url().as_str()) {
        return Err(failed());
    }
    let mut out = std::fs::File::create(path).map_err(|_| failed())?;
    let mut hash = ring::digest::Context::new(&ring::digest::SHA256);
    let mut got: u64 = 0;
    let mut last_emit = std::time::Instant::now();
    while let Some(chunk) = response.chunk().await.map_err(|_| failed())? {
        got += chunk.len() as u64;
        if got > asset.size {
            return Err(t("The download isn't the file Gradii published for this version, so nothing was installed."));
        }
        // Defender holding or removing the file shows up here.
        out.write_all(&chunk).map_err(|_| t("Windows blocked the installer. Get the new version from its release page instead."))?;
        hash.update(&chunk);
        if last_emit.elapsed() > Duration::from_millis(250) {
            last_emit = std::time::Instant::now();
            set_phase(app, Phase::Downloading { fraction: got as f64 / asset.size as f64 });
        }
    }
    out.flush().map_err(|_| failed())?;
    drop(out);
    if got != asset.size {
        return Err(failed());
    }
    Ok(hash.finish().as_ref().iter().map(|b| format!("{b:02x}")).collect())
}

// ── Commands ──────────────────────────────────────────────────────────────────

#[tauri::command]
pub fn update_status() -> Status {
    status()
}

/// The island's question, or Settings' toggle.
#[tauri::command]
pub fn update_set_consent(app: AppHandle, allowed: bool) {
    {
        let mut s = state();
        s.prefs.consent = Some(allowed);
        save_prefs(&s.prefs);
    }
    changed(&app);
    if allowed && !self_update_disabled() {
        tauri::async_runtime::spawn(async move { check(&app, false).await });
    }
}

/// "Check now" (a click: works with the toggle off too).
#[tauri::command]
pub async fn update_check(app: AppHandle) -> Status {
    check(&app, true).await;
    status()
}

/// The island opened the card it was offered: the question waits a day before
/// coming back, the announced version a day before it is announced again.
#[tauri::command]
pub fn update_shown(kind: String) {
    let mut s = state();
    match kind.as_str() {
        "ask" => s.prefs.asked_at = Some(now()),
        "announce" => {
            let Some(version) = s.latest.as_ref().map(|r| r.version.clone()) else { return };
            s.prefs.snoozed_version = Some(version);
            s.prefs.snoozed_at = Some(now());
        }
        _ => return,
    }
    save_prefs(&s.prefs);
}

/// Settings → "Install X": opens the island's card on it.
#[tauri::command]
pub fn update_show(app: AppHandle) {
    offer(&app, "show");
}

/// "Later": this version stays quiet for a day; the tray and Settings keep offering it.
#[tauri::command]
pub fn update_later(app: AppHandle) {
    {
        let mut s = state();
        if let Some(version) = s.latest.as_ref().map(|r| r.version.clone()) {
            s.prefs.snoozed_version = Some(version);
            s.prefs.snoozed_at = Some(now());
            save_prefs(&s.prefs);
        }
        if matches!(s.phase, Phase::Error { .. }) {
            s.phase = Phase::Idle;
        }
    }
    changed(&app);
}

/// "OK" on a failed update: back to offering it.
#[tauri::command]
pub fn update_dismiss(app: AppHandle) {
    {
        let mut s = state();
        if matches!(s.phase, Phase::Error { .. }) {
            s.phase = Phase::Idle;
        }
    }
    changed(&app);
}

#[tauri::command]
pub fn update_install(app: AppHandle) {
    install(&app);
}

/// "What's new" / "Get it from Gradii": the release's page (only ever a coco.gradii.ai address).
#[tauri::command]
pub fn update_open_page() {
    let page = state().latest.as_ref().map(|r| r.page_url.clone()).filter(|u| update_url_ok(u));
    crate::platform::open_url(page.as_deref().unwrap_or(RELEASES_PAGE));
}

#[cfg(test)]
mod tests {
    use super::*;

    const HEX: &str = "e8234a092e8fe1bf6eed0395e6db13052be8fe47413949c2b7fa368467342337";

    /// A manifest as scripts/coco-update.mjs writes it.
    fn manifest(platform: &str, version: &str) -> Vec<u8> {
        serde_json::json!({
            "app": "coco", "platform": platform, "version": version,
            "notes": "Leave calendar in the island",
            "page": "https://coco.gradii.ai/",
            "assets": [
                { "name": format!("Coco-Windows-{version}-setup.exe"), "size": 10950620, "sha256": HEX,
                  "url": format!("https://coco.gradii.ai/updates/{version}/Coco-Windows-{version}-setup.exe") },
                { "name": format!("Coco-Windows-{version}.msi"), "size": 14086144, "sha256": HEX.to_uppercase(),
                  "url": format!("https://coco.gradii.ai/updates/{version}/Coco-Windows-{version}.msi") },
                { "name": "Coco-Windows-evil.exe", "size": 1, "sha256": HEX, "url": "https://evil.example.com/x.exe" },
                { "name": "Coco-Windows-nohash.exe", "size": 1, "url": "https://coco.gradii.ai/updates/x.exe" }
            ]
        })
        .to_string()
        .into_bytes()
    }

    #[test]
    fn versions_are_plain_numbers() {
        for v in ["0.6.2", "1.2", "0.10.0.1"] {
            assert!(valid_version(v), "{v}");
        }
        for v in ["", "1", "v0.6.2", "0.6.2-beta", "0..2", "1.2.3.4.5", "0.6.x"] {
            assert!(!valid_version(v), "{v}");
        }
    }

    #[test]
    fn versions_compare_as_numbers() {
        assert!(is_newer("0.10.0", "0.9.3"));
        assert!(is_newer("0.5.1", "0.5"));
        assert!(is_newer("1.0", "0.99.99"));
        assert!(!is_newer("0.5.0", "0.5.0"));
        assert!(!is_newer("0.5", "0.5.0"));
        assert!(!is_newer("0.4.9", "0.5.0"));
    }

    #[test]
    fn only_a_manifest_signed_with_cocos_key_counts() {
        use base64::Engine;
        use ring::signature::{Ed25519KeyPair, KeyPair};
        let rng = ring::rand::SystemRandom::new();
        let pair = Ed25519KeyPair::from_pkcs8(Ed25519KeyPair::generate_pkcs8(&rng).unwrap().as_ref()).unwrap();
        let other = Ed25519KeyPair::from_pkcs8(Ed25519KeyPair::generate_pkcs8(&rng).unwrap().as_ref()).unwrap();
        let b64 = |b: &[u8]| base64::engine::general_purpose::STANDARD.encode(b);
        let m = manifest("windows", "0.6.2");
        let sig = format!("{}\n", b64(pair.sign(&m).as_ref()));
        let key = pair.public_key().as_ref();
        assert!(signature_ok(&m, sig.as_bytes(), key));
        // One byte changed, another key, or junk: refused.
        let mut tampered = m.clone();
        tampered[10] ^= 1;
        assert!(!signature_ok(&tampered, sig.as_bytes(), key));
        assert!(!signature_ok(&m, sig.as_bytes(), other.public_key().as_ref()));
        assert!(!signature_ok(&m, b64(other.sign(&m).as_ref()).as_bytes(), key));
        assert!(!signature_ok(&m, b"not base64!", key));
        assert!(!signature_ok(&m, b"", key));
    }

    #[test]
    fn the_manifest_is_for_coco_on_this_platform_only() {
        let r = parse_manifest(&manifest("windows", "0.6.2"), "windows").unwrap();
        assert_eq!(r.version, "0.6.2");
        assert_eq!(r.page_url, "https://coco.gradii.ai/");
        assert_eq!(r.headline.as_deref(), Some("Leave calendar in the island"));
        // The one served elsewhere and the one without a hash are dropped.
        assert_eq!(r.assets.len(), 2);
        assert_eq!(r.assets[1].digest.as_deref(), Some(format!("sha256:{HEX}").as_str()));
        assert_eq!(parse_manifest(&manifest("windows", "0.6.2"), "linux"), None);
        assert_eq!(parse_manifest(&manifest("windows", "0.6.2-beta"), "windows"), None);
        let coucou = String::from_utf8(manifest("windows", "0.6.2")).unwrap().replace("\"coco\"", "\"coucou\"");
        assert_eq!(parse_manifest(coucou.as_bytes(), "windows"), None);
        assert_eq!(parse_manifest(b"not json", "windows"), None);
        assert_eq!(parse_manifest(b"[]", "windows"), None);
    }

    #[test]
    fn only_coco_gradii_ai_serves_the_update() {
        assert!(update_url_ok("https://coco.gradii.ai/updates/0.6.2/Coco-Windows-0.6.2-setup.exe"));
        assert!(update_url_ok("https://COCO.gradii.ai/"));
        for url in ["http://coco.gradii.ai/x", "https://coco.gradii.ai.evil.com/x", "https://hr.gradii.ai/x",
                    "https://github.com/Louis-CFM/coucou/releases", "https://coco.gradii.ai:8443/x", "file:///C:/x.exe", "nope"] {
            assert!(!update_url_ok(url), "{url}");
        }
        // GitHub stays allowed for the WhatsApp gateway download only.
        assert!(allowed_host(Some("github.com")));
        assert!(!allowed_host(Some("github.com.evil.com")));
        assert!(!allowed_host(None));
    }

    #[test]
    fn the_installer_follows_how_this_copy_was_installed() {
        let local = Some(r"C:\Users\Ana\AppData\Local");
        let pf = vec![r"C:\Program Files".to_string(), r"C:\Program Files (x86)".to_string()];
        let kind = |exe: &str, uninst: bool| install_kind(exe, uninst, local, &pf);
        assert_eq!(kind(r"C:\Users\Ana\AppData\Local\Coco\Coco.exe", true), InstallKind::Setup);
        assert_eq!(kind(r"c:\users\ana\appdata\local\COCO\coco.exe", true), InstallKind::Setup);
        // A portable exe copied there: no NSIS uninstaller next to it.
        assert_eq!(kind(r"C:\Users\Ana\AppData\Local\Coco\Coco.exe", false), InstallKind::Manual);
        assert_eq!(kind(r"C:\Program Files\Coco\Coco.exe", false), InstallKind::Msi);
        assert_eq!(kind(r"C:\Program Files (x86)\Coco\Coco.exe", false), InstallKind::Msi);
        // Upstream Coucou's folders are not Coco's.
        assert_eq!(kind(r"C:\Users\Ana\AppData\Local\Coucou\coucou.exe", true), InstallKind::Manual);
        // The portable exe, a build, a folder that only looks alike.
        assert_eq!(kind(r"C:\Users\Ana\Downloads\Coco.exe", true), InstallKind::Manual);
        assert_eq!(kind(r"C:\dev\coco\windows\target\release\Coco.exe", false), InstallKind::Manual);
        assert_eq!(kind(r"C:\Program Files\Coco\bin\Coco.exe", false), InstallKind::Manual);
        assert_eq!(kind("Coco.exe", true), InstallKind::Manual);
        assert_eq!(install_kind(r"C:\Program Files\Coco\Coco.exe", false, None, &[]), InstallKind::Manual);
        assert_eq!(install_kind("/opt/Coco/coco", false, Some(""), &[String::new()]), InstallKind::Manual);
    }

    #[test]
    fn the_asset_is_the_exact_installer_for_the_kind() {
        let w = parse_manifest(&manifest("windows", "0.6.2"), "windows").unwrap();
        assert_eq!(pick_asset(&w, InstallKind::Setup).unwrap().name, "Coco-Windows-0.6.2-setup.exe");
        assert_eq!(pick_asset(&w, InstallKind::Msi).unwrap().name, "Coco-Windows-0.6.2.msi");
        assert_eq!(pick_asset(&w, InstallKind::Manual), None);
        let mut odd = w.clone();
        odd.assets = vec![
            Asset { name: "Coco-Windows-setup.exe".into(), url: w.assets[0].url.clone(), size: 1, digest: None },
            Asset { name: "Coco-Windows-0.6.2.msi".into(), url: "https://evil.example.com/x.msi".into(), size: 1, digest: None },
        ];
        assert_eq!(pick_asset(&odd, InstallKind::Setup), None);
        assert_eq!(pick_asset(&odd, InstallKind::Msi), None);
    }

    #[test]
    fn digests_are_sha256_hex_only() {
        let hex = "e8234a092e8fe1bf6eed0395e6db13052be8fe47413949c2b7fa368467342337";
        assert_eq!(parse_digest(&format!("sha256:{hex}")).as_deref(), Some(hex));
        assert_eq!(parse_digest(&format!("sha256:{}", hex.to_uppercase())).as_deref(), Some(hex));
        assert_eq!(parse_digest(hex), None);
        assert_eq!(parse_digest(&format!("sha512:{hex}")), None);
        assert_eq!(parse_digest(&format!("sha256:{}", &hex[1..])), None);
        assert_eq!(parse_digest(&format!("sha256:{}z", &hex[1..])), None);
        assert_eq!(parse_digest(""), None);
    }

    #[test]
    fn installers_run_with_tauris_update_flags() {
        let file = Path::new(r"C:\Temp\coucou-update-1\Coucou-Windows-0.6.0-setup.exe");
        let (program, args) = installer_command(InstallKind::Setup, file, Some(r"C:\Windows")).unwrap();
        assert_eq!(program, file);
        assert_eq!(args, ["/P", "/UPDATE", "/R"]);
        let msi = Path::new(r"C:\Temp\coucou-update-1\Coucou-Windows-0.6.0.msi");
        let (program, args) = installer_command(InstallKind::Msi, msi, Some(r"C:\Windows\")).unwrap();
        assert_eq!(program, PathBuf::from(r"C:\Windows\System32\msiexec.exe"));
        assert_eq!(args, ["/i", r"C:\Temp\coucou-update-1\Coucou-Windows-0.6.0.msi", "/passive", "AUTOLAUNCHAPP=True"]);
        assert_eq!(installer_command(InstallKind::Msi, msi, None).unwrap().0, PathBuf::from("msiexec.exe"));
        assert_eq!(installer_command(InstallKind::Manual, file, None), None);
    }

    #[test]
    fn checks_every_six_hours() {
        let now = 1_000_000;
        assert!(should_check(None, now));
        assert!(!should_check(Some(now - CHECK_INTERVAL + 1), now));
        assert!(should_check(Some(now - CHECK_INTERVAL), now));
        assert!(should_check(Some(now + 60), now)); // clock set back
    }

    #[test]
    fn a_version_is_announced_once_a_day_and_a_newer_one_at_once() {
        let now = 1_000_000;
        assert!(should_announce("0.6.0", "0.5.0", None, None, now));
        assert!(!should_announce("0.5.0", "0.5.0", None, None, now));
        assert!(!should_announce("0.4.0", "0.5.0", None, None, now));
        assert!(!should_announce("0.6.0", "0.5.0", Some("0.6.0"), Some(now - 3600), now));
        assert!(should_announce("0.6.0", "0.5.0", Some("0.6.0"), Some(now - SNOOZE), now));
        assert!(should_announce("0.6.1", "0.5.0", Some("0.6.0"), Some(now - 60), now));
        assert!(should_announce("0.6.0", "0.5.0", Some("0.6.0"), Some(now + 600), now));
    }

    #[test]
    fn prefs_load_from_older_or_partial_files() {
        let p: Prefs = serde_json::from_str(r#"{"consent":true}"#).unwrap();
        assert_eq!(p.consent, Some(true));
        assert_eq!(p.last_check, None);
        let p: Prefs = serde_json::from_str("{}").unwrap();
        assert_eq!(p, Prefs::default());
        let round: Prefs = serde_json::from_str(&serde_json::to_string(&Prefs {
            consent: Some(false), last_check: Some(5), snoozed_version: Some("0.6.0".into()), snoozed_at: Some(6), asked_at: Some(7),
        }).unwrap()).unwrap();
        assert_eq!(round.snoozed_version.as_deref(), Some("0.6.0"));
        assert_eq!(round.asked_at, Some(7));
    }
}
