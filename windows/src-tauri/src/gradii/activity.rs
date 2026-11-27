// Work tracking — port of ActivityTracker.swift (company installs only).
//
// Off unless this computer is linked to the company dashboard with the
// employee's own setup code (Settings → Integrations → Gradii), and the company
// policy allows it. Every 15 s it notes, for today only:
//   • whether the computer is in use (idle after 2 min without a key or a click),
//   • the app in front (its program name, e.g. "chrome" → Google Chrome),
//   • meeting time (Zoom, Teams, Webex in front).
// No screenshots, no keystrokes, no window titles, no page contents, and on
// Windows no website domains either (the Mac reads them from the browser; here
// that would mean reading window contents). The day is kept as JSON in
// %LOCALAPPDATA%\Coucou\activity\, shown to the employee in Settings, and sent
// to the company dashboard.

use std::collections::BTreeMap;
use std::path::PathBuf;

use serde::{Deserialize, Serialize};

pub const TICK_SECS: u64 = 15;
const IDLE_AFTER_SECS: u64 = 120;

#[derive(Serialize, Deserialize, Clone, Debug, Default, PartialEq)]
#[serde(rename_all = "camelCase", default)]
pub struct DayActivity {
    /// "2026-11-19", this computer's calendar.
    pub day: String,
    /// ISO 8601, UTC.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub first_active: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub last_active: Option<String>,
    pub active_seconds: i64,
    pub idle_seconds: i64,
    pub meeting_seconds: i64,
    /// App name → seconds in front while active.
    pub apps: BTreeMap<String, i64>,
    /// Website domain → seconds (always empty on Windows, kept for the dashboard's format).
    pub domains: BTreeMap<String, i64>,
}

impl DayActivity {
    pub fn new(day: &str) -> DayActivity {
        DayActivity { day: day.to_string(), ..Default::default() }
    }
}

pub fn today_string() -> String {
    chrono::Local::now().format("%Y-%m-%d").to_string()
}

fn folder() -> PathBuf {
    crate::settings::local_dir().join("activity")
}

fn file(day: &str) -> PathBuf {
    folder().join(format!("{day}.json"))
}

pub fn load(day: &str) -> Option<DayActivity> {
    let text = std::fs::read_to_string(file(day)).ok()?;
    serde_json::from_str(&text).ok()
}

pub fn save(day: &DayActivity) {
    let _ = std::fs::create_dir_all(folder());
    if let Ok(text) = serde_json::to_string(day) {
        let tmp = file(&day.day).with_extension("tmp");
        if std::fs::write(&tmp, text).is_ok() {
            let _ = std::fs::rename(&tmp, file(&day.day));
        }
    }
}

/// What one sample saw.
pub struct Sample {
    pub idle_secs: u64,
    pub app: Option<String>,
}

pub fn sample() -> Sample {
    Sample { idle_secs: idle_seconds(), app: foreground_program() }
}

/// Adds one tick to the day. Returns true when the computer was in use.
pub fn record(day: &mut DayActivity, s: &Sample, now_iso: &str, tracking_allowed: bool) -> bool {
    let secs = TICK_SECS as i64;
    if s.idle_secs >= IDLE_AFTER_SECS {
        day.idle_seconds += secs;
        return false;
    }
    if day.first_active.is_none() {
        day.first_active = Some(now_iso.to_string());
    }
    day.last_active = Some(now_iso.to_string());
    if !tracking_allowed {
        return true;
    }
    day.active_seconds += secs;
    if let Some(program) = &s.app {
        *day.apps.entry(app_name(program)).or_insert(0) += secs;
        if is_meeting_app(program) {
            day.meeting_seconds += secs;
        }
    }
    true
}

/// "chrome" → "Google Chrome": the names the dashboard shows for the usual apps,
/// the program's own name otherwise.
pub fn app_name(program: &str) -> String {
    let known = match program.to_ascii_lowercase().as_str() {
        "chrome" => "Google Chrome",
        "msedge" => "Microsoft Edge",
        "firefox" => "Firefox",
        "brave" => "Brave",
        "opera" => "Opera",
        "arc" => "Arc",
        "code" => "Visual Studio Code",
        "cursor" => "Cursor",
        "windsurf" => "Windsurf",
        "devenv" => "Visual Studio",
        "idea64" => "IntelliJ IDEA",
        "pycharm64" => "PyCharm",
        "webstorm64" => "WebStorm",
        "rider64" => "Rider",
        "windowsterminal" => "Terminal",
        "powershell" | "pwsh" => "PowerShell",
        "cmd" => "Command Prompt",
        "explorer" => "File Explorer",
        "outlook" | "olk" => "Outlook",
        "winword" => "Word",
        "excel" => "Excel",
        "powerpnt" => "PowerPoint",
        "onenote" => "OneNote",
        "ms-teams" | "teams" => "Microsoft Teams",
        "zoom" => "Zoom",
        "slack" => "Slack",
        "whatsapp" => "WhatsApp",
        "notion" => "Notion",
        "figma" => "Figma",
        "postman" => "Postman",
        "claude" => "Claude",
        "chatgpt" => "ChatGPT",
        "spotify" => "Spotify",
        "notepad" => "Notepad",
        "coco" | "coucou" => "Coco",
        _ => "",
    };
    if known.is_empty() { program.to_string() } else { known.to_string() }
}

