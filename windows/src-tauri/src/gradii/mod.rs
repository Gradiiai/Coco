// Coco (Gradii): the Gradii HR pill, punch in/out, work tracking and the company
// policy — the Windows port of GradiiHR*.swift, PunchClock.swift,
// ActivityTracker.swift and CompanyPolicy.swift.
//
// Two separate sign-ins, both in Settings → Integrations → Gradii:
// - Gradii HR: the employee's own hr.gradii.ai username and password, for the
//   leaves (balances, requests, holidays, apply, cancel);
// - Company: the employee's setup code from coco.gradii.ai, for punch in/out,
//   work tracking and the company policy.
// Both live in the Credential Manager. Nothing is punched, applied or cancelled
// without a click.
//
// The island gets the whole picture as one `gradii` event (see `View`); the
// morning / lunch / evening reminders are a `gradii-prompt` event that opens
// the Gradii HR card.

pub mod activity;
pub mod company;
pub mod hr;

use std::collections::HashMap;
use std::sync::{LazyLock, Mutex, MutexGuard, OnceLock, PoisonError};
use std::time::Duration;

use chrono::{Datelike, Local, Timelike};
use serde::{Deserialize, Serialize};
use tauri::{AppHandle, Emitter};
use tokio::sync::Notify;

use crate::secrets;
use activity::DayActivity;
use hr::{HrClient, Jar};

pub const HR_USER_KEY: &str = "gradii-hr-username";
pub const HR_PASSWORD_KEY: &str = "gradii-hr-password";
pub const HR_COOKIES_KEY: &str = "gradii-hr-cookies";
pub const COMPANY_CODE_KEY: &str = "monitoring-token";

/// A fresh read of the leave pages when the last one is this old.
const STALE_MS: i64 = 10 * 60 * 1000;
const UPLOAD_EVERY: Duration = Duration::from_secs(15 * 60);
const POLICY_EVERY: Duration = Duration::from_secs(3600);

// ── Saved between launches (not secrets) ──────────────────────────────────────

#[derive(Serialize, Deserialize, Clone, Debug, Default)]
#[serde(rename_all = "camelCase", default)]
struct Prefs {
    /// Work tracking and reminders allowed by the company (yes until a policy says otherwise).
    tracking_allowed: Option<bool>,
    punch_reminders_allowed: Option<bool>,
    announcement_shown: Option<String>,
    min_version: Option<String>,
    /// Today's punch: the day it belongs to, and when (ms since 1970).
    punch_day: Option<String>,
    punched_in: Option<i64>,
    punched_out: Option<i64>,
    punch_place: Option<String>,
}

fn prefs_path() -> std::path::PathBuf {
    crate::settings::config_dir().join("gradii.json")
}

fn load_prefs() -> Prefs {
    std::fs::read_to_string(prefs_path()).ok().and_then(|t| serde_json::from_str(&t).ok()).unwrap_or_default()
}

fn save_prefs(p: &Prefs) {
    let _ = std::fs::create_dir_all(crate::settings::config_dir());
    if let Ok(text) = serde_json::to_string_pretty(p) {
        let _ = std::fs::write(prefs_path(), text);
    }
}

// ── What the island and Settings see ──────────────────────────────────────────

#[derive(Serialize, Clone, Debug, Default)]
#[serde(rename_all = "camelCase")]
pub struct HrView {
    /// The hr.gradii.ai username, once signed in.
    pub account: Option<String>,
    pub loading: bool,
    pub error: Option<String>,
    /// When the leave pages were last read (ms).
    pub updated: Option<i64>,
    pub balances: Vec<hr::Balance>,
    pub types: Vec<hr::LeaveType>,
    pub requests: Vec<hr::LeaveRequest>,
    pub holidays: Vec<hr::Holiday>,
}

#[derive(Serialize, Clone, Debug, Default)]
#[serde(rename_all = "camelCase")]
pub struct PunchView {
    /// Linked to the dashboard: the punch button works.
    pub available: bool,
    pub punched_in: Option<i64>,
    pub punched_out: Option<i64>,
    pub place: Option<String>,
    pub busy: bool,
    pub error: Option<String>,
}

