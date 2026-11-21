#if !APPSTORE
import SwiftUI

// MARK: - Gradii HR pill and card (notch overview)
//
// The pill tells the day at a glance ("In · 3h 20m", "Punch in", "Out · 8h 40m"); its card
// shows the punch with one button, and the leave balances with Apply leave. Everything comes
// from hr.gradii.ai (leaves, with the employee's own sign-in) and the punch clock.

enum GradiiHRPillInfo {
    static let pillId = "integration_gradiihr"

    /// The pill's short label, from the punch of the day.
    @MainActor static func label(at date: Date = Date()) -> String {
        let s = PunchClock.shared.status
        if let start = s.punchedIn {
            let worked = PunchClock.duration((s.punchedOut ?? date).timeIntervalSince(start))
            return (s.punchedOut == nil ? String(localized: "hr.pill.in") : String(localized: "hr.pill.out")) + " · " + worked
        }
        return String(localized: "punch.in")
    }
}

struct GradiiHRPill: View {
    let task: AgentTask
    @ObservedObject var state: AppState
    @Binding var swapping: Bool
    let onTap: () -> Void
    @ObservedObject private var clock = PunchClock.shared
    @State private var isHovered = false
    @Environment(\.islandViewActive) private var active

    var body: some View {
        // Once a minute, only while the notch shows it (0 % CPU folded).
        TimelineView(.periodic(from: .now, by: active ? 60 : 3600)) { timeline in
            let label = GradiiHRPillInfo.label(at: timeline.date)
            Button(action: onTap) {
                ZStack(alignment: .topTrailing) {
                    ZStack {
                        Capsule()
                            .fill(isHovered ? Color(hex: task.color).opacity(0.18) : Color(hex: "#0E0F11"))
                        Capsule()
                            .stroke(Color(hex: task.color).opacity(isHovered ? 0.55 : 0.14), lineWidth: 1)
                        HStack(spacing: 0) {
                            MiniBotCanvasView(task: task)
                                .frame(width: 22 / 0.6, height: 22 / 0.6)
                                .frame(width: 22, height: 22, alignment: .center)
                                .padding(.leading, 8)
                            Spacer()
                        }
                        Text(verbatim: label)
                            .font(.system(size: 10, weight: .semibold))
                            .monospacedDigit()
                            .foregroundColor(isHovered ? Color(hex: task.color).lighter(by: 0.3) : Color(hex: "#6B7079"))
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .padding(.leading, 30)
                            .padding(.trailing, 8)
                            .frame(maxWidth: .infinity, alignment: .center)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 28)
                    .shadow(color: Color(hex: task.color).opacity(isHovered ? 0.35 : 0), radius: 10, x: 0, y: 2)
                    if let badge = task.pillBadge {
                        PillBadgeView(badge: badge, taskColor: task.color)
                            .offset(x: 3, y: -3)
                    }
                }
            }
            .buttonStyle(.plain)
            .help(label)
            .scaleEffect(isHovered ? 1.04 : 1.0)
            .brightness(isHovered ? 0.06 : 0)
            .onHover { hovering in
                guard !swapping else { return }
                withAnimation(.spring(response: 0.2, dampingFraction: 0.7)) { isHovered = hovering }
            }
        }
    }
}

/// The focused card: today's punch and the leaves.
struct GradiiHRCardView: View {
    @ObservedObject private var clock = PunchClock.shared
    @ObservedObject private var hr = GradiiHR.shared
    @Environment(\.islandViewActive) private var active

    private var accent: Color {
        Color(hex: PillCatalog.definition(for: GradiiHRPillInfo.pillId)?.color ?? "#6366F1")
    }
    private static let text = Color(hex: "#F5F6F8")
    private static let gray = Color(hex: "#8E939C")

    var body: some View {
        TimelineView(.periodic(from: .now, by: active ? 60 : 3600)) { timeline in
            card(at: timeline.date)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.top, 4)
        .onAppear { if active { hr.refreshIfStale() } }
        .onChange(of: active) { _, on in if on { hr.refreshIfStale() } }
    }

