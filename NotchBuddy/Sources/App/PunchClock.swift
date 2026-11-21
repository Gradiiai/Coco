#if !APPSTORE
import AppKit
import CoreLocation
import UserNotifications

// MARK: - Punch in / punch out (company installs only)
//
// The employee punches in and out of hr.gradii.ai from Coco: Settings → General → Work
// tracking, "Hey Coco, punch in", or the morning and evening reminders. Every punch needs a
// click or a spoken command: Coco never punches on its own.
//
// The punch goes to the company dashboard (the same address and the same per-employee code as
// work tracking), which records it and passes it on to uKnowva with the HR key it keeps on the
// server. No HR key is ever on the laptop.
//
// Location is read once, at the moment of the punch (never in between), when macOS allows it:
// the dashboard turns it into Office or Remote and keeps it with the punch.

@MainActor
final class PunchClock: NSObject, ObservableObject {
    static let shared = PunchClock()

    struct Status: Equatable {
        var punchedIn: Date?
        var punchedOut: Date?
        var place: String?
    }

    @Published private(set) var status = Status()
    @Published private(set) var busy = false
    @Published private(set) var lastError: String?

    /// Why the notch card is open: the morning hello, the lunch break, the end of the day,
    /// or opened by hand (menu bar, Dock).
    enum Moment: String { case morning, lunch, evening, manual }
    enum Phase: Equatable { case ask, working(punchIn: Bool), done(punchIn: Bool, line: String), failed(String) }
    @Published private(set) var moment: Moment = .manual
    @Published private(set) var phase: Phase = .ask

    /// Today's prompts per moment: how many were shown, and when the next one may come.
    private var prompts: [String: (count: Int, notBefore: Date)] = [:]

    private static let dayKey = "punch.day"
    private static let inKey = "punch.in"
    private static let outKey = "punch.out"
    private static let placeKey = "punch.place"
    private static let eveningAskedKey = "punch.eveningAsked"

    nonisolated static let categoryIn = "coco.punch.in"
    nonisolated static let categoryOut = "coco.punch.out"
    nonisolated static let actionPunch = "coco.punch.do"

    /// The dashboard's punch address, next to work tracking's ingest.php.
    static var endpoint: URL? {
        guard let raw = UserDefaults.standard.string(forKey: ActivityTracker.endpointKey),
              let ingest = URL(string: raw), ingest.scheme == "https" else { return nil }
        return ingest.deletingLastPathComponent().appendingPathComponent("punch.php")
    }

    static var isAvailable: Bool {
        guard ActivityTracker.isEnabled, endpoint != nil,
              let token = KeychainStore.shared.get(ActivityTracker.tokenName) else { return false }
        return !token.isEmpty
    }

    private override init() {
        super.init()
        loadToday()
    }

    // MARK: Start

    func startIfAvailable() {
        guard Self.isAvailable else { return }
        VoiceActionRunner.leaveHandler = { apply in
            GradiiHR.shared.openCard(apply: apply)
            return VoiceActionResult(outcome: .success, message: String(localized: "leave.title"))
        }
        VoiceActionRunner.punchHandler = { punchIn in
            let r = await PunchClock.shared.punch(in: punchIn)
            return VoiceActionResult(outcome: r.ok ? .success : .failure, message: r.message)
        }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let punch = UNNotificationAction(identifier: Self.actionPunch,
                                         title: String(localized: "punch.in"), options: [])
        let punchOut = UNNotificationAction(identifier: Self.actionPunch,
                                            title: String(localized: "punch.out"), options: [])
        center.setNotificationCategories([
            UNNotificationCategory(identifier: Self.categoryIn, actions: [punch], intentIdentifiers: []),
            UNNotificationCategory(identifier: Self.categoryOut, actions: [punchOut], intentIdentifiers: []),
        ])
        let dnc = DistributedNotificationCenter.default()
        dnc.addObserver(self, selector: #selector(screenLocked),
                        name: NSNotification.Name("com.apple.screenIsLocked"), object: nil)
        appendAppLog("nb.log", "[Punch] ready")
    }

    // MARK: Today

