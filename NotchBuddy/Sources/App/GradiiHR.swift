#if !APPSTORE
import CommonCrypto
import Foundation
import Security

// MARK: - Leaves on hr.gradii.ai (uKnowva), as the employee
//
// Coco signs in to hr.gradii.ai with the employee's own uKnowva account (kept in the Keychain,
// never on disk) and uses the same pages they use in the browser: the apply-leave page gives the
// balances, the leave types and the form token; the form sends the request to their manager.
// So everyone sees only their own leaves, and every request still goes through approval.
// Nothing is applied without a click on Apply in the notch card.

@MainActor
final class GradiiHR: ObservableObject {
    static let shared = GradiiHR()

    struct Balance: Identifiable, Equatable {
        var id: String { name }
        let name: String
        let days: String
    }

    struct LeaveType: Identifiable, Hashable {
        let id: String
        let name: String
    }

    enum DayType: String, CaseIterable { case full, half, multiple }

    @Published private(set) var balances: [Balance] = []
    @Published private(set) var types: [LeaveType] = []
    @Published private(set) var loading = false
    @Published private(set) var error: String?
    @Published private(set) var updated: Date?
    @Published private(set) var requests: [LeaveRequest] = []
    @Published private(set) var holidays: [Holiday] = []
    private var listToken: String?   // the leave list's form token (to cancel a request)

    static let base = URL(string: "https://hr.gradii.ai")!
    private static let userKey = "gradii-hr-username"     // Keychain
    private static let passwordKey = "gradii-hr-password" // Keychain
    private static let cookiesKey = "gradii-hr-cookies"   // Keychain: the website session