    private func card(at date: Date) -> some View {
        let s = clock.status
        let isIn = s.punchedIn != nil && s.punchedOut == nil
        return VStack(alignment: .leading, spacing: 0) {
            // Header: Gradii HR · where you punched from
            HStack(spacing: 6) {
                Circle().fill(accent).frame(width: 7, height: 7)
                Text(verbatim: "Gradii HR")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(Self.text)
                Text(verbatim: punchLine(s))
                    .font(.system(size: 11))
                    .foregroundColor(Self.gray)
                    .lineLimit(1)
                Spacer(minLength: 2)
                if hr.loading { ProgressView().controlSize(.mini) }
            }
            .padding(.top, 6)
            .padding(.leading, 108)
            .padding(.trailing, 36)

            // Today: hours worked + the punch button
            HStack(alignment: .center, spacing: 8) {
                Text(verbatim: s.punchedIn.map { PunchClock.duration((s.punchedOut ?? date).timeIntervalSince($0)) }
                     ?? String(localized: "punch.not-yet"))
                    .font(.system(size: s.punchedIn == nil ? 15 : 18, weight: .semibold))
                    .monospacedDigit()
                    .foregroundColor(Self.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .layoutPriority(0)
                Spacer(minLength: 4)
                if PunchClock.isAvailable, s.punchedOut == nil {
                    smallButton(String(localized: isIn ? "punch.out" : "punch.in"), filled: true) {
                        PunchClock.shared.open(.manual)
                    }
                }
            }
            .padding(.top, 4)
            .padding(.leading, 108)
            .padding(.trailing, 12)

            // Leaves: one line ("Leaves 1 Personal · 6 Casual Internship") + Apply
            HStack(spacing: 8) {
                Group {
                    if GradiiHR.hasAccount {
                        Text(verbatim: leaveSummary)
                    } else {
                        Text(verbatim: String(localized: "hr.connect-hint"))
                    }
                }
                .font(.system(size: 11))
                .foregroundColor(Self.gray)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
                if GradiiHR.hasAccount {
                    smallButton(String(localized: "leave.send"), filled: false) { GradiiHR.shared.openCard(apply: true) }
                } else {
                    smallButton(String(localized: "leave.sign-in"), filled: false) {
                        NotificationCenter.default.post(name: .openFullSettings, object: "integrations")
                    }
                }
            }
            .padding(.top, 8)
            .padding(.leading, 108)
            .padding(.trailing, 12)
            .contentShape(Rectangle())
            .onTapGesture { if GradiiHR.hasAccount { GradiiHR.shared.openCard() } }
        }
    }

    /// "Leaves: 1 Personal · 6 Casual Internship": the balances you can take (not unpaid leave,
    /// not the empty ones), or why there are none yet.
    private var leaveSummary: String {
        if hr.balances.isEmpty { return hr.error ?? String(localized: "leave.loading") }
        let usable = hr.balances.filter { b in
            !b.name.lowercased().contains("without pay") && (Double(b.days) ?? 1) > 0
        }
        guard !usable.isEmpty else { return String(localized: "hr.no-balance") }
        return String(localized: "leave.title") + ": "
            + usable.map { "\($0.days) \(Self.short($0.name))" }.joined(separator: " · ")
    }

    private func punchLine(_ s: PunchClock.Status) -> String {
        if let out = s.punchedOut { return String(format: String(localized: "punch.out-at"), PunchClock.time(out)) }
        if let t = s.punchedIn {
            return String(format: String(localized: "punch.in-at"), PunchClock.time(t)) + (s.place.map { " · \($0)" } ?? "")
        }
        // Not punched in yet: the next holiday, when it is within two weeks.
        if let h = hr.upcomingHolidays.first, let d = h.date,
           d.timeIntervalSinceNow < 14 * 86400 {
            return "🎉 " + String(format: String(localized: "hr.next-holiday %@"),
                                 (LeaveCardView.untilText(d) ?? "") + " · " + h.name)
        }
        return ""
    }

    /// "Casual Leave" → "Casual", so three fit.
    static func short(_ name: String) -> String {
        let words = name.split(separator: " ").filter { $0.lowercased() != "leave" && $0.lowercased() != "leaves" }
        return words.isEmpty ? name : words.joined(separator: " ")
    }

    private func smallButton(_ title: String, filled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(verbatim: title)
                .font(.system(size: 10.5, weight: .semibold))
                .lineLimit(1)
                .fixedSize()
                .foregroundColor(filled ? .white : Self.text)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Capsule().fill(filled ? accent : Color.white.opacity(0.09)))
        }
        .buttonStyle(.plain)
    }
}
#endif
