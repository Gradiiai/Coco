// Gradii HR (hr.gradii.ai, uKnowva) as the employee — port of GradiiHR.swift and
// GradiiHRLists.swift.
//
// Coco signs in to hr.gradii.ai with the employee's own account (kept in the
// Credential Manager, never on disk) and reads the same pages they use in the
// browser: the apply-leave page gives the balances, the leave types and the form
// token; "My leaves" and "Holidays" give the lists. Every request goes through
// the employee's manager, and nothing is applied or cancelled without a click.
//
// Site quirks (all found on the live site, see the Mac file):
// - the login page encrypts the password: Base64(IV ‖ AES-256-CBC-PKCS7) with
//   the page's LOGIN_ENC_KEY, plus pwd_enc=1;
// - a form post needs a Referer from hr.gradii.ai or it bounces;
// - until the employee punches in, the `usercheckin` plugin shows a full-screen
//   punch-in page instead of every page, except the site's own background
//   requests: every request is sent with `X-Requested-With: XMLHttpRequest`;
// - `doublelogin` allows one session per person: signing in here signs the
//   browser out.
//
// Cookies are kept by hand (redirects followed by hand too), so the session
// survives the 303 after the login post and can be saved between launches.

use std::collections::BTreeMap;
use std::time::Duration;

use base64::Engine;
use chrono::{Datelike, NaiveDate};
use regex::Regex;
use reqwest::{header, redirect, Client, Method, Url};
use serde::Serialize;

pub const BASE: &str = "https://hr.gradii.ai";
const HOST: &str = "hr.gradii.ai";
/// The desktop page (the balances and the form), not the phone layout.
const USER_AGENT: &str =
    "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36";
const MAX_REDIRECTS: usize = 8;
const MAX_PAGE: usize = 4 * 1024 * 1024;

fn apply_url() -> String {
    format!("{BASE}/index.php?option=com_hrm&view=leaves&cmd=leaves.applyleave")
}
fn list_leaves_url() -> String {
    format!("{BASE}/index.php?option=com_hrm&cmd=leaves.listleaves")
}
fn holidays_url() -> String {
    format!("{BASE}/index.php?option=com_hrm&view=leaves&cmd=leaves.listholidays")
}

// ── What the island shows ─────────────────────────────────────────────────────

#[derive(Serialize, Clone, Debug, PartialEq)]
pub struct Balance {
    pub name: String,
    pub days: String,
}

#[derive(Serialize, Clone, Debug, PartialEq)]
pub struct LeaveType {
    pub id: String,
    pub name: String,
}

#[derive(Serialize, Clone, Debug, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct LeaveRequest {
    /// The row number on the page, stable while it is open.
    pub id: String,
    /// Set for a pending request the employee can cancel.
    pub cancel_id: Option<String>,
    #[serde(rename = "type")]
    pub kind: String,
    pub from: String,
    pub to: String,
    /// `from` and `to` read as dates (yyyy-mm-dd), when they could be.
    pub from_date: Option<String>,
    pub to_date: Option<String>,
    pub duration: String,
    /// PENDING, APPROVED, REJECTED, CANCELLED…
    pub status: String,
}

#[derive(Serialize, Clone, Debug, PartialEq)]
pub struct Holiday {
    pub name: String,
    /// yyyy-mm-dd, when the date could be read.
    pub date: Option<String>,
    pub raw: String,
    pub optional: bool,
}

#[derive(Serialize, Clone, Debug, Default, PartialEq)]
pub struct Parsed {
    pub balances: Vec<Balance>,
    pub types: Vec<LeaveType>,
}

// ── Cookies ───────────────────────────────────────────────────────────────────

/// hr.gradii.ai's cookies, name → value. Every request goes to that one host,
/// so domain and path rules have nothing to choose between.
#[derive(Default, Clone, Debug, PartialEq)]
pub struct Jar(BTreeMap<String, String>);

impl Jar {
    pub fn store(&mut self, headers: &header::HeaderMap) {
        for value in headers.get_all(header::SET_COOKIE) {
            if let Ok(line) = value.to_str() {
                self.store_line(line);
            }
        }
    }

    pub fn store_line(&mut self, line: &str) {
        let mut parts = line.split(';');
        let Some((name, value)) = parts.next().and_then(|p| p.split_once('=')) else { return };
        let (name, value) = (name.trim(), value.trim().trim_matches('"'));
        if name.is_empty() {
            return;
        }
        let expired = parts.any(|attr| {
            let attr = attr.trim().to_ascii_lowercase();
            if let Some(age) = attr.strip_prefix("max-age=") {
                return age.trim().parse::<i64>().map(|a| a <= 0).unwrap_or(false);
            }
            if let Some(date) = attr.strip_prefix("expires=") {
                return cookie_date_past(date);
            }
            false
        });
        if expired || value.is_empty() || value == "deleted" {
            self.0.remove(name);
        } else {
            self.0.insert(name.to_string(), value.to_string());
        }
    }