#[derive(Serialize, Clone, Debug, Default)]
#[serde(rename_all = "camelCase")]
pub struct View {
    pub hr: HrView,
    pub punch: PunchView,
    /// Linked to coco.gradii.ai with a setup code.
    pub linked: bool,
    pub tracking: bool,
    pub punch_reminders: bool,
    pub today: DayActivity,
    pub last_upload: Option<i64>,
    /// The company's latest announcement, until it is dismissed.
    pub announcement: Option<String>,
    /// The company needs this Coco version or later.
    pub update_required: Option<String>,
    pub first_name: Option<String>,
}

#[derive(Serialize)]
pub struct Outcome {
    pub ok: bool,
    pub message: String,
}

fn outcome(ok: bool, message: impl Into<String>) -> Outcome {
    Outcome { ok, message: message.into() }
}

struct Inner {
    prefs: Prefs,
    hr: HrView,
    linked: bool,
    today: DayActivity,
    last_upload: Option<i64>,
    punch_busy: bool,
    punch_error: Option<String>,
    announcement: Option<String>,
    /// Today's reminders per moment: how many were shown, and when the next may come (ms).
    prompts: HashMap<String, (u32, i64)>,
}

static INNER: LazyLock<Mutex<Inner>> = LazyLock::new(|| {
    let day = activity::today_string();
    let password = secrets::get(HR_PASSWORD_KEY).is_some();
    Mutex::new(Inner {
        prefs: load_prefs(),
        hr: HrView { account: secrets::get(HR_USER_KEY).filter(|_| password), ..Default::default() },
        linked: secrets::get(COMPANY_CODE_KEY).is_some(),
        today: activity::load(&day).unwrap_or_else(|| DayActivity::new(&day)),
        last_upload: None,
        punch_busy: false,
        punch_error: None,
        announcement: None,
        prompts: HashMap::new(),
    })
});

/// One HR operation at a time (the site allows one session per person).
static HR: LazyLock<tokio::sync::Mutex<HrClient>> =
    LazyLock::new(|| tokio::sync::Mutex::new(HrClient::new(Jar::parse(&secrets::get(HR_COOKIES_KEY).unwrap_or_default()))));

static APP: OnceLock<AppHandle> = OnceLock::new();
/// Wakes the tracker and the policy loop once a setup code is entered.
static LINKED: Notify = Notify::const_new();

fn inner() -> MutexGuard<'static, Inner> {
    INNER.lock().unwrap_or_else(PoisonError::into_inner)
}

fn now_ms() -> i64 {
    chrono::Utc::now().timestamp_millis()
}

/// Today's punch, forgotten once the day changes.
fn roll_punch_day(p: &mut Prefs) {
    let today = activity::today_string();
    if p.punch_day.as_deref() != Some(today.as_str()) {
        p.punch_day = Some(today);
        p.punched_in = None;
        p.punched_out = None;
        p.punch_place = None;
    }
}

fn build_view(i: &mut Inner) -> View {
    roll_punch_day(&mut i.prefs);
    let update_required = i
        .prefs
        .min_version
        .clone()
        .filter(|v| !v.is_empty() && crate::update::is_newer(v, env!("CARGO_PKG_VERSION")));
    View {
        hr: i.hr.clone(),
        punch: PunchView {
            available: i.linked,
            punched_in: i.prefs.punched_in,
            punched_out: i.prefs.punched_out,
            place: i.prefs.punch_place.clone(),
            busy: i.punch_busy,
            error: i.punch_error.clone(),
        },
        linked: i.linked,
        tracking: i.prefs.tracking_allowed.unwrap_or(true),
        punch_reminders: i.prefs.punch_reminders_allowed.unwrap_or(true),
        today: i.today.clone(),
        last_upload: i.last_upload,
        announcement: i.announcement.clone(),
        update_required,
        first_name: crate::identity::first_name().map(str::to_string),
    }
}

pub fn view() -> View {
    build_view(&mut inner())
}

