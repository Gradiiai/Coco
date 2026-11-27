// The company dashboard (coco.gradii.ai) — port of CompanyPolicy.swift, the
// punch half of PunchClock.swift and ActivityTracker.upload.
//
// Every call carries the employee's own setup code (Dashboard → Employees → Add
// employee), kept in the Credential Manager. No HR key is ever on the laptop:
// the dashboard records the punch and passes it on to hr.gradii.ai itself.

use std::time::Duration;

use reqwest::{redirect, Client};
use serde::Deserialize;
use serde_json::{json, Value};

use super::activity::DayActivity;

pub const API: &str = "https://coco.gradii.ai/api";

fn client() -> Client {
    Client::builder()
        .timeout(Duration::from_secs(20))
        .redirect(redirect::Policy::none())
        .user_agent(format!("Coco/{}", env!("CARGO_PKG_VERSION")))
        .build()
        .unwrap_or_default()
}

#[derive(Deserialize, Debug, Default, Clone, PartialEq)]
#[serde(default)]
pub struct Policy {
    pub pills: Vec<String>,
    pub voice: bool,
    pub tracking: bool,
    pub punch_reminders: bool,
    pub min_version: String,
    pub announcement: Option<Announcement>,
}

#[derive(Deserialize, Debug, Default, Clone, PartialEq)]
#[serde(default)]
pub struct Announcement {
    pub id: Value,
    pub text: String,
}

impl Announcement {
    pub fn id(&self) -> String {
        match &self.id {
            Value::String(s) => s.clone(),
            other => other.to_string(),
        }
    }
}

pub enum Failure {
    /// The dashboard refused the setup code (removed employee, new code made).
    BadCode,
    /// No answer, or not the one expected.
    Unreachable,
}

pub fn device() -> String {
    std::env::var("COMPUTERNAME").ok().filter(|s| !s.is_empty()).unwrap_or_else(|| "PC".into())
}

pub fn os() -> String {
    if cfg!(windows) { windows_version() } else { "Linux".into() }
}

/// "Windows 11 (22631)" from the registry, "Windows" when it can't be read.
#[cfg(windows)]
fn windows_version() -> String {
    use windows::core::w;
    use windows::Win32::System::Registry::{RegGetValueW, HKEY_LOCAL_MACHINE, RRF_RT_REG_SZ};
    let mut buf = [0u16; 64];
    let mut len = (buf.len() * 2) as u32;
    // SAFETY: the buffer and its size in bytes are passed together.
    let read = unsafe {
        RegGetValueW(
            HKEY_LOCAL_MACHINE,
            w!(r"SOFTWARE\Microsoft\Windows NT\CurrentVersion"),
            w!("CurrentBuildNumber"),
            RRF_RT_REG_SZ,
            None,
            Some(buf.as_mut_ptr() as *mut _),
            Some(&mut len),
        )
    };
    if read.is_err() {
        return "Windows".into();
    }
    let chars = (len as usize / 2).saturating_sub(1).min(buf.len());
    let build = String::from_utf16_lossy(&buf[..chars]);
    match build.trim().parse::<u32>() {
        Ok(b) if b >= 22000 => format!("Windows 11 ({b})"),
        Ok(b) => format!("Windows 10 ({b})"),
        Err(_) => "Windows".into(),
    }
}

#[cfg(not(windows))]
fn windows_version() -> String {
    "Windows".into()
}

fn account() -> String {
    std::env::var("USERNAME").or_else(|_| std::env::var("USER")).unwrap_or_default()
}

fn employee() -> String {
    crate::platform::user_full_name().unwrap_or_else(account)
}

/// policy.php: the policy, and the dashboard's Devices list learns this laptop and its version.
pub async fn fetch_policy(code: &str) -> Result<Policy, Failure> {
    let url = reqwest::Url::parse_with_params(
        &format!("{API}/policy.php"),
        &[("device", device()), ("os", os()), ("version", env!("CARGO_PKG_VERSION").to_string())],
    )
    .map_err(|_| Failure::Unreachable)?;
    let resp = client().get(url).bearer_auth(code).send().await.map_err(|_| Failure::Unreachable)?;
    match resp.status().as_u16() {
        200 => {}
        401 | 403 => return Err(Failure::BadCode),
        _ => return Err(Failure::Unreachable),
    }
    let body: Value = resp.json().await.map_err(|_| Failure::Unreachable)?;
    if body.get("ok").and_then(Value::as_bool) != Some(true) {
        return Err(Failure::Unreachable);
    }
    serde_json::from_value(body).map_err(|_| Failure::Unreachable)
}

/// ingest.php: one day's totals.
pub async fn upload(code: &str, day: &DayActivity) -> bool {
    let body = json!({
        "employee": employee(),
        "account": account(),
        "device": device(),
        "os": os(),
        "version": env!("CARGO_PKG_VERSION"),
        "activity": day,
    });
    match client().post(format!("{API}/ingest.php")).bearer_auth(code).json(&body).send().await {
        Ok(r) if r.status().as_u16() == 200 => true,
        Ok(r) => {
            crate::log::line(format!("[Activity] upload answered {}, retried later", r.status().as_u16()));
            false
        }
        Err(_) => {
            crate::log::line("[Activity] upload failed, retried later");
            false
        }
    }
}

pub struct PunchReply {
    pub place: Option<String>,
    /// "sent" once uKnowva took it; "not-linked" / "failed" otherwise.
    pub hr: Option<String>,
}

/// punch.php: the time is the server's. No location from Windows: the
/// dashboard records "Location off".
pub async fn punch(code: &str, punch_in: bool) -> Result<PunchReply, Failure> {
    let body = json!({
        "type": if punch_in { "in" } else { "out" },
        "time": chrono::Utc::now().to_rfc3339_opts(chrono::SecondsFormat::Secs, true),
        "employee": employee(),
        "account": account(),
        "device": device(),
    });
    let resp = client()
        .post(format!("{API}/punch.php"))
        .bearer_auth(code)
        .json(&body)
        .send()
        .await
        .map_err(|_| Failure::Unreachable)?;
    match resp.status().as_u16() {
        200 => {}
        401 | 403 => return Err(Failure::BadCode),
        _ => return Err(Failure::Unreachable),
    }
    let reply: Value = resp.json().await.map_err(|_| Failure::Unreachable)?;
    if reply.get("ok").and_then(Value::as_bool) != Some(true) {
        return Err(Failure::Unreachable);
    }
    Ok(PunchReply {
        place: reply.get("place").and_then(Value::as_str).map(str::to_string),
        hr: reply.get("hr").and_then(Value::as_str).map(str::to_string),
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reads_the_dashboard_policy() {
        let p: Policy = serde_json::from_str(
            r#"{"pills":["integration_gradiihr","integration_github"],"voice":true,"tracking":false,
                "punch_reminders":true,"min_version":"0.6.1","announcement":{"id":"3","text":"Office closed Friday"},"ok":true}"#,
        )
        .unwrap();
        assert_eq!(p.pills.len(), 2);
        assert!(!p.tracking);
        assert_eq!(p.announcement.as_ref().unwrap().id(), "3");
        let none: Policy = serde_json::from_str(r#"{"pills":[],"announcement":null,"ok":true}"#).unwrap();
        assert!(none.announcement.is_none());
    }
}
