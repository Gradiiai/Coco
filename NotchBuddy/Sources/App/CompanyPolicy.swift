#if !APPSTORE
import AppKit
import UserNotifications

// MARK: - Company policy (coco.gradii.ai → every laptop)
//
// The dashboard's Company policy: which pills are in the notch, whether Mochi speaks, work
// tracking and punch reminders, a minimum Coco version, and an announcement. Coco reads it at
// launch and every hour, with the employee's own code (the same as work tracking), and reports
// its version so the dashboard's Devices list shows who needs an update.

@MainActor
final class CompanyPolicy {
    static let shared = CompanyPolicy()

    struct Policy: Decodable {
        var pills: [String]
        var voice: Bool
        var tracking: Bool
        var punch_reminders: Bool
        var min_version: String
        var announcement: Announcement?
        struct Announcement: Decodable { var id: String; var text: String }
    }

    // UserDefaults (not secrets): what the last policy said.
    static let trackingKey = "policy.tracking"
    static let punchRemindersKey = "policy.punchReminders"
    private static let announcementKey = "policy.announcementShown"
    private static let versionWarnedKey = "policy.versionWarnedDay"

    /// Work tracking allowed by the company (default yes until a policy says otherwise).
    static var trackingAllowed: Bool { UserDefaults.standard.object(forKey: trackingKey) as? Bool ?? true }
    static var punchRemindersAllowed: Bool { UserDefaults.standard.object(forKey: punchRemindersKey) as? Bool ?? true }

    private var timer: Timer?

    static var endpoint: URL? {
        guard let raw = UserDefaults.standard.string(forKey: ActivityTracker.endpointKey),
              let ingest = URL(string: raw), ingest.scheme == "https" else { return nil }
        return ingest.deletingLastPathComponent().appendingPathComponent("policy.php")
    }

    static var osName: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "macOS \(v.majorVersion).\(v.minorVersion)"
    }

    func startIfEnabled() {
        guard ActivityTracker.isEnabled, Self.endpoint != nil, timer == nil else { return }
        Task { await fetch() }
        timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { _ in
            Task { @MainActor in await CompanyPolicy.shared.fetch() }
        }
        timer?.tolerance = 120
    }

    func fetch() async {
        guard let base = Self.endpoint,
              let token = KeychainStore.shared.get(ActivityTracker.tokenName), !token.isEmpty,
              var parts = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return }
        parts.queryItems = [
            URLQueryItem(name: "device", value: Host.current().localizedName ?? "Mac"),
            URLQueryItem(name: "os", value: Self.osName),
            URLQueryItem(name: "version", value: MacUpdater.currentVersion),
        ]
        guard let url = parts.url else { return }
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let p = try? JSONDecoder().decode(Policy.self, from: data) else {
            appendAppLog("nb.log", "[Policy] not read, kept the last one")
            return
        }
        apply(p)
    }

    func apply(_ p: Policy) {
        let d = UserDefaults.standard
        let known = Set(PillCatalog.available.map(\.id))
        let pills = Set(p.pills.filter { known.contains($0) })
        if !pills.isEmpty, pills != AppState.shared.activeIntegrations {
            AppState.shared.activeIntegrations = pills
        }
        VoiceSettings.speakEnabled = p.voice
        d.set(p.tracking, forKey: Self.trackingKey)
        d.set(p.punch_reminders, forKey: Self.punchRemindersKey)
        appendAppLog("nb.log", "[Policy] applied: \(pills.count) pills, voice \(p.voice), tracking \(p.tracking), reminders \(p.punch_reminders)")

        if let a = p.announcement, !a.text.isEmpty, d.string(forKey: Self.announcementKey) != a.id {
            d.set(a.id, forKey: Self.announcementKey)
            notify(id: "coco.announcement", title: "Gradii", body: a.text)
            NotificationCenter.default.post(name: .triggerEmote, object: BotEmote.surprised)
            if p.voice { VoiceSpeaker.shared.speak(a.text, locale: nil) }
        }
        let today = ActivityTracker.dayString(Date())
        if !p.min_version.isEmpty, MacUpdate.isNewer(p.min_version, than: MacUpdater.currentVersion),
           d.string(forKey: Self.versionWarnedKey) != today {
            d.set(today, forKey: Self.versionWarnedKey)
            notify(id: "coco.update", title: String(localized: "policy.update-title"),
                   body: String(format: String(localized: "policy.update-body"), p.min_version))
        }
    }

    private func notify(id: String, title: String, body: String) {
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
        }
    }
}
#endif