/// Tells the island and the Settings window.
fn changed() {
    if let Some(app) = APP.get() {
        let _ = app.emit("gradii", view());
    }
}

fn set_hr(f: impl FnOnce(&mut HrView)) {
    f(&mut inner().hr);
    changed();
}

// ── Start ─────────────────────────────────────────────────────────────────────

pub fn start(app: AppHandle) {
    let _ = APP.set(app.clone());
    LazyLock::force(&INNER);
    // Work tracking: a sample every 15 s while linked, nothing at all otherwise.
    tauri::async_runtime::spawn(async move {
        let mut ticker = tokio::time::interval(Duration::from_secs(activity::TICK_SECS));
        let mut last_upload = std::time::Instant::now() - UPLOAD_EVERY;
        loop {
            if !inner().linked {
                LINKED.notified().await;
                continue;
            }
            ticker.tick().await;
            let finished = tick();
            if let Some(day) = finished {
                upload(Some(day)).await;
            }
            if last_upload.elapsed() >= UPLOAD_EVERY {
                last_upload = std::time::Instant::now();
                upload(None).await;
            }
        }
    });
    // The company policy: at launch and every hour.
    tauri::async_runtime::spawn(async move {
        loop {
            if !inner().linked {
                LINKED.notified().await;
                continue;
            }
            refresh_policy().await;
            tokio::time::sleep(POLICY_EVERY).await;
        }
    });
    // The leaves, once, a little after launch (the pill shows the balances).
    tauri::async_runtime::spawn(async move {
        tokio::time::sleep(Duration::from_secs(12)).await;
        if inner().hr.account.is_some() {
            refresh_hr(false).await;
        }
    });
}

/// One work-tracking sample. Returns yesterday's totals when the day just changed.
fn tick() -> Option<DayActivity> {
    let sample = activity::sample();
    let now = chrono::Utc::now().to_rfc3339_opts(chrono::SecondsFormat::Secs, true);
    let day = activity::today_string();
    let (active, finished) = {
        let mut i = inner();
        let mut finished = None;
        if i.today.day != day {
            activity::save(&i.today);
            finished = Some(std::mem::replace(&mut i.today, DayActivity::new(&day)));
        }
        let allowed = i.prefs.tracking_allowed.unwrap_or(true);
        let active = activity::record(&mut i.today, &sample, &now, allowed);
        if Local::now().second() < activity::TICK_SECS as u32 {
            activity::save(&i.today);
        }
        (active, finished)
    };
    if active {
        reminder_tick();
    }
    finished
}

async fn upload(day: Option<DayActivity>) {
    let (code, record, allowed) = {
        let i = inner();
        activity::save(&i.today);
        (secrets::get(COMPANY_CODE_KEY), day.unwrap_or_else(|| i.today.clone()), i.prefs.tracking_allowed.unwrap_or(true))
    };
    let Some(code) = code.filter(|_| allowed) else { return };
    if company::upload(&code, &record).await {
        inner().last_upload = Some(now_ms());
    }
}

async fn refresh_policy() {
    let Some(code) = secrets::get(COMPANY_CODE_KEY) else { return };
    match company::fetch_policy(&code).await {
        Ok(policy) => apply_policy(policy),
        Err(company::Failure::BadCode) => {
            crate::log::line("[Policy] the setup code was refused (removed or replaced on the dashboard)");
        }
        Err(company::Failure::Unreachable) => crate::log::line("[Policy] not read, kept the last one"),
    }
}