    private var token: String?
    /// hr.gradii.ai's own words when a sign-in fails ("Username and password do not match…").
    private var loginMessage: String?
    /// The session's own in-memory cookies (nothing shared with Safari, nothing on disk).
    /// Note: a bare `HTTPCookieStorage()` keeps nothing; the ephemeral configuration's does.
    private var jar: HTTPCookieStorage { session.configuration.httpCookieStorage! }
    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieAcceptPolicy = .always
        config.timeoutIntervalForRequest = 25
        config.httpAdditionalHeaders = [
            // hr.gradii.ai's punch-in screen takes over every page until the punch, except the
            // site's own background requests (marked like this): Coco reads pages that way.
            "X-Requested-With": "XMLHttpRequest",
            // The desktop page: the balances and the form, not the phone layout.
            "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15",
        ]
        return URLSession(configuration: config)
    }()

    private static var applyURL: URL {
        URL(string: "index.php?option=com_hrm&view=leaves&cmd=leaves.applyleave", relativeTo: base)!.absoluteURL
    }

    // MARK: Account

    static var username: String? { KeychainStore.shared.get(userKey).flatMap { $0.isEmpty ? nil : $0 } }
    static var hasAccount: Bool { username != nil && KeychainStore.shared.get(passwordKey)?.isEmpty == false }

    private init() {
        restoreCookies()
    }

    // MARK: Session cookies (kept so Coco signs in again only when the site's session ends)

    private func saveCookies() {
        let list: [[String: Any]] = (jar.cookies ?? []).filter { $0.domain.hasSuffix("gradii.ai") }.map { c in
            var d: [String: Any] = ["name": c.name, "value": c.value, "domain": c.domain, "path": c.path,
                                    "secure": c.isSecure]
            if let e = c.expiresDate { d["expires"] = e.timeIntervalSince1970 }
            return d
        }
        guard !list.isEmpty, let data = try? JSONSerialization.data(withJSONObject: list),
              let text = String(data: data, encoding: .utf8) else { return }
        KeychainStore.shared.set(Self.cookiesKey, value: text)
    }

    private func restoreCookies() {
        guard let text = KeychainStore.shared.get(Self.cookiesKey), let data = text.data(using: .utf8),
              let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return }
        for d in list {
            var props: [HTTPCookiePropertyKey: Any] = [
                .name: d["name"] as? String ?? "", .value: d["value"] as? String ?? "",
                .domain: d["domain"] as? String ?? "", .path: d["path"] as? String ?? "/",
            ]
            if d["secure"] as? Bool == true { props[.secure] = "TRUE" }
            if let e = d["expires"] as? Double { props[.expires] = Date(timeIntervalSince1970: e) }
            if let c = HTTPCookie(properties: props) { jar.setCookie(c) }
        }
    }

    /// Saves the account only once hr.gradii.ai accepts it.
    func saveAccount(user: String, password: String) async -> Bool {
        let user = user.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !user.isEmpty, !password.isEmpty else { return false }
        loading = true
        defer { loading = false }
        error = nil
        clearCookies()
        guard await login(user: user, password: password) else {
            error = loginMessage ?? String(localized: "leave.signin-failed")
            return false
        }
        // hr.gradii.ai took the password: keep it, even if the leave page then needs another try.
        KeychainStore.shared.set(Self.userKey, value: user)
        KeychainStore.shared.set(Self.passwordKey, value: password)
        saveCookies()
        updated = Date()
        guard let page = await applyPage(), page.contains("apply_leave_form") else {
            appendAppLog("nb.log", "[HR] signed in, but the apply-leave page did not open")
            if error == nil { error = String(localized: "leave.no-leave-page") }
            return true
        }
        saveCookies()
        parse(page)
        appendAppLog("nb.log", "[HR] signed in, \(balances.count) balances, \(types.count) leave types")
        return true
    }

    func signOut() {
        KeychainStore.shared.remove(Self.userKey)
        KeychainStore.shared.remove(Self.passwordKey)
        KeychainStore.shared.remove(Self.cookiesKey)
        clearCookies()
        balances = []
        types = []
        token = nil
        updated = nil
    }

    private func clearCookies() {
        jar.removeCookies(since: .distantPast)
    }

    // MARK: Balances

    /// Reads the apply-leave page (signing in again when the session ended).
    @discardableResult
    func refresh() async -> Bool {
        guard Self.hasAccount else {
            error = String(localized: "leave.no-account")
            return false
        }
        loading = true
        defer { loading = false }
        guard let page = await signedInPage() else {
            error = String(localized: "leave.session-ended")
            return false
        }
        error = nil
        parse(page)
        await refreshLists()
        return true
    }

    /// My leave requests and the holidays: two more pages, read after the balances.
    func refreshLists() async {
        if let page = await fetch(Self.listLeavesURL) {
            requests = Self.parseRequests(page)
            listToken = Self.firstMatch(#"(?<=var token = ')[0-9a-f]{32}"#, in: page)
            let headers = Self.table(in: page).headers
            appendAppLog("nb.log", "[HR] leave list: \(requests.count) requests, \(requests.filter(\.isPending).count) pending, columns \(headers.joined(separator: "|"))")
        }
        if let page = await fetch(Self.holidaysURL) {
            holidays = Self.parseHolidays(page)
            let next = upcomingHolidays.first
            appendAppLog("nb.log", "[HR] holiday dates: " + holidays.map { "\($0.raw)=\($0.date == nil ? "unread" : "ok")" }.joined(separator: ", "))
            appendAppLog("nb.log", "[HR] holidays: \(holidays.count), \(upcomingHolidays.count) to come, next \(next.map { "\($0.name) \($0.raw)" } ?? "none"), columns \(Self.table(in: page).headers.joined(separator: "|"))")
        }
    }

    /// Cancels a pending request, as its × button on hr.gradii.ai does. Only from a click.
    func cancel(_ request: LeaveRequest) async -> (ok: Bool, message: String) {
        guard let id = request.cancelId else { return (false, String(localized: "leave.apply-failed")) }
        loading = true
        defer { loading = false }
        if listToken == nil { await refreshLists() }
        guard let token = listToken else { return (false, String(localized: "leave.session-ended")) }
        let url = URL(string: "index.php?option=com_hrm&cmd=leaves.cancelleave", relativeTo: Self.base)!.absoluteURL
        guard let reply = await post(url, [("id", id), (token, "1")]) else {
            return (false, String(localized: "punch.failed"))
        }
        let message = Self.text(reply)
        appendAppLog("nb.log", "[HR] leave request cancelled: \(message.prefix(80))")
        await refresh()
        return (true, message.isEmpty ? String(localized: "leave.cancelled") : String(message.prefix(160)))
    }

    /// The card and the pill call this when they show: a new read when the last is 10 min old.
    func refreshIfStale() {
        guard Self.hasAccount, !loading else { return }
        if let u = updated, Date().timeIntervalSince(u) < 600, !balances.isEmpty { return }
        Task { await refresh() }
    }

    private func signedInPage() async -> String? {
        if let page = await applyPage(), page.contains("apply_leave_form") {
            saveCookies()   // the site may have renewed them
            return page
        }
        guard let user = Self.username, let password = KeychainStore.shared.get(Self.passwordKey),
              await login(user: user, password: password),
              let page = await applyPage(), page.contains("apply_leave_form") else { return nil }
        return page
    }

    /// The apply-leave page. Until the employee punches in, hr.gradii.ai shows its full-screen
    /// punch-in page instead of any other page; that page has a Skip button ("skip punch-in for
    /// this session"): Coco follows it, as the employee would, then opens the leave page again.
    /// It never punches in: the punch is the employee's, from the notch card.
    private func applyPage() async -> String? {
        guard let page = await fetch(Self.applyURL) else { return nil }
        if page.contains("apply_leave_form") { return page }
        guard page.contains("checkin-form") else {
            appendAppLog("nb.log", "[HR] the leave page did not open, got \(Self.pageTitle(page))")
            return page
        }
        guard let href = Self.firstMatch(#"(?<=href=")[^"]*skippunchin[^"]*"#, in: page),
              let skip = URL(string: Self.decode(href), relativeTo: Self.base)?.absoluteURL else {
            appendAppLog("nb.log", "[HR] the punch-in page came first and has no Skip button")
            error = String(localized: "leave.punch-first")
            return page
        }
        appendAppLog("nb.log", "[HR] the punch-in page came first: skipped for this session")
        _ = await fetch(skip)
        guard let again = await fetch(Self.applyURL) else { return nil }
        if !again.contains("apply_leave_form") {
            appendAppLog("nb.log", "[HR] after Skip, still \(Self.pageTitle(again))")
        }
        return again
    }

    private func parse(_ page: String) {
        var seen = Set<String>()
        balances = Self.matches(#"<span class="leave_count">\s*([^<]*?)\s*</span>\s*<span class="leave_title">\s*([^<]*?)\s*</span>"#, in: page)
            .compactMap { m in
                let name = Self.decode(m[1])
                guard !name.isEmpty, seen.insert(name).inserted else { return nil }
                return Balance(name: name, days: Self.trimNumber(m[0]))
            }
        if let select = Self.firstMatch(#"<select[^>]*id="leave_type"[\s\S]*?</select>"#, in: page) {
            types = Self.matches(#"<option[^>]*value="(\d+)"[^>]*>([^<]+)</option>"#, in: select)
                .map { LeaveType(id: $0[0], name: Self.decode($0[1])) }
        }
        token = Self.formToken(in: page, formId: "apply_leave_form")
        updated = Date()
    }

    // MARK: Apply

    /// Sends the request to the manager, exactly as the Apply form on hr.gradii.ai does.
    func apply(type: LeaveType, from: Date, to: Date, day: DayType, secondHalf: Bool,
               reason: String) async -> (ok: Bool, message: String) {
        loading = true
        defer { loading = false }
        guard await signedInPage().map({ parse($0) }) != nil, let token else {
            return (false, String(localized: "leave.session-ended"))
        }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "dd-MM-yyyy"
        let end = day == .multiple ? max(from, to) : from
        var fields: [(String, String)] = [
            ("for_user_option", "me"),
            ("leave_type", type.id),
            ("day_type", day.rawValue),
            ("from", f.string(from: from)),
            ("to", f.string(from: end)),
            ("from_half_day_info", day == .half && secondHalf ? "second_half" : "first_half"),
            ("to_half_day_info", day == .half ? (secondHalf ? "second_half" : "first_half") : "second_half"),
            ("leave_reason", reason.trimmingCharacters(in: .whitespacesAndNewlines)),
            ("cmd", "leaves.submitleave"),
            ("tmpl", ""),
            ("refresh_page", "1"),
            ("save", "Save"),
            (token, "1"),
        ]
        if day == .half { fields.append(("is_halfday", "1")) }
        let url = URL(string: "index.php?option=com_hrm&cmd=leaves.submitleave", relativeTo: Self.base)!.absoluteURL
        guard let page = await post(url, fields) else {
            return (false, String(localized: "punch.failed"))
        }
        let (isError, text) = Self.systemMessage(in: page)
        parse(page)
        appendAppLog("nb.log", "[HR] leave request \(isError ? "refused" : "sent")")
        if isError { return (false, text ?? String(localized: "leave.apply-failed")) }
        return (true, text ?? String(localized: "leave.applied"))
    }

    // MARK: HTTP

    /// Signs in with the form of hr.gradii.ai's home page, as the browser does. Each step goes to
    /// nb.log (never the password), so a refusal says why.
    private func login(user: String, password: String) async -> Bool {
        loginMessage = nil
        guard let home = await fetch(Self.base) else {
            appendAppLog("nb.log", "[HR] sign-in: hr.gradii.ai did not answer")
            loginMessage = String(localized: "punch.failed")
            return false
        }
        guard let form = Self.firstMatch(#"<form[^>]*id="form-login"[\s\S]*?</form>"#, in: home),
              let action = Self.firstMatch(#"(?<=action=")[^"]+"#, in: form) else {
            // No login form: the session is still alive (hr.gradii.ai shows the dashboard).
            if let page = await fetch(Self.applyURL), page.contains("apply_leave_form") {
                appendAppLog("nb.log", "[HR] sign-in: already signed in")
                return true
            }
            appendAppLog("nb.log", "[HR] sign-in: no login form on the home page (\(Self.pageTitle(home)))")
            return false
        }
        var fields: [(String, String)] = Self.matches(#"<input type="hidden" name="([^"]+)" value="([^"]*)""#, in: form)
            .map { ($0[0], Self.decode($0[1])) }
        fields.append(("username", user))
        // The login page encrypts the password before sending it (AES-256-CBC with the key it
        // carries, a random IV in front, Base64) and says so with pwd_enc=1: do the same.
        var encrypted = false
        if let hexKey = Self.firstMatch(#"(?<=LOGIN_ENC_KEY\s{0,8}=\s{0,8}")[0-9a-fA-F]{64}"#, in: home),
           let sealed = Self.encryptPassword(password, hexKey: hexKey) {
            fields.append(("password", sealed))
            fields.append(("pwd_enc", "1"))
            encrypted = true
        } else {
            fields.append(("password", password))
        }
        guard let url = URL(string: Self.decode(action), relativeTo: Self.base)?.absoluteURL,
              let page = await post(url, fields) else {
            appendAppLog("nb.log", "[HR] sign-in: the form post failed")
            loginMessage = String(localized: "punch.failed")
            return false
        }
        let ok = !page.contains("id=\"form-login\"")
        let message = Self.systemMessage(in: page).1
        loginMessage = ok ? nil : message
        appendAppLog("nb.log", "[HR] sign-in \(ok ? "ok" : "refused"): fields \(fields.count), encrypted \(encrypted), "
                     + "landed on \(Self.pageTitle(page))\(message.map { ", message: \($0)" } ?? "")")
        return ok
    }

    private func fetch(_ url: URL) async -> String? {
        guard let (data, resp) = try? await session.data(from: url) else {
            appendAppLog("nb.log", "[HR] GET \(url.path) failed: no answer")
            return nil
        }
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            appendAppLog("nb.log", "[HR] GET \(url.path) answered \(status)")
            return nil
        }
        return String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
    }

    private func post(_ url: URL, _ fields: [(String, String)]) async -> String? {
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        // hr.gradii.ai only takes a form sent from its own pages (it checks the Referer).
        req.setValue(Self.base.absoluteString + "/", forHTTPHeaderField: "Referer")
        req.setValue(Self.base.absoluteString, forHTTPHeaderField: "Origin")
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        req.httpBody = fields
            .map { "\($0.0.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")=\($0.1.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }
            .joined(separator: "&").data(using: .utf8)
        guard let (data, resp) = try? await session.data(for: req) else {
            appendAppLog("nb.log", "[HR] POST \(url.path) failed: no answer")
            return nil
        }
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            appendAppLog("nb.log", "[HR] POST \(url.path) answered \(status)")
            return nil
        }
        return String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
    }

    /// What the login page's script sends: Base64(IV ‖ AES-256-CBC-PKCS7(password)).
    nonisolated static func encryptPassword(_ password: String, hexKey: String, iv fixedIV: [UInt8]? = nil) -> String? {
        var key = [UInt8]()
        var i = hexKey.startIndex
        while i < hexKey.endIndex {
            let j = hexKey.index(i, offsetBy: 2)
            guard let b = UInt8(hexKey[i..<j], radix: 16) else { return nil }
            key.append(b)
            i = j
        }
        guard key.count == kCCKeySizeAES256 else { return nil }
        var iv = fixedIV ?? [UInt8](repeating: 0, count: kCCBlockSizeAES128)
        if fixedIV == nil, SecRandomCopyBytes(kSecRandomDefault, iv.count, &iv) != errSecSuccess { return nil }
        let input = Array(password.utf8)
        var out = [UInt8](repeating: 0, count: input.count + kCCBlockSizeAES128)
        var written = 0
        let status = CCCrypt(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding),
                             key, key.count, iv, input, input.count, &out, out.count, &written)
        guard status == kCCSuccess else { return nil }
        return Data(iv + out.prefix(written)).base64EncodedString()
    }

    // MARK: Page parsing (nonisolated helpers, tested on their own)

    nonisolated static func formToken(in page: String, formId: String) -> String? {
        let form = firstMatch(#"<form[^>]*id="\#(formId)"[\s\S]*?</form>"#, in: page) ?? page
        return matches(#"<input type="hidden" name="([0-9a-f]{32})" value="1""#, in: form).last?.first
    }

    /// Joomla's message after a submit: (is it an error, its text).
    nonisolated static func systemMessage(in page: String) -> (Bool, String?) {
        guard let block = firstMatch(#"id="system-message"[\s\S]*?</(dl|div)>\s*</(dl|div)>"#, in: page)
                ?? firstMatch(#"id="system-message"[\s\S]{0,2000}"#, in: page) else { return (false, nil) }
        let isError = block.range(of: #"class="[^"]*(error|danger|warning)"#, options: .regularExpression) != nil
        let items = matches(#"<(li|p|div class="alert-message")[^>]*>([^<]+)<"#, in: block)
            .map { decode($0[1]) }.filter { !$0.isEmpty }
        return (isError, items.isEmpty ? nil : items.joined(separator: " "))
    }

    /// "Login - Gradii" / "Dashboard - Gradii": which page came back, for the log.
    nonisolated static func pageTitle(_ page: String) -> String {
        firstMatch(#"(?<=<title>)[^<]{0,80}"#, in: page).map { decode($0) } ?? "a page without title"
    }

    nonisolated static func trimNumber(_ s: String) -> String {
        guard let d = Double(s.trimmingCharacters(in: .whitespaces)) else { return s }
        return d == d.rounded() ? String(Int(d)) : String(format: "%.1f", d)
    }

    nonisolated static func decode(_ s: String) -> String {
        var t = s.replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#039;", with: "'")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&nbsp;", with: " ")
        t = t.trimmingCharacters(in: .whitespacesAndNewlines)
        return t
    }

    nonisolated static func firstMatch(_ pattern: String, in s: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
              let r = Range(m.range, in: s) else { return nil }
        return String(s[r])
    }

    /// Every match, as its capture groups.
    nonisolated static func matches(_ pattern: String, in s: String) -> [[String]] {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        return re.matches(in: s, range: NSRange(s.startIndex..., in: s)).map { m in
            (1..<m.numberOfRanges).map { i in
                Range(m.range(at: i), in: s).map { String(s[$0]) } ?? ""
            }
        }
    }
}
#endif