    private static func today() -> String { ActivityTracker.dayString(Date()) }

    private func loadToday() {
        let d = UserDefaults.standard
        guard d.string(forKey: Self.dayKey) == Self.today() else {
            status = Status()
            return
        }
        status = Status(punchedIn: d.object(forKey: Self.inKey) as? Date,
                        punchedOut: d.object(forKey: Self.outKey) as? Date,
                        place: d.string(forKey: Self.placeKey))
    }

    private func saveToday() {
        let d = UserDefaults.standard
        d.set(Self.today(), forKey: Self.dayKey)
        d.set(status.punchedIn, forKey: Self.inKey)
        d.set(status.punchedOut, forKey: Self.outKey)
        d.set(status.place, forKey: Self.placeKey)
    }

    var isPunchedIn: Bool {
        loadToday()
        return status.punchedIn != nil && status.punchedOut == nil
    }

    // MARK: Punch

    /// Punches in (`in: true`) or out. Returns the line Coco shows or says.
    @discardableResult
    func punch(in punchIn: Bool) async -> (ok: Bool, message: String) {
        loadToday()
        guard Self.isAvailable, let url = Self.endpoint,
              let token = KeychainStore.shared.get(ActivityTracker.tokenName) else {
            return (false, String(localized: "punch.not-set"))
        }
        if punchIn, let t = status.punchedIn, status.punchedOut == nil {
            return (true, String(format: String(localized: "punch.already-in"), Self.time(t)))
        }
        if !punchIn, status.punchedIn == nil {
            return (false, String(localized: "punch.not-in"))
        }
        busy = true
        defer { busy = false }

        let now = Date()
        let fix = await OneShotLocation.read(timeout: 8)
        var body: [String: Any] = [
            "type": punchIn ? "in" : "out",
            "time": ISO8601DateFormatter().string(from: now),
            "employee": resolveUserFirstName() ?? NSFullUserName(),
            "account": NSUserName(),
            "device": Host.current().localizedName ?? "Mac",
        ]
        if let fix {
            body["lat"] = fix.coordinate.latitude
            body["lon"] = fix.coordinate.longitude
            body["accuracy"] = Int(fix.horizontalAccuracy)
        }
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)

        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              json["ok"] as? Bool == true else {
            appendAppLog("nb.log", "[Punch] \(punchIn ? "in" : "out") failed")
            lastError = String(localized: "punch.failed")
            return (false, String(localized: "punch.failed"))
        }
        lastError = nil
        let place = json["place"] as? String
        if punchIn {
            status = Status(punchedIn: now, punchedOut: nil, place: place)
        } else {
            status.punchedOut = now
        }
        saveToday()
        appendAppLog("nb.log", "[Punch] \(punchIn ? "in" : "out") recorded")
        let fmt = String(localized: punchIn ? "punch.done-in" : "punch.done-out")
        var line = String(format: fmt, Self.time(now))
        if punchIn, let place, !place.isEmpty { line += " · \(place)" }
        if !punchIn, let start = status.punchedIn {
            line += " · " + Self.duration(now.timeIntervalSince(start))
        }
        // Saved on the dashboard, but uKnowva didn't take it (not linked yet, or it refused).
        if let hr = json["hr"] as? String, hr != "sent" {
            line += ". " + String(localized: "punch.hr-pending")
        }
        return (true, line)
    }

    static func time(_ d: Date) -> String { d.formatted(date: .omitted, time: .shortened) }

    static func duration(_ seconds: TimeInterval) -> String {
        let f = DateComponentsFormatter()
        f.allowedUnits = [.hour, .minute]
        f.unitsStyle = .abbreviated
        return f.string(from: seconds) ?? ""
    }

    // MARK: Notch card (a click still does the punch)

    /// Called by work tracking every active sample (about every 15 s while the employee uses the
    /// Mac, never while idle or away): opens the card when it is time to punch in, eat or go home.
    func activeTick() {
        guard Self.isAvailable, CompanyPolicy.punchRemindersAllowed else { return }
        loadToday()
        let now = Date()
        let cal = Calendar.current
        let minutes = cal.component(.hour, from: now) * 60 + cal.component(.minute, from: now)
        let sunday = cal.component(.weekday, from: now) == 1
        let worked = status.punchedIn.map { now.timeIntervalSince($0) } ?? 0
        let isIn = status.punchedIn != nil && status.punchedOut == nil

        if status.punchedIn == nil, !sunday, (5 * 60..<15 * 60).contains(minutes) {
            prompt(.morning, max: 4, every: 20 * 60)
        } else if isIn, (13 * 60..<14 * 60 + 30).contains(minutes), worked > 2 * 3600 {
            prompt(.lunch, max: 1, every: 0)
        } else if isIn, minutes >= 18 * 60 || worked >= 9 * 3600 {
            prompt(.evening, max: 3, every: 30 * 60)
        }
    }

    private func key(_ m: Moment) -> String { Self.today() + "." + m.rawValue }

    /// Shows the card for this moment unless it was shown `max` times today or snoozed.
    private func prompt(_ m: Moment, max: Int, every: TimeInterval) {
        let k = key(m)
        let p = prompts[k] ?? (0, .distantPast)
        guard p.count < max, Date() >= p.notBefore, !notchBusy else { return }
        prompts[k] = (p.count + 1, Date().addingTimeInterval(every))
        open(m)
    }

    /// Something else is in the notch (an approval, a question, the greeting, a card open).
    private var notchBusy: Bool {
        let s = AppState.shared
        return s.pendingApproval != nil || s.pendingQuestion != nil || s.voiceActive
            || s.view == .greeting || s.mode == .expanded
    }

    /// Opens the punch card in the notch, Mochi says hello.
    func open(_ m: Moment) {
        loadToday()
        moment = m
        phase = .ask
        NotificationCenter.default.post(name: .hookExpand, object: IslandView.punch)
        let emote: BotEmote = m == .lunch ? .love : m == .evening ? .yawn : .wink
        NotificationCenter.default.post(name: .triggerEmote, object: emote)
        SoundEngine.shared.play(m == .evening ? "yawn" : "greet")
        guard m != .manual else { return }
        let spoken = [title(for: m), body(for: m)].joined(separator: " ")
        VoiceSpeaker.shared.speak(spoken.replacingOccurrences(of: "Gradii HR", with: "Gradii H R"), locale: nil)
    }

    /// Menu bar and Dock: the card, from anywhere.
    func openFromMenu() { open(.manual) }

    /// The card's main button: punch in or out, then a check mark and Mochi happy.
    func cardPunch() {
        loadToday()
        let punchIn = !(status.punchedIn != nil && status.punchedOut == nil)
        phase = .working(punchIn: punchIn)
        Task {
            let r = await punch(in: punchIn)
            if r.ok {
                phase = .done(punchIn: punchIn, line: r.message)
                NotificationCenter.default.post(name: .triggerEmote, object: punchIn ? BotEmote.happy : BotEmote.proud)
                SoundEngine.shared.play(punchIn ? "approve" : "proud")
                DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
                    if case .done = PunchClock.shared.phase, AppState.shared.view == .punch {
                        PunchClock.shared.close()
                    }
                }
            } else {
                phase = .failed(r.message)
                NotificationCenter.default.post(name: .triggerEmote, object: BotEmote.annoyed)
            }
        }
    }

    /// "Later" / "Not yet": the card comes back in 30 minutes.
    func later() {
        prompts[key(moment)] = ((prompts[key(moment)]?.count ?? 1), Date().addingTimeInterval(30 * 60))
        close()
    }

    func close() {
        phase = .ask
        NotificationCenter.default.post(name: .islandCollapse, object: nil)
    }

    // Texts shared by the card and by Mochi's voice.

    func title(for m: Moment) -> String {
        let name = resolveUserFirstName() ?? ""
        func hello(_ k: String.LocalizationValue) -> String {
            String(format: String(localized: k), name).trimmingCharacters(in: .whitespaces)
        }
        switch m {
        case .morning, .manual:
            let hour = Calendar.current.component(.hour, from: Date())
            return hour < 12 ? hello("punch.morning-title") : hour < 17 ? hello("punch.hello-afternoon") : hello("punch.hello-evening")
        case .lunch: return String(localized: "punch.lunch-title")
        case .evening: return String(localized: "punch.evening-title")
        }
    }

    func body(for m: Moment) -> String {
        let worked = status.punchedIn.map { Self.duration((status.punchedOut ?? Date()).timeIntervalSince($0)) } ?? ""
        switch m {
        case .morning: return String(localized: "punch.morning-body")
        case .lunch: return String(format: String(localized: "punch.lunch-body"), worked)
        case .evening: return String(format: String(localized: "punch.evening-body"), worked)
        case .manual:
            if status.punchedOut != nil { return String(format: String(localized: "punch.day-done"), worked) }
            if status.punchedIn != nil { return String(format: String(localized: "punch.so-far"), worked) }
            return String(localized: "punch.morning-body")
        }
    }

    // MARK: Reminders while the screen is locked (a click still does the punch)

    @objc private func screenLocked() {
        Task { @MainActor in self.eveningCheck() }
    }

    private func eveningCheck() {
        loadToday()
        let d = UserDefaults.standard
        let day = Self.today()
        let hour = Calendar.current.component(.hour, from: Date())
        guard let start = status.punchedIn, status.punchedOut == nil, hour >= 17,
              d.string(forKey: Self.eveningAskedKey) != day else { return }
        d.set(day, forKey: Self.eveningAskedKey)
        notify(category: Self.categoryOut,
               title: String(localized: "punch.evening-title"),
               body: String(format: String(localized: "punch.evening-body"),
                            Self.duration(Date().timeIntervalSince(start))))
    }

    private func notify(category: String, title: String, body: String) {
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.categoryIdentifier = category
            content.sound = .default
            center.add(UNNotificationRequest(identifier: category, content: content, trigger: nil))
        }
    }
}