fn apply_policy(p: company::Policy) {
    let announce = {
        let mut i = inner();
        i.prefs.tracking_allowed = Some(p.tracking);
        i.prefs.punch_reminders_allowed = Some(p.punch_reminders);
        i.prefs.min_version = Some(p.min_version.clone());
        let mut announce = None;
        if let Some(a) = p.announcement.as_ref().filter(|a| !a.text.trim().is_empty()) {
            if i.prefs.announcement_shown.as_deref() != Some(a.id().as_str()) {
                i.prefs.announcement_shown = Some(a.id());
                i.announcement = Some(a.text.trim().to_string());
                announce = Some(a.text.trim().to_string());
            }
        }
        save_prefs(&i.prefs);
        announce
    };
    let pills: Vec<String> = p.pills.iter().map(|s| s.trim().to_string()).filter(|s| !s.is_empty()).collect();
    crate::log::line(format!(
        "[Policy] applied: {} pills, tracking {}, reminders {}",
        pills.len(),
        p.tracking,
        p.punch_reminders
    ));
    if let Some(app) = APP.get() {
        if !pills.is_empty() {
            crate::apply_company_pills(app, pills);
        }
        if let Some(text) = announce {
            let _ = app.emit_to(crate::island::WINDOW_LABEL, "gradii-announcement", text);
        }
    }
    changed();
}

// ── Reminders (a click still does the punch) ──────────────────────────────────

/// Called on every active sample: opens the card when it is time to punch in,
/// eat or go home, as the Mac's PunchClock.activeTick does.
fn reminder_tick() {
    let moment = {
        let mut i = inner();
        if !i.linked || !i.prefs.punch_reminders_allowed.unwrap_or(true) {
            return;
        }
        roll_punch_day(&mut i.prefs);
        let now = Local::now();
        let minutes = now.hour() * 60 + now.minute();
        let sunday = now.weekday() == chrono::Weekday::Sun;
        let worked_ms = i.prefs.punched_in.map(|t| now_ms() - t).unwrap_or(0);
        let is_in = i.prefs.punched_in.is_some() && i.prefs.punched_out.is_none();
        let (moment, max, every_min) = if i.prefs.punched_in.is_none() && !sunday && (5 * 60..15 * 60).contains(&minutes) {
            ("morning", 4, 20)
        } else if is_in && (13 * 60..14 * 60 + 30).contains(&minutes) && worked_ms > 2 * 3600 * 1000 {
            ("lunch", 1, 0)
        } else if is_in && (minutes >= 18 * 60 || worked_ms >= 9 * 3600 * 1000) {
            ("evening", 3, 30)
        } else {
            return;
        };
        let key = format!("{}.{moment}", activity::today_string());
        let (count, not_before) = i.prompts.get(&key).copied().unwrap_or((0, 0));
        if count >= max || now_ms() < not_before {
            return;
        }
        i.prompts.insert(key, (count + 1, now_ms() + every_min * 60 * 1000));
        moment
    };
    if let Some(app) = APP.get() {
        let _ = app.emit_to(crate::island::WINDOW_LABEL, "gradii-prompt", moment);
    }
}

// ── Punch ─────────────────────────────────────────────────────────────────────

fn clock(ms: i64) -> String {
    chrono::DateTime::from_timestamp_millis(ms)
        .map(|d| d.with_timezone(&Local).format("%-I:%M %p").to_string())
        .unwrap_or_default()
}

/// "8h 5m", "45m".
pub fn duration(ms: i64) -> String {
    let minutes = (ms.max(0) / 60_000) as i64;
    let (h, m) = (minutes / 60, minutes % 60);
    if h == 0 { format!("{m}m") } else { format!("{h}h {m}m") }
}

