#if !APPSTORE
import AppKit
import CoreGraphics

// MARK: - Work tracking (company installs only)
//
// Off unless the company setup turned it on (scripts/company-setup.sh, with the employees'
// consent). Every 15 s it notes, for today only:
//   • whether the Mac is in use (idle after 2 min without a key press or a click),
//   • the app in front,
//   • the website's domain when a browser is in front (github.com, never the full address),
//   • meeting time (Google Meet, Zoom, Teams, Webex in front).
// No screenshots, no keystrokes, no window titles, no page contents. The day is kept as
// JSON in ~/Library/Application Support/NotchBuddy/Activity/, shown to the employee in
// Settings → General → Work tracking, and sent to the company dashboard only when one is set.

struct DayActivity: Codable, Equatable {
    var day: String                       // "2026-11-19", the Mac's calendar
    var firstActive: Date?
    var lastActive: Date?
    var activeSeconds: Int = 0
    var idleSeconds: Int = 0
    var meetingSeconds: Int = 0
    var apps: [String: Int] = [:]         // app name → seconds in front while active
    var domains: [String: Int] = [:]      // website domain → seconds in front while active
}

@MainActor
final class ActivityTracker: ObservableObject {
    static let shared = ActivityTracker()

    static let enabledKey  = "monitoring.enabled"
    static let endpointKey = "monitoring.endpoint"     // https://…/api/ingest.php
    static let tokenName   = "monitoring-token"        // Keychain

    static var isEnabled: Bool { UserDefaults.standard.bool(forKey: enabledKey) }

    @Published private(set) var today: DayActivity
    @Published private(set) var lastUpload: Date?

    private let tick: TimeInterval = 15
    private let idleAfter: TimeInterval = 120
    private var timer: Timer?
    private var uploadTimer: Timer?

    private static let browsers: Set<String> = [
        "com.apple.Safari", "com.google.Chrome", "company.thebrowser.Browser",
        "org.mozilla.firefox", "com.microsoft.edgemac",
    ]
    private static let meetingApps: Set<String> = [
        "us.zoom.xos", "com.microsoft.teams", "com.microsoft.teams2", "Cisco-Systems.Spark", "com.cisco.webexmeetingsapp",
    ]

    private static var folder: URL { HookServer.supportDir.appendingPathComponent("Activity", isDirectory: true) }
    private static func file(_ day: String) -> URL { folder.appendingPathComponent("\(day).json") }

    nonisolated static func dayString(_ date: Date) -> String {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    private init() {
        let day = Self.dayString(Date())
        today = Self.load(day) ?? DayActivity(day: day)
    }

    func startIfEnabled() {
        guard Self.isEnabled, timer == nil else { return }
        appendAppLog("nb.log", "[Activity] work tracking on")
        timer = Timer.scheduledTimer(withTimeInterval: tick, repeats: true) { _ in
            Task { @MainActor in ActivityTracker.shared.sample() }
        }
        timer?.tolerance = 3
        uploadTimer = Timer.scheduledTimer(withTimeInterval: 15 * 60, repeats: true) { _ in
            Task { @MainActor in await ActivityTracker.shared.upload() }
        }
        Task { await upload() }
    }

    // MARK: Sampling

    private func sample() {
        let now = Date()
        let day = Self.dayString(now)
        if day != today.day {
            save()
            let finished = today
            today = DayActivity(day: day)
            Task { await upload(finished) }
        }
        let seconds = Int(tick)
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        guard idle < idleAfter else {
            today.idleSeconds += seconds
            if Int(now.timeIntervalSince1970) % 60 < seconds { save() }
            return
        }
        if today.firstActive == nil {
            today.firstActive = now
        }
        today.lastActive = now
        PunchClock.shared.activeTick()   // the notch card: good morning, lunch, time to go (a click punches)
        guard CompanyPolicy.trackingAllowed else { return }   // turned off by the company policy
        today.activeSeconds += seconds

        if let app = NSWorkspace.shared.frontmostApplication {
            let name = app.localizedName ?? app.bundleIdentifier ?? "?"
            today.apps[name, default: 0] += seconds
            let id = app.bundleIdentifier ?? ""
            var inMeeting = Self.meetingApps.contains(id)
            if Self.browsers.contains(id), let raw = WindowContextCapture.browserURL(for: app),
               let host = Self.domain(raw) {
                today.domains[host, default: 0] += seconds
                if Self.isMeeting(raw) { inMeeting = true }
            }
            if inMeeting { today.meetingSeconds += seconds }
        }
        if Int(now.timeIntervalSince1970) % 60 < seconds { save() }
    }

    /// "https://www.github.com/x/y?z" → "github.com". Nothing for local files or internal pages.
    nonisolated static func domain(_ raw: String) -> String? {
        guard let url = URL(string: raw), let scheme = url.scheme, scheme.hasPrefix("http"),
              var host = url.host?.lowercased(), !host.isEmpty else { return nil }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        return host
    }

    /// A Google Meet call (meet.google.com/abc-defg-hij), not the Meet home page.
    nonisolated static func isMeeting(_ raw: String) -> Bool {
        guard let url = URL(string: raw), url.host?.lowercased() == "meet.google.com" else { return false }
        return url.path.range(of: #"^/[a-z]{3}-[a-z]{4}-[a-z]{3}"#, options: .regularExpression) != nil
    }

    // MARK: Storage

    private func save() {
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.sortedKeys]
        if let data = try? enc.encode(today) { try? data.write(to: Self.file(today.day), options: .atomic) }
    }

    private static func load(_ day: String) -> DayActivity? {
        guard let data = try? Data(contentsOf: file(day)) else { return nil }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return try? dec.decode(DayActivity.self, from: data)
    }

    // MARK: Upload (company dashboard)

    /// Sends today (or a finished day) to the dashboard set by the company setup. Nothing is
    /// sent when no dashboard is set.
    func upload(_ day: DayActivity? = nil) async {
        save()
        guard let endpoint = UserDefaults.standard.string(forKey: Self.endpointKey),
              let url = URL(string: endpoint), url.scheme == "https",
              let token = KeychainStore.shared.get(Self.tokenName), !token.isEmpty,
              CompanyPolicy.trackingAllowed else { return }
        let record = day ?? today
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        guard let activity = try? JSONSerialization.jsonObject(with: enc.encode(record)) else { return }
        let body: [String: Any] = [
            "employee": resolveUserFirstName() ?? NSFullUserName(),
            "account": NSUserName(),
            "device": Host.current().localizedName ?? "Mac",
            "os": CompanyPolicy.osName,
            "version": MacUpdater.currentVersion,
            "activity": activity,
        ]
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        guard let (_, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200 else {
            appendAppLog("nb.log", "[Activity] upload failed, retried later")
            return
        }
        lastUpload = Date()
    }
}
#endif