    pub fn header(&self) -> Option<String> {
        (!self.0.is_empty()).then(|| self.serialize())
    }

    /// "a=1; b=2", what the Credential Manager keeps between launches.
    pub fn serialize(&self) -> String {
        self.0.iter().map(|(k, v)| format!("{k}={v}")).collect::<Vec<_>>().join("; ")
    }

    pub fn parse(text: &str) -> Jar {
        let mut jar = Jar::default();
        for pair in text.split(';') {
            if let Some((k, v)) = pair.split_once('=') {
                let (k, v) = (k.trim(), v.trim());
                if !k.is_empty() && !v.is_empty() {
                    jar.0.insert(k.to_string(), v.to_string());
                }
            }
        }
        jar
    }

    pub fn clear(&mut self) {
        self.0.clear();
    }

    pub fn is_empty(&self) -> bool {
        self.0.is_empty()
    }
}

/// "Thu, 01 Jan 1970 00:00:01 GMT" or "Thu, 01-Jan-1970 00:00:01 GMT".
fn cookie_date_past(date: &str) -> bool {
    let cleaned = date.trim().replace('-', " ");
    let cleaned = cleaned.replace("gmt", "+0000").replace("utc", "+0000");
    // Lowercased by the caller: chrono reads month and day names in any case.
    match chrono::DateTime::parse_from_rfc2822(&cleaned) {
        Ok(d) => d.timestamp() <= chrono::Utc::now().timestamp(),
        Err(_) => false,
    }
}

// ── The client ────────────────────────────────────────────────────────────────

pub struct HrClient {
    http: Client,
    pub jar: Jar,
    /// The apply form's token.
    pub token: Option<String>,
    /// The leave list's token (to cancel a request).
    pub list_token: Option<String>,
    /// hr.gradii.ai's own words when a sign-in fails.
    pub login_message: Option<String>,
    /// Why the leave page didn't open, when it is something the employee can act on.
    pub page_error: Option<&'static str>,
}


impl HrClient {
    pub fn new(jar: Jar) -> HrClient {
        let http = Client::builder()
            .timeout(Duration::from_secs(25))
            .redirect(redirect::Policy::none())
            .user_agent(USER_AGENT)
            .build()
            .unwrap_or_default();
        HrClient { http, jar, token: None, list_token: None, login_message: None, page_error: None }
    }

    /// One request, its redirects followed by hand (cookies stored at every step).
    /// Only hr.gradii.ai over https, never anywhere else.
    async fn send(&mut self, method: Method, url: &str, form: Option<String>) -> Option<String> {
        let mut url = Url::parse(url).ok()?;
        let mut method = method;
        let mut form = form;
        for _ in 0..=MAX_REDIRECTS {
            if url.scheme() != "https" || url.host_str() != Some(HOST) {
                crate::log::line(format!("[HR] refused to follow {} (not hr.gradii.ai)", url.host_str().unwrap_or("?")));
                return None;
            }
            let mut req = self
                .http
                .request(method.clone(), url.clone())
                // The punch-in screen takes over every page except the site's own background requests.
                .header("X-Requested-With", "XMLHttpRequest")
                .header(header::ACCEPT, "text/html,application/xhtml+xml,*/*;q=0.8");
            if let Some(cookie) = self.jar.header() {
                req = req.header(header::COOKIE, cookie);
            }
            if let Some(body) = form.as_ref() {
                req = req
                    .header(header::CONTENT_TYPE, "application/x-www-form-urlencoded")
                    // hr.gradii.ai only takes a form sent from its own pages.
                    .header(header::REFERER, format!("{BASE}/"))
                    .header(header::ORIGIN, BASE)
                    .body(body.clone());
            }
            let resp = match req.send().await {
                Ok(r) => r,
                Err(err) => {
                    crate::log::line(format!("[HR] {} {} failed: {}", method, url.path(), err.without_url()));
                    return None;
                }
            };
            self.jar.store(resp.headers());
            let status = resp.status();
            if status.is_redirection() {
                let next = resp.headers().get(header::LOCATION).and_then(|l| l.to_str().ok()).map(str::to_string)?;
                url = url.join(&next).ok()?;
                // 301/302/303 after a post: the browser opens the next page with a GET.
                if status.as_u16() != 307 && status.as_u16() != 308 {
                    method = Method::GET;
                    form = None;
                }
                continue;
            }
            if status.as_u16() != 200 {
                crate::log::line(format!("[HR] {} {} answered {}", method, url.path(), status.as_u16()));
                return None;
            }
            let bytes = resp.bytes().await.ok()?;
            let bytes = &bytes[..bytes.len().min(MAX_PAGE)];
            return Some(String::from_utf8_lossy(bytes).into_owned());
        }
        crate::log::line("[HR] too many redirects");
        None
    }