/// Punches in (`Some(true)`), out (`Some(false)`) or whichever comes next (`None`).
pub async fn punch(punch_in: Option<bool>) -> Outcome {
    let (code, punch_in) = {
        let mut i = inner();
        roll_punch_day(&mut i.prefs);
        let is_in = i.prefs.punched_in.is_some() && i.prefs.punched_out.is_none();
        let punch_in = punch_in.unwrap_or(!is_in);
        let Some(code) = secrets::get(COMPANY_CODE_KEY).filter(|_| i.linked) else {
            return outcome(false, "Punch in isn't set up on this computer. Add your setup code in Settings → Integrations.");
        };
        if punch_in && is_in {
            return outcome(true, format!("You punched in at {} already", clock(i.prefs.punched_in.unwrap_or(0))));
        }
        if !punch_in && i.prefs.punched_in.is_none() {
            return outcome(false, "You haven't punched in today");
        }
        if i.punch_busy {
            return outcome(false, "Punching…");
        }
        i.punch_busy = true;
        (code, punch_in)
    };
    changed();
    let result = company::punch(&code, punch_in).await;
    let reply = {
        let mut i = inner();
        i.punch_busy = false;
        match result {
            Err(failure) => {
                let message = match failure {
                    company::Failure::BadCode => "The dashboard didn't accept this computer's setup code. Ask your admin for a new one.",
                    company::Failure::Unreachable => "Couldn't reach HR. Try again in a moment",
                };
                crate::log::line(format!("[Punch] {} failed", if punch_in { "in" } else { "out" }));
                i.punch_error = Some(message.to_string());
                outcome(false, message)
            }
            Ok(reply) => {
                i.punch_error = None;
                let now = now_ms();
                let mut line;
                if punch_in {
                    i.prefs.punched_in = Some(now);
                    i.prefs.punched_out = None;
                    i.prefs.punch_place = reply.place.clone().filter(|p| !p.is_empty());
                    line = format!("Punched in at {}", clock(now));
                    if let Some(place) = &i.prefs.punch_place {
                        line += &format!(" · {place}");
                    }
                } else {
                    i.prefs.punched_out = Some(now);
                    line = format!("Punched out at {}", clock(now));
                    if let Some(start) = i.prefs.punched_in {
                        line += &format!(" · {}", duration(now - start));
                    }
                }
                // Saved on the dashboard, but uKnowva didn't take it (not linked yet, or it refused).
                if reply.hr.as_deref().is_some_and(|h| h != "sent") {
                    line += ". Saved for HR; it reaches Gradii HR once the link is on";
                }
                save_prefs(&i.prefs);
                crate::log::line(format!("[Punch] {} recorded", if punch_in { "in" } else { "out" }));
                outcome(true, line)
            }
        }
    };
    changed();
    reply
}

// ── Gradii HR (leaves) ────────────────────────────────────────────────────────

fn hr_account() -> Option<(String, String)> {
    let user = secrets::get(HR_USER_KEY)?;
    let password = secrets::get(HR_PASSWORD_KEY)?;
    Some((user, password))
}

fn save_cookies(client: &HrClient) {
    if !client.jar.is_empty() {
        let _ = secrets::set(HR_COOKIES_KEY, &client.jar.serialize());
    }
}

/// Reads the leave page and the lists into the view.
async fn read_all(client: &mut HrClient, page: &str) {
    let parsed = client.read_apply_page(page);
    let (requests, holidays) = client.lists().await;
    save_cookies(client);
    set_hr(|h| {
        h.balances = parsed.balances;
        h.types = parsed.types;
        if let Some(r) = requests {
            h.requests = r;
        }
        if let Some(list) = holidays {
            h.holidays = list;
        }
        h.updated = Some(now_ms());
    });
}

pub async fn refresh_hr(force: bool) {
    {
        let i = inner();
        if i.hr.account.is_none() {
            return;
        }
        let fresh = i.hr.updated.is_some_and(|u| now_ms() - u < STALE_MS) && !i.hr.balances.is_empty();
        if fresh && !force {
            return;
        }
    }
    let Some((user, password)) = hr_account() else {
        set_hr(|h| h.error = Some("Sign in to Gradii HR in Settings → Integrations to see your leaves.".into()));
        return;
    };
    set_hr(|h| h.loading = true);
    let mut client = HR.lock().await;
    match client.signed_in_page(&user, &password).await {
        Some(page) => {
            set_hr(|h| h.error = None);
            read_all(&mut client, &page).await;
        }
        None => {
            let message = client
                .page_error
                .map(str::to_string)
                .or_else(|| client.login_message.clone())
                .unwrap_or_else(|| "Your Gradii HR session ended. Sign in again.".into());
            set_hr(|h| h.error = Some(message));
        }
    }
    set_hr(|h| h.loading = false);
}