extension PunchClock: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    /// A click on the reminder or on its Punch button punches; dismissing it does nothing.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse) async {
        let action = response.actionIdentifier
        let category = response.notification.request.content.categoryIdentifier
        // Only the punch reminders punch (an announcement or an update notice never does).
        guard category == PunchClock.categoryIn || category == PunchClock.categoryOut,
              action == PunchClock.actionPunch || action == UNNotificationDefaultActionIdentifier else { return }
        let punchIn = category == PunchClock.categoryIn
        await MainActor.run {
            Task { @MainActor in
                let result = await PunchClock.shared.punch(in: punchIn)
                let content = UNMutableNotificationContent()
                content.title = "Coco"
                content.body = result.message
                try? await UNUserNotificationCenter.current().add(
                    UNNotificationRequest(identifier: "coco.punch.result", content: content, trigger: nil))
            }
        }
    }
}

// MARK: - One location reading

/// Reads the Mac's location once (Wi-Fi based, about 100 m), or nothing when macOS doesn't allow
/// it or it takes longer than `timeout`. The punch goes ahead either way.
@MainActor
final class OneShotLocation: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var continuation: CheckedContinuation<CLLocation?, Never>?
    private static var current: OneShotLocation?

    static func read(timeout: TimeInterval) async -> CLLocation? {
        let reader = OneShotLocation()
        current = reader
        defer { current = nil }
        return await reader.start(timeout: timeout)
    }

    private func start(timeout: TimeInterval) async -> CLLocation? {
        await withCheckedContinuation { cont in
            continuation = cont
            manager.delegate = self
            manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
            switch manager.authorizationStatus {
            case .denied, .restricted:
                finish(nil); return
            case .notDetermined:
                manager.requestWhenInUseAuthorization()
            default:
                manager.requestLocation()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { [weak self] in self?.finish(nil) }
        }
    }

    private func finish(_ location: CLLocation?) {
        guard let c = continuation else { return }
        continuation = nil
        manager.stopUpdatingLocation()
        c.resume(returning: location)
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            switch self.manager.authorizationStatus {
            case .authorizedAlways, .authorized: self.manager.requestLocation()
            case .denied, .restricted: self.finish(nil)
            default: break
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let last = locations.last
        Task { @MainActor in self.finish(last) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in self.finish(nil) }
    }
}
#endif
