#if !APPSTORE
import SwiftUI

/// Settings → General → Work tracking: what the company sees, shown to the employee first.
/// Only appears on Macs where the company setup turned tracking on.
struct WorkTrackingBox: View {
    @ObservedObject private var tracker = ActivityTracker.shared
    @ObservedObject private var clock = PunchClock.shared
    @State private var punchLine: String?

    private func hours(_ seconds: Int) -> String {
        let f = DateComponentsFormatter()
        f.allowedUnits = [.hour, .minute]
        f.unitsStyle = .abbreviated
        return f.string(from: TimeInterval(seconds)) ?? "0m"
    }

    private func top(_ items: [String: Int]) -> String {
        items.sorted { $0.value > $1.value }.prefix(5).map { "\($0.key) \(hours($0.value))" }.joined(separator: " · ")
    }

    var body: some View {
        GroupBox(String(localized: "work.title")) {
            VStack(alignment: .leading, spacing: 6) {
                Text("work.desc")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if PunchClock.isAvailable { punchRow }
                let t = tracker.today
                Text("\(String(localized: "work.active")): \(hours(t.activeSeconds))  ·  \(String(localized: "work.meetings")): \(hours(t.meetingSeconds))")
                    .font(.system(size: 12, weight: .medium))
                if !t.apps.isEmpty {
                    Text("\(String(localized: "work.top-apps")): \(top(t.apps))")
                        .font(.system(size: 11)).fixedSize(horizontal: false, vertical: true)
                }
                if !t.domains.isEmpty {
                    Text("\(String(localized: "work.top-sites")): \(top(t.domains))")
                        .font(.system(size: 11)).fixedSize(horizontal: false, vertical: true)
                }
                if let sent = tracker.lastUpload {
                    Text("\(String(localized: "work.sent")) \(sent.formatted(date: .omitted, time: .shortened))")
                        .font(.system(size: 11)).foregroundColor(.secondary)
                }
            }
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// hr.gradii.ai: today's punch and the one button that does the next one.
    private var punchRow: some View {
        let s = clock.status
        let isIn = s.punchedIn != nil && s.punchedOut == nil
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                if let out = s.punchedOut {
                    Text(String(format: String(localized: "punch.out-at"), PunchClock.time(out)))
                        .font(.system(size: 12, weight: .medium))
                } else if let t = s.punchedIn {
                    Text(String(format: String(localized: "punch.in-at"), PunchClock.time(t)) + (s.place.map { " · \($0)" } ?? ""))
                        .font(.system(size: 12, weight: .medium))
                } else {
                    Text("punch.not-yet").font(.system(size: 12, weight: .medium))
                }
                if let line = punchLine ?? clock.lastError {
                    Text(line).font(.system(size: 11)).foregroundColor(.secondary)
                }
            }
            Spacer()
            if s.punchedOut == nil {
                Button(String(localized: isIn ? "punch.out" : "punch.in")) {
                    Task { punchLine = await clock.punch(in: !isIn).message }
                }
                .disabled(clock.busy)
            }
        }
        .padding(.bottom, 4)
    }
}
#endif

#if !APPSTORE
/// Settings → General → Gradii HR: the employee's own hr.gradii.ai username and password.
/// They go to the Keychain only once hr.gradii.ai accepts them; Coco signs in again by itself
/// when the website's session ends.
struct GradiiHRAccountBox: View {
    @ObservedObject private var hr = GradiiHR.shared
    @State private var user = GradiiHR.username ?? ""
    @State private var password = ""
    @State private var message: String?

    var body: some View {
        GroupBox(String(localized: "leave.account-title")) {
            VStack(alignment: .leading, spacing: 8) {
                Text("leave.account-desc")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if GradiiHR.hasAccount {
                    HStack {
                        Label(String(format: String(localized: "leave.signed-in-as"), GradiiHR.username ?? ""),
                              systemImage: "checkmark.seal.fill")
                            .font(.system(size: 12, weight: .medium))
                        Spacer()
                        Button(String(localized: "leave.show")) { GradiiHR.shared.openCard() }
                        Button(String(localized: "leave.sign-out")) {
                            hr.signOut()
                            password = ""
                        }
                    }
                } else {
                    HStack(spacing: 8) {
                        TextField(String(localized: "leave.username"), text: $user)
                            .textFieldStyle(.roundedBorder)
                            .frame(maxWidth: 200)
                        SecureField(String(localized: "leave.password"), text: $password)
                            .textFieldStyle(.roundedBorder)
                            .frame(maxWidth: 200)
                            .onSubmit(signIn)
                        Button(String(localized: "leave.sign-in"), action: signIn)
                            .disabled(hr.loading || user.isEmpty || password.isEmpty)
                        if hr.loading { ProgressView().controlSize(.small) }
                    }
                }
                if let message {
                    Text(message).font(.system(size: 11)).foregroundColor(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .id(hr.updated)   // redraw once signed in or out
    }

    private func signIn() {
        guard !hr.loading, !user.isEmpty, !password.isEmpty else { return }
        Task {
            let ok = await hr.saveAccount(user: user, password: password)
            password = ""
            message = hr.error
            if ok && hr.error == nil { hr.openCard() }
        }
    }
}
#endif