pub async fn sign_in(user: String, password: String) -> Result<View, String> {
    let user = user.trim().to_string();
    if user.is_empty() || password.is_empty() {
        return Err("Enter your hr.gradii.ai username and password.".into());
    }
    set_hr(|h| {
        h.loading = true;
        h.error = None;
    });
    let mut client = HR.lock().await;
    client.jar.clear();
    if !client.login(&user, &password).await {
        let message = client
            .login_message
            .clone()
            .unwrap_or_else(|| "Couldn't sign in to Gradii HR. Check the username and password.".into());
        set_hr(|h| {
            h.loading = false;
            h.error = Some(message.clone());
        });
        return Err(message);
    }
    // hr.gradii.ai took the password: keep it, even if the leave page then needs another try.
    secrets::set(HR_USER_KEY, &user)?;
    secrets::set(HR_PASSWORD_KEY, &password)?;
    save_cookies(&client);
    set_hr(|h| h.account = Some(user.clone()));
    match client.apply_page().await {
        Some(page) if page.contains("apply_leave_form") => {
            read_all(&mut client, &page).await;
            crate::log::line(format!("[HR] signed in, {} balances", inner().hr.balances.len()));
        }
        _ => {
            crate::log::line("[HR] signed in, but the apply-leave page did not open");
            let message = client.page_error.unwrap_or("Signed in, but Gradii HR's leave page didn't open. Try again in a moment.");
            set_hr(|h| h.error = Some(message.to_string()));
        }
    }
    set_hr(|h| h.loading = false);
    Ok(view())
}