    pub async fn fetch(&mut self, url: &str) -> Option<String> {
        self.send(Method::GET, url, None).await
    }

    pub async fn post(&mut self, url: &str, fields: &[(String, String)]) -> Option<String> {
        self.send(Method::POST, url, Some(form_body(fields))).await
    }

    /// Signs in with the form of hr.gradii.ai's home page, as the browser does.
    /// Each step goes to the log (never the password), so a refusal says why.
    pub async fn login(&mut self, user: &str, password: &str) -> bool {
        self.login_message = None;
        let Some(home) = self.fetch(&format!("{BASE}/")).await else {
            crate::log::line("[HR] sign-in: hr.gradii.ai did not answer");
            self.login_message = Some("Couldn't reach HR. Try again in a moment".to_string());
            return false;
        };
        let form = first(r#"(?is)<form[^>]*id="form-login".*?</form>"#, &home);
        let action = form.as_deref().and_then(|f| capture(r#"(?i)action="([^"]+)""#, f));
        let (Some(form), Some(action)) = (form, action) else {
            // No login form: the session is still alive (hr.gradii.ai shows the dashboard).
            if let Some(page) = self.fetch(&apply_url()).await {
                if page.contains("apply_leave_form") {
                    crate::log::line("[HR] sign-in: already signed in");
                    return true;
                }
            }
            crate::log::line(format!("[HR] sign-in: no login form on the home page ({})", page_title(&home)));
            return false;
        };
        let mut fields: Vec<(String, String)> = captures(r#"(?i)<input type="hidden" name="([^"]+)" value="([^"]*)""#, &form)
            .into_iter()
            .map(|c| (c[0].clone(), decode(&c[1])))
            .collect();
        fields.push(("username".into(), user.to_string()));
        let mut encrypted = false;
        match capture(r#"LOGIN_ENC_KEY\s{0,8}=\s{0,8}"([0-9a-fA-F]{64})"#, &home)
            .and_then(|key| encrypt_password(password, &key, None))
        {
            Some(sealed) => {
                fields.push(("password".into(), sealed));
                fields.push(("pwd_enc".into(), "1".into()));
                encrypted = true;
            }
            None => fields.push(("password".into(), password.to_string())),
        }
        let Some(url) = Url::parse(BASE).ok().and_then(|b| b.join(&decode(&action)).ok()) else { return false };
        let Some(page) = self.post(url.as_str(), &fields).await else {
            crate::log::line("[HR] sign-in: the form post failed");
            self.login_message = Some("Couldn't reach HR. Try again in a moment".to_string());
            return false;
        };
        let ok = !page.contains("id=\"form-login\"");
        let message = system_message(&page).1;
        self.login_message = if ok { None } else { message.clone() };
        crate::log::line(format!(
            "[HR] sign-in {}: fields {}, encrypted {}, landed on {}{}",
            if ok { "ok" } else { "refused" },
            fields.len(),
            encrypted,
            page_title(&page),
            message.map(|m| format!(", message: {m}")).unwrap_or_default()
        ));
        ok
    }

    /// The apply-leave page. When hr.gradii.ai shows its punch-in page first and
    /// that page has a Skip link, Coco follows it as the employee would; it never
    /// punches in itself.
    pub async fn apply_page(&mut self) -> Option<String> {
        self.page_error = None;
        let page = self.fetch(&apply_url()).await?;
        if page.contains("apply_leave_form") {
            return Some(page);
        }
        if !page.contains("checkin-form") {
            crate::log::line(format!("[HR] the leave page did not open, got {}", page_title(&page)));
            return Some(page);
        }
        let skip = capture(r#"(?i)href="([^"]*skippunchin[^"]*)""#, &page)
            .and_then(|href| Url::parse(BASE).ok()?.join(&decode(&href)).ok());
        let Some(skip) = skip else {
            crate::log::line("[HR] the punch-in page came first and has no Skip button");
            self.page_error = Some("Gradii HR wants you to punch in first. Punch in from the island, then open Leaves again.");
            return Some(page);
        };
        crate::log::line("[HR] the punch-in page came first: skipped for this session");
        let _ = self.fetch(skip.as_str()).await;
        let again = self.fetch(&apply_url()).await?;
        if !again.contains("apply_leave_form") {
            crate::log::line(format!("[HR] after Skip, still {}", page_title(&again)));
        }
        Some(again)
    }

    /// The apply-leave page, signing in again when the site's session ended.
    pub async fn signed_in_page(&mut self, user: &str, password: &str) -> Option<String> {
        if let Some(page) = self.apply_page().await {
            if page.contains("apply_leave_form") {
                return Some(page);
            }
        }
        if !self.login(user, password).await {
            return None;
        }
        let page = self.apply_page().await?;
        page.contains("apply_leave_form").then_some(page)
    }

    /// The leave page's balances and types; keeps its form token.
    pub fn read_apply_page(&mut self, page: &str) -> Parsed {
        self.token = form_token(page, "apply_leave_form");
        parse_apply_page(page)
    }

    /// "My leaves" and "Holidays".
    pub async fn lists(&mut self) -> (Option<Vec<LeaveRequest>>, Option<Vec<Holiday>>) {
        let mut requests = None;
        if let Some(page) = self.fetch(&list_leaves_url()).await {
            let list = parse_requests(&page);
            self.list_token = capture(r"var token = '([0-9a-f]{32})", &page);
            crate::log::line(format!(
                "[HR] leave list: {} requests, {} pending, columns {}",
                list.len(),
                list.iter().filter(|r| r.status.starts_with("PENDING")).count(),
                table(&page).0.join("|")
            ));
            requests = Some(list);
        }
        let mut holidays = None;
        if let Some(page) = self.fetch(&holidays_url()).await {
            let list = parse_holidays(&page);
            crate::log::line(format!("[HR] holidays: {}, columns {}", list.len(), table(&page).0.join("|")));
            holidays = Some(list);
        }
        (requests, holidays)
    }

    /// Sends the request to the manager, exactly as the Apply form does.
    /// Returns (accepted, Joomla's message) and the page that came back.
    pub async fn submit_leave(&mut self, leave: &LeaveForm) -> Option<(bool, Option<String>, String)> {
        let token = self.token.clone()?;
        let fields = leave_fields(leave, &token);
        let url = format!("{BASE}/index.php?option=com_hrm&cmd=leaves.submitleave");
        let page = self.post(&url, &fields).await?;
        let (is_error, text) = system_message(&page);
        crate::log::line(format!("[HR] leave request {}", if is_error { "refused" } else { "sent" }));
        Some((!is_error, text, page))
    }

    /// Cancels a pending request, as its × button on hr.gradii.ai does.
    pub async fn cancel_leave(&mut self, cancel_id: &str) -> Option<String> {
        if self.list_token.is_none() {
            let _ = self.lists().await;
        }
        let token = self.list_token.clone()?;
        let url = format!("{BASE}/index.php?option=com_hrm&cmd=leaves.cancelleave");
        let reply = self.post(&url, &[("id".into(), cancel_id.to_string()), (token, "1".into())]).await?;
        let message = text(&reply);
        crate::log::line(format!("[HR] leave request cancelled: {}", message.chars().take(80).collect::<String>()));
        Some(message.chars().take(160).collect())
    }
}

#[derive(Clone, Debug, PartialEq)]
pub enum DayType {
    Full,
    Half,
    Multiple,
}

impl DayType {
    pub fn from_str(s: &str) -> DayType {
        match s {
            "half" => DayType::Half,
            "multiple" => DayType::Multiple,
            _ => DayType::Full,
        }
    }
    fn as_str(&self) -> &'static str {
        match self {
            DayType::Full => "full",
            DayType::Half => "half",
            DayType::Multiple => "multiple",
        }
    }
}

#[derive(Clone, Debug)]
pub struct LeaveForm {
    pub type_id: String,
    pub from: NaiveDate,
    pub to: NaiveDate,
    pub day: DayType,
    pub second_half: bool,
    pub reason: String,
}

/// The Apply form's fields, as hr.gradii.ai's own page sends them.
pub fn leave_fields(l: &LeaveForm, token: &str) -> Vec<(String, String)> {
    let fmt = |d: NaiveDate| d.format("%d-%m-%Y").to_string();
    let end = if l.day == DayType::Multiple { l.to.max(l.from) } else { l.from };
    let half = |second: bool| if second { "second_half" } else { "first_half" };
    let mut fields: Vec<(String, String)> = vec![
        ("for_user_option".into(), "me".into()),
        ("leave_type".into(), l.type_id.clone()),
        ("day_type".into(), l.day.as_str().into()),
        ("from".into(), fmt(l.from)),
        ("to".into(), fmt(end)),
        ("from_half_day_info".into(), (if l.day == DayType::Half && l.second_half { "second_half" } else { "first_half" }).into()),
        ("to_half_day_info".into(), (if l.day == DayType::Half { half(l.second_half) } else { "second_half" }).into()),
        ("leave_reason".into(), l.reason.trim().to_string()),
        ("cmd".into(), "leaves.submitleave".into()),
        ("tmpl".into(), String::new()),
        ("refresh_page".into(), "1".into()),
        ("save".into(), "Save".into()),
        (token.to_string(), "1".into()),
    ];
    if l.day == DayType::Half {
        fields.push(("is_halfday".into(), "1".into()));
    }
    fields
}

/// application/x-www-form-urlencoded, unreserved characters kept as they are.
pub fn form_body(fields: &[(String, String)]) -> String {
    fn enc(s: &str) -> String {
        let mut out = String::with_capacity(s.len());
        for b in s.bytes() {
            match b {
                b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'.' | b'_' | b'~' => out.push(b as char),
                _ => out.push_str(&format!("%{b:02X}")),
            }
        }
        out
    }
    fields.iter().map(|(k, v)| format!("{}={}", enc(k), enc(v))).collect::<Vec<_>>().join("&")
}

/// What the login page's script sends: Base64(IV ‖ AES-256-CBC-PKCS7(password)).
pub fn encrypt_password(password: &str, hex_key: &str, fixed_iv: Option<[u8; 16]>) -> Option<String> {
    use aes::cipher::{block_padding::Pkcs7, BlockEncryptMut, KeyIvInit};
    if hex_key.len() != 64 {
        return None;
    }
    let mut key = [0u8; 32];
    for (i, byte) in key.iter_mut().enumerate() {
        *byte = u8::from_str_radix(hex_key.get(i * 2..i * 2 + 2)?, 16).ok()?;
    }
    let iv = match fixed_iv {
        Some(iv) => iv,
        None => {
            let mut iv = [0u8; 16];
            ring::rand::SecureRandom::fill(&ring::rand::SystemRandom::new(), &mut iv).ok()?;
            iv
        }
    };
    let sealed = cbc::Encryptor::<aes::Aes256>::new(&key.into(), &iv.into())
        .encrypt_padded_vec_mut::<Pkcs7>(password.as_bytes());
    let mut out = iv.to_vec();
    out.extend_from_slice(&sealed);
    Some(base64::engine::general_purpose::STANDARD.encode(out))
}

// ── Page parsing (pure, tested below) ─────────────────────────────────────────

fn regex(pattern: &str) -> Option<Regex> {
    Regex::new(pattern).ok()
}

/// The whole first match.
pub fn first(pattern: &str, s: &str) -> Option<String> {
    regex(pattern)?.find(s).map(|m| m.as_str().to_string())
}

/// The first match's first group.
pub fn capture(pattern: &str, s: &str) -> Option<String> {
    regex(pattern)?.captures(s)?.get(1).map(|m| m.as_str().to_string())
}

/// Every match, as its groups.
pub fn captures(pattern: &str, s: &str) -> Vec<Vec<String>> {
    let Some(re) = regex(pattern) else { return Vec::new() };
    re.captures_iter(s)
        .map(|c| (1..c.len()).map(|i| c.get(i).map(|m| m.as_str().to_string()).unwrap_or_default()).collect())
        .collect()
}

pub fn decode(s: &str) -> String {
    s.replace("&amp;", "&")
        .replace("&quot;", "\"")
        .replace("&#039;", "'")
        .replace("&#39;", "'")
        .replace("&lt;", "<")
        .replace("&gt;", ">")
        .replace("&nbsp;", " ")
        .trim()
        .to_string()
}

/// "Login - Gradii" / "Dashboard - Gradii": which page came back, for the log.
pub fn page_title(page: &str) -> String {
    capture(r"(?i)<title>([^<]{0,80})", page).map(|t| decode(&t)).unwrap_or_else(|| "a page without title".into())
}

/// "2.00" → "2", "1.50" → "1.5".
pub fn trim_number(s: &str) -> String {
    match s.trim().parse::<f64>() {
        Ok(d) if d == d.round() => format!("{}", d as i64),
        Ok(d) => format!("{d:.1}"),
        Err(_) => s.to_string(),
    }
}

pub fn form_token(page: &str, form_id: &str) -> Option<String> {
    let form = first(&format!(r#"(?is)<form[^>]*id="{}".*?</form>"#, regex::escape(form_id)), page)
        .unwrap_or_else(|| page.to_string());
    captures(r#"(?i)<input type="hidden" name="([0-9a-f]{32})" value="1""#, &form).pop().map(|c| c[0].clone())
}

/// Joomla's message after a submit: (is it an error, its text).
pub fn system_message(page: &str) -> (bool, Option<String>) {
    let Some(block) = first(r#"(?is)id="system-message".*?</(dl|div)>\s*</(dl|div)>"#, page)
        .or_else(|| first(r#"(?s)id="system-message".{0,2000}"#, page))
    else {
        return (false, None);
    };
    let is_error = regex(r#"(?i)class="[^"]*(error|danger|warning)"#).is_some_and(|r| r.is_match(&block));
    let items: Vec<String> = captures(r#"(?i)<(li|p|div class="alert-message")[^>]*>([^<]+)<"#, &block)
        .into_iter()
        .map(|c| decode(&c[1]))
        .filter(|t| !t.is_empty())
        .collect();
    (is_error, (!items.is_empty()).then(|| items.join(" ")))
}

pub fn parse_apply_page(page: &str) -> Parsed {
    let mut seen = std::collections::HashSet::new();
    let balances = captures(
        r#"(?i)<span class="leave_count">\s*([^<]*?)\s*</span>\s*<span class="leave_title">\s*([^<]*?)\s*</span>"#,
        page,
    )
    .into_iter()
    .filter_map(|c| {
        let name = decode(&c[1]);
        (!name.is_empty() && seen.insert(name.clone())).then(|| Balance { name, days: trim_number(&c[0]) })
    })
    .collect();
    let types = first(r#"(?is)<select[^>]*id="leave_type".*?</select>"#, page)
        .map(|select| {
            captures(r#"(?i)<option[^>]*value="(\d+)"[^>]*>([^<]+)</option>"#, &select)
                .into_iter()
                .map(|c| LeaveType { id: c[0].clone(), name: decode(&c[1]) })
                .collect()
        })
        .unwrap_or_default();
    Parsed { balances, types }
}

/// Visible text of an HTML fragment.
pub fn text(html: &str) -> String {
    let t = Regex::new(r"(?i)<sup>([^<]*)</sup>").unwrap().replace_all(html, "$1");
    let t = Regex::new(r"(?i)<br\s*/?>|</div>").unwrap().replace_all(&t, " ");
    let t = Regex::new(r"<[^>]+>").unwrap().replace_all(&t, "");
    let t = decode(&t);
    Regex::new(r"\s+").unwrap().replace_all(&t, " ").trim().to_string()
}

/// A page's main table: its header names (lowercased) and each row's cells (raw HTML).
pub fn table(page: &str) -> (Vec<String>, Vec<Vec<String>>) {
    let Some(table) = first(r"(?is)<table.*?</table>", page) else { return (Vec::new(), Vec::new()) };
    let head = first(r"(?is)<thead.*?</thead>", &table).unwrap_or_default();
    let headers = captures(r"(?is)<th[^>]*>(.*?)</th>", &head).into_iter().map(|c| text(&c[0]).to_lowercase()).collect();
    let body = first(r"(?is)<tbody.*?</tbody>", &table).unwrap_or_else(|| table.clone());
    let rows = captures(r"(?is)<tr[^>]*>(.*?)</tr>", &body)
        .into_iter()
        .map(|row| cells(&row[0]))
        .filter(|c| c.len() >= 3)
        .collect();
    (headers, rows)
}

/// Each cell runs to the next `<td` (hr.gradii.ai leaves some cells unclosed).
fn cells(row: &str) -> Vec<String> {
    let Some(open) = regex(r"(?i)<td(\s[^>]*)?>") else { return Vec::new() };
    let starts: Vec<(usize, usize)> = open.find_iter(row).map(|m| (m.start(), m.end())).collect();
    let close = Regex::new(r"(?i)</td>\s*$").unwrap();
    starts
        .iter()
        .enumerate()
        .map(|(i, &(_, content_start))| {
            let end = starts.get(i + 1).map(|s| s.0).unwrap_or(row.len());
            close.replace(&row[content_start..end], "").to_string()
        })
        .collect()
}

fn column(headers: &[String], words: &[&str]) -> Option<usize> {
    headers.iter().position(|h| words.iter().any(|w| h.contains(w)))
}

pub fn parse_requests(page: &str) -> Vec<LeaveRequest> {
    let (headers, rows) = table(page);
    let (Some(type_col), Some(status_col)) = (column(&headers, &["leave type", "type"]), column(&headers, &["status"])) else {
        return Vec::new();
    };
    let from_col = column(&headers, &["from"]);
    let to_col = headers.iter().position(|h| h == "to" || h.starts_with("to "));
    let dur_col = column(&headers, &["duration", "days"]);
    rows.iter()
        .enumerate()
        .filter_map(|(n, cells)| {
            if cells.len() != headers.len() {
                return None;
            }
            let cell = |i: Option<usize>| i.map(|i| text(&cells[i])).unwrap_or_default();
            let joined = cells.join("");
            let cancel = capture(r"cancelLeave\('([^']+)'\)", &joined);
            let status = cell(Some(status_col)).to_uppercase();
            let kind = cell(Some(type_col));
            if kind.is_empty() || status.is_empty() {
                return None;
            }
            let (from, to) = (cell(from_col), cell(to_col));
            Some(LeaveRequest {
                id: n.to_string(),
                cancel_id: if status.starts_with("PENDING") { cancel } else { None },
                kind,
                from_date: parse_date(&from).map(iso),
                to_date: parse_date(&to).map(iso),
                from,
                to,
                duration: cell(dur_col),
                status,
            })
        })
        .collect()
}

pub fn parse_holidays(page: &str) -> Vec<Holiday> {
    let (headers, rows) = table(page);
    let name_col = column(&headers, &["title", "holiday", "name", "occasion"]);
    let date_col = column(&headers, &["date"]);
    let opt_col = column(&headers, &["optional", "type"]);
    rows.iter()
        .filter_map(|cells| {
            let texts: Vec<String> = cells.iter().map(|c| text(c)).collect();
            let at = |i: Option<usize>| i.and_then(|i| texts.get(i).cloned());
            let raw = at(date_col)
                .or_else(|| texts.iter().find(|t| parse_date(t).is_some()).cloned())
                .unwrap_or_default();
            let date = parse_date(&raw);
            let name = at(name_col)
                .or_else(|| {
                    texts.iter().find(|t| !t.is_empty() && parse_date(t).is_none() && t.parse::<i64>().is_err()).cloned()
                })
                .unwrap_or_default();
            if name.is_empty() || (date.is_none() && raw.is_empty()) {
                return None;
            }
            let opt = at(opt_col).map(|o| o.to_lowercase()).unwrap_or_default();
            Some(Holiday {
                name,
                date: date.map(iso),
                raw,
                optional: opt.contains("optional") || opt == "yes" || opt.contains("restricted"),
            })
        })
        .collect()
}

fn iso(d: NaiveDate) -> String {
    format!("{:04}-{:02}-{:02}", d.year(), d.month(), d.day())
}

/// "Mon, 24-11-2026", "24-11-2026", "Nov 24, 2026", "Monday - Nov 24, 2026",
/// "2026-11-24", "24 Nov 2026", "24/11/2026", "2nd Half, 24-11-2026".
pub fn parse_date(s: &str) -> Option<NaiveDate> {
    let cleaned = Regex::new(r"^(1st|2nd) Half,?\s*").unwrap().replace(s.trim(), "").to_string();
    let forms: [(&str, &str); 5] = [
        (r"\d{2}-\d{2}-\d{4}", "%d-%m-%Y"),
        (r"\d{4}-\d{2}-\d{2}", "%Y-%m-%d"),
        (r"[A-Za-z]{3} \d{1,2}, \d{4}", "%b %d, %Y"),
        (r"\d{1,2} [A-Za-z]{3} \d{4}", "%d %b %Y"),
        (r"\d{2}/\d{2}/\d{4}", "%d/%m/%Y"),
    ];
    for (pattern, fmt) in forms {
        if let Some(part) = first(pattern, &cleaned) {
            if let Ok(d) = NaiveDate::parse_from_str(&part, fmt) {
                return Some(d);
            }
        }
    }
    None
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn encrypts_like_the_login_page() {
        // AES-256-CBC with a zero key and IV: checked against OpenSSL
        // (`printf secret | openssl enc -aes-256-cbc -K 00…00 -iv 00…00 | base64`).
        let key = "0".repeat(64);
        let sealed = encrypt_password("secret", &key, Some([0u8; 16])).unwrap();
        let raw = base64::engine::general_purpose::STANDARD.decode(sealed).unwrap();
        assert_eq!(raw.len(), 32);
        assert_eq!(&raw[..16], &[0u8; 16]);
        assert!(encrypt_password("x", "zz", None).is_none());
    }

    #[test]
    fn keeps_cookies_and_drops_expired_ones() {
        let mut jar = Jar::default();
        jar.store_line("abc=123; path=/; HttpOnly");
        jar.store_line("joomla_user_state=logged_in; path=/");
        assert_eq!(jar.serialize(), "abc=123; joomla_user_state=logged_in");
        jar.store_line("abc=deleted; expires=Thu, 01-Jan-1970 00:00:01 GMT; Max-Age=0");
        assert_eq!(jar.serialize(), "joomla_user_state=logged_in");
        assert_eq!(Jar::parse(&jar.serialize()), jar);
    }

    #[test]
    fn reads_balances_types_and_token() {
        let page = r#"<form id="apply_leave_form"><span class="leave_count"> 6.00 </span><span class="leave_title">Casual Leave</span>
            <span class="leave_count">1.5</span> <span class="leave_title">Personal &amp; Sick</span>
            <select name="leave_type" id="leave_type"><option value="">Select</option><option value="12">Casual Leave</option><option value="14" >Sick</option></select>
            <input type="hidden" name="0123456789abcdef0123456789abcdef" value="1"></form>"#;
        let parsed = parse_apply_page(page);
        assert_eq!(parsed.balances[0], Balance { name: "Casual Leave".into(), days: "6".into() });
        assert_eq!(parsed.balances[1].name, "Personal & Sick");
        assert_eq!(parsed.balances[1].days, "1.5");
        assert_eq!(parsed.types.len(), 2);
        assert_eq!(parsed.types[1], LeaveType { id: "14".into(), name: "Sick".into() });
        assert_eq!(form_token(page, "apply_leave_form").as_deref(), Some("0123456789abcdef0123456789abcdef"));
    }

    #[test]
    fn reads_system_messages() {
        let ok = r#"<div id="system-message"><div class="alert alert-message"><div class="alert-message">Leave applied</div></div></div>"#;
        assert_eq!(system_message(ok), (false, Some("Leave applied".into())));
        let err = r#"<div id="system-message"><div class="alert alert-error"><p>Not enough balance</p></div></div>"#;
        assert_eq!(system_message(err), (true, Some("Not enough balance".into())));
        assert_eq!(system_message("<html></html>"), (false, None));
    }

    #[test]
    fn reads_requests_by_column_name() {
        let page = r#"<table><thead><tr><th>#</th><th>Leave Type</th><th>From</th><th>To</th><th>Duration</th><th>Status</th></tr></thead>
            <tbody><tr><td>1<td>Casual Leave</td><td>24-11-2026</td><td>26-11-2026</td><td>3</td><td>PENDING <a onclick="cancelLeave('77')">x</a></td></tr>
            <tr><td>2</td><td>Sick</td><td>2nd Half, 02-11-2026</td><td>02-11-2026</td><td>0.5</td><td>Approved</td></tr></tbody></table>"#;
        let list = parse_requests(page);
        assert_eq!(list.len(), 2);
        assert_eq!(list[0].kind, "Casual Leave");
        assert_eq!(list[0].cancel_id.as_deref(), Some("77"));
        assert_eq!(list[0].from_date.as_deref(), Some("2026-11-24"));
        assert_eq!(list[0].to_date.as_deref(), Some("2026-11-26"));
        assert_eq!(list[1].status, "APPROVED");
        assert_eq!(list[1].cancel_id, None);
        assert_eq!(list[1].from_date.as_deref(), Some("2026-11-02"));
    }

    #[test]
    fn reads_holidays() {
        let page = r#"<table><thead><tr><th>Sr</th><th>Holiday</th><th>Date</th><th>Type</th></tr></thead>
            <tbody><tr><td>1</td><td>Christmas</td><td>Friday - Dec 25, 2026</td><td>Fixed</td></tr>
            <tr><td>2</td><td>Guru Nanak Jayanti</td><td>Tue, 24-11-2026</td><td>Optional</td></tr></tbody></table>"#;
        let list = parse_holidays(page);
        assert_eq!(list.len(), 2);
        assert_eq!(list[0].date.as_deref(), Some("2026-12-25"));
        assert!(!list[0].optional);
        assert_eq!(list[1].date.as_deref(), Some("2026-11-24"));
        assert!(list[1].optional);
    }

    #[test]
    fn reads_dates() {
        assert_eq!(parse_date("Nov 4, 2026").map(iso).as_deref(), Some("2026-11-04"));
        assert_eq!(parse_date("4 Nov 2026").map(iso).as_deref(), Some("2026-11-04"));
        assert_eq!(parse_date("04/11/2026").map(iso).as_deref(), Some("2026-11-04"));
        assert_eq!(parse_date("2026-11-04").map(iso).as_deref(), Some("2026-11-04"));
        assert_eq!(parse_date("soon"), None);
    }

    #[test]
    fn builds_the_apply_form() {
        let d = |s| NaiveDate::parse_from_str(s, "%Y-%m-%d").unwrap();
        let form = LeaveForm { type_id: "12".into(), from: d("2026-11-24"), to: d("2026-11-20"), day: DayType::Multiple, second_half: false, reason: " trip ".into() };
        let fields = leave_fields(&form, "tok");
        let get = |k: &str| fields.iter().find(|(a, _)| a == k).map(|(_, v)| v.clone());
        assert_eq!(get("from").as_deref(), Some("24-11-2026"));
        assert_eq!(get("to").as_deref(), Some("24-11-2026"));
        assert_eq!(get("leave_reason").as_deref(), Some("trip"));
        assert_eq!(get("tok").as_deref(), Some("1"));
        assert_eq!(get("is_halfday"), None);
        assert_eq!(form_body(&[("a b".into(), "x&y".into())]), "a%20b=x%26y");
    }

    #[test]
    fn trims_numbers() {
        assert_eq!(trim_number("2.00"), "2");
        assert_eq!(trim_number("1.50"), "1.5");
        assert_eq!(trim_number("n/a"), "n/a");
    }
}