pub fn is_meeting_app(program: &str) -> bool {
    matches!(
        program.to_ascii_lowercase().as_str(),
        "zoom" | "ms-teams" | "teams" | "webex" | "ciscocollabhost" | "webexmta" | "atmgr"
    )
}

// ── Windows ───────────────────────────────────────────────────────────────────

/// Seconds since the last key press, click or mouse move (this session).
#[cfg(windows)]
fn idle_seconds() -> u64 {
    use windows::Win32::System::SystemInformation::GetTickCount;
    use windows::Win32::UI::Input::KeyboardAndMouse::{GetLastInputInfo, LASTINPUTINFO};
    let mut info = LASTINPUTINFO { cbSize: std::mem::size_of::<LASTINPUTINFO>() as u32, dwTime: 0 };
    // SAFETY: a plain out-parameter of the right size.
    let ok = unsafe { GetLastInputInfo(&mut info) }.as_bool();
    if !ok {
        return 0;
    }
    let now = unsafe { GetTickCount() };
    (now.wrapping_sub(info.dwTime) / 1000) as u64
}

/// The program in front: "chrome", "Code", "ms-teams". Only its name, never a window title.
#[cfg(windows)]
fn foreground_program() -> Option<String> {
    use windows::Win32::Foundation::CloseHandle;
    use windows::Win32::System::Threading::{
        OpenProcess, QueryFullProcessImageNameW, PROCESS_NAME_WIN32, PROCESS_QUERY_LIMITED_INFORMATION,
    };
    use windows::Win32::UI::WindowsAndMessaging::{GetForegroundWindow, GetWindowThreadProcessId};
    // SAFETY: handles are checked and closed; the buffer outlives the call.
    unsafe {
        let hwnd = GetForegroundWindow();
        if hwnd.0.is_null() {
            return None;
        }
        let mut pid = 0u32;
        GetWindowThreadProcessId(hwnd, Some(&mut pid as *mut u32));
        if pid == 0 {
            return None;
        }
        let process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, false, pid).ok()?;
        let mut buf = [0u16; 1024];
        let mut len = buf.len() as u32;
        let named = QueryFullProcessImageNameW(process, PROCESS_NAME_WIN32, windows::core::PWSTR(buf.as_mut_ptr()), &mut len);
        let _ = CloseHandle(process);
        named.ok()?;
        let path = String::from_utf16_lossy(&buf[..len as usize]);
        std::path::Path::new(&path).file_stem().map(|s| s.to_string_lossy().to_string())
    }
}

// Linux: work tracking is a Windows feature of Coco (Gradii's laptops). Nothing is sampled.
#[cfg(not(windows))]
fn idle_seconds() -> u64 {
    u64::MAX
}

#[cfg(not(windows))]
fn foreground_program() -> Option<String> {
    None
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn records_active_idle_and_meetings() {
        let mut day = DayActivity::new("2026-11-23");
        let active = Sample { idle_secs: 3, app: Some("Zoom".into()) };
        assert!(record(&mut day, &active, "2026-11-23T04:00:00Z", true));
        assert!(record(&mut day, &Sample { idle_secs: 0, app: Some("chrome".into()) }, "2026-11-23T04:00:15Z", true));
        assert!(!record(&mut day, &Sample { idle_secs: 500, app: None }, "2026-11-23T04:00:30Z", true));
        assert_eq!(day.active_seconds, 30);
        assert_eq!(day.idle_seconds, 15);
        assert_eq!(day.meeting_seconds, 15);
        assert_eq!(day.apps.get("Google Chrome"), Some(&15));
        assert_eq!(day.first_active.as_deref(), Some("2026-11-23T04:00:00Z"));
        assert_eq!(day.last_active.as_deref(), Some("2026-11-23T04:00:15Z"));
    }

    #[test]
    fn policy_off_keeps_only_presence() {
        let mut day = DayActivity::new("2026-11-23");
        assert!(record(&mut day, &Sample { idle_secs: 0, app: Some("Code".into()) }, "t", false));
        assert_eq!(day.active_seconds, 0);
        assert!(day.apps.is_empty());
        assert_eq!(day.last_active.as_deref(), Some("t"));
    }

    #[test]
    fn serializes_like_the_mac() {
        let day = DayActivity::new("2026-11-23");
        let json = serde_json::to_value(&day).unwrap();
        assert_eq!(json["day"], "2026-11-23");
        assert_eq!(json["activeSeconds"], 0);
        assert!(json.get("firstActive").is_none());
    }
}