pub async fn sign_out() -> View {
    let _ = secrets::clear(HR_USER_KEY);
    let _ = secrets::clear(HR_PASSWORD_KEY);
    let _ = secrets::clear(HR_COOKIES_KEY);
    HR.lock().await.jar.clear();
    set_hr(|h| *h = HrView::default());
    view()
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ApplyArgs {
    pub type_id: String,
    /// yyyy-mm-dd
    pub from: String,
    pub to: String,
    /// "full", "half" or "multiple"
    pub day: String,
    pub second_half: bool,
    pub reason: String,
}

pub async fn apply(args: ApplyArgs) -> Outcome {
    let parse = |s: &str| chrono::NaiveDate::parse_from_str(s, "%Y-%m-%d").ok();
    let (Some(from), Some(to)) = (parse(&args.from), parse(&args.to)) else {
        return outcome(false, "Pick the dates again.");
    };
    if args.reason.trim().is_empty() || args.type_id.is_empty() {
        return outcome(false, "Choose a leave type and write a reason.");
    }
    let Some((user, password)) = hr_account() else {
        return outcome(false, "Your Gradii HR session ended. Sign in again.");
    };
    set_hr(|h| h.loading = true);
    let mut client = HR.lock().await;
    let result = match client.signed_in_page(&user, &password).await {
        None => outcome(false, "Your Gradii HR session ended. Sign in again."),
        Some(page) => {
            let parsed = client.read_apply_page(&page);
            set_hr(|h| {
                h.balances = parsed.balances;
                h.types = parsed.types;
            });
            let form = hr::LeaveForm {
                type_id: args.type_id,
                from,
                to,
                day: hr::DayType::from_str(&args.day),
                second_half: args.second_half,
                reason: args.reason,
            };
            match client.submit_leave(&form).await {
                None => outcome(false, "Couldn't reach HR. Try again in a moment"),
                Some((ok, text, page)) => {
                    if page.contains("apply_leave_form") {
                        let parsed = client.read_apply_page(&page);
                        set_hr(|h| h.balances = parsed.balances);
                    }
                    let message = text.unwrap_or_else(|| {
                        if ok { "Leave applied. It's waiting for your manager.".into() } else { "Gradii HR didn't accept this leave.".into() }
                    });
                    outcome(ok, message)
                }
            }
        }
    };
    if result.ok {
        let (requests, _) = client.lists().await;
        if let Some(r) = requests {
            set_hr(|h| h.requests = r);
        }
    }
    save_cookies(&client);
    set_hr(|h| h.loading = false);
    result
}

pub async fn cancel(cancel_id: String) -> Outcome {
    if hr_account().is_none() {
        return outcome(false, "Your Gradii HR session ended. Sign in again.");
    }
    set_hr(|h| h.loading = true);
    let reply = HR.lock().await.cancel_leave(&cancel_id).await;
    set_hr(|h| h.loading = false);
    match reply {
        None => outcome(false, "Couldn't reach HR. Try again in a moment"),
        Some(message) => {
            refresh_hr(true).await;
            outcome(true, if message.is_empty() { "Leave request cancelled.".to_string() } else { message })
        }
    }
}

// ── Company link ──────────────────────────────────────────────────────────────

pub async fn link(code: String) -> Result<View, String> {
    let code = code.trim().to_string();
    if code.len() < 8 {
        return Err("Paste the setup code your admin gave you.".into());
    }
    match company::fetch_policy(&code).await {
        Err(company::Failure::BadCode) => {
            Err("This setup code wasn't accepted. Ask your admin for a new one on coco.gradii.ai.".into())
        }
        Err(company::Failure::Unreachable) => {
            Err("Couldn't reach coco.gradii.ai. Check the internet connection, then try again.".into())
        }
        Ok(policy) => {
            secrets::set(COMPANY_CODE_KEY, &code)?;
            inner().linked = true;
            LINKED.notify_waiters();
            crate::log::line("[Company] linked to coco.gradii.ai");
            apply_policy(policy);
            if let Some(app) = APP.get() {
                crate::enable_company_autostart(app);
            }
            tauri::async_runtime::spawn(upload(None));
            Ok(view())
        }
    }
}

pub fn unlink() -> View {
    let _ = secrets::clear(COMPANY_CODE_KEY);
    {
        let mut i = inner();
        i.linked = false;
        i.announcement = None;
        i.punch_error = None;
    }
    crate::log::line("[Company] unlinked");
    changed();
    view()
}

// ── Commands ──────────────────────────────────────────────────────────────────

#[tauri::command]
pub fn gradii_state() -> View {
    view()
}

#[tauri::command]
pub async fn gradii_hr_sign_in(user: String, password: String) -> Result<View, String> {
    sign_in(user, password).await
}

#[tauri::command]
pub async fn gradii_hr_sign_out() -> View {
    sign_out().await
}

#[tauri::command]
pub async fn gradii_hr_refresh(force: bool) -> View {
    refresh_hr(force).await;
    view()
}

#[tauri::command]
pub async fn gradii_hr_apply(leave: ApplyArgs) -> Outcome {
    apply(leave).await
}

#[tauri::command]
pub async fn gradii_hr_cancel(cancel_id: String) -> Outcome {
    cancel(cancel_id).await
}

#[tauri::command]
pub async fn gradii_company_link(code: String) -> Result<View, String> {
    link(code).await
}

#[tauri::command]
pub fn gradii_company_unlink() -> View {
    unlink()
}

/// Only from a click (the card's button, or Settings).
#[tauri::command]
pub async fn gradii_punch(punch_in: Option<bool>) -> Outcome {
    punch(punch_in).await
}

/// "Later" / "Not yet": this moment's card comes back in 30 minutes.
#[tauri::command]
pub fn gradii_prompt_later(moment: String) {
    let key = format!("{}.{moment}", activity::today_string());
    let mut i = inner();
    let count = i.prompts.get(&key).map(|p| p.0).unwrap_or(1);
    i.prompts.insert(key, (count, now_ms() + 30 * 60 * 1000));
}

#[tauri::command]
pub fn gradii_dismiss_announcement() {
    inner().announcement = None;
    changed();
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn formats_durations() {
        assert_eq!(duration(45 * 60_000), "45m");
        assert_eq!(duration((8 * 60 + 5) * 60_000), "8h 5m");
        assert_eq!(duration(-5), "0m");
    }

    #[test]
    fn forgets_yesterdays_punch() {
        let mut p = Prefs { punch_day: Some("2001-01-01".into()), punched_in: Some(1), ..Default::default() };
        roll_punch_day(&mut p);
        assert_eq!(p.punched_in, None);
        assert_eq!(p.punch_day.as_deref(), Some(activity::today_string().as_str()));
    }
}
