#if !APPSTORE
import SwiftUI

// MARK: - Notch card: good morning, lunch time, time to go (Gradii HR punch in / out)
//
// Mochi sits on the left (he winks, sends love at lunch, yawns in the evening, jumps for joy
// once the punch is in). On the right: the hello, today's bar towards 9 hours, and one button.

struct PunchCardView: View {
    @ObservedObject private var clock = PunchClock.shared

    private static let text = Color(hex: "#F1F2F4")
    private static let gray = Color(hex: "#8E939C")
    private static let green = Color(hex: "#34D399")

    var body: some View {
        ZStack {
            CardBackground(wash: wash)
            VStack(alignment: .leading, spacing: 7) {
                content
            }
            .padding(.leading, 116)
            .padding(.trailing, 16)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .animation(.spring(response: 0.35, dampingFraction: 0.85), value: clock.phase)
        }
    }

    private var wash: CardBackground<EmptyView>.Wash {
        switch clock.phase {
        case .done: return .green
        case .failed: return .red
        case .working: return .cyan
        case .ask:
            switch clock.moment {
            case .morning: return .amber
            case .lunch: return .pink
            case .evening: return .indigo
            case .manual: return .cyan
            }
        }
    }

    private var emoji: String {
        switch clock.moment {
        case .morning, .manual:
            let hour = Calendar.current.component(.hour, from: Date())
            return hour < 12 ? "☀️" : hour < 17 ? "👋" : "🌙"
        case .lunch: return "🍱"
        case .evening: return "🌙"
        }
    }

    @ViewBuilder private var content: some View {
        let s = clock.status
        let isIn = s.punchedIn != nil && s.punchedOut == nil
        switch clock.phase {
        case .working(let punchIn):
            title(clock.title(for: clock.moment) + " " + emoji)
            HStack(spacing: 7) {
                ProgressView().controlSize(.small)
                line(String(localized: punchIn ? "punch.working-in" : "punch.working-out"))
            }

        case .done(let punchIn, let message):
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundColor(Self.green)
                    .transition(.scale.combined(with: .opacity))
                Text(message)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(Self.text)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            line(String(localized: punchIn ? "punch.have-day" : "punch.bye"))
            if let start = s.punchedIn { dayBar(start: start, end: s.punchedOut, place: s.place) }

        case .failed(let message):
            title(message)
            line(String(localized: "punch.failed-hint"))
            HStack(spacing: 8) {
                PrimaryButton(verbatim: String(localized: "punch.try-again")) { clock.cardPunch() }
                SecondaryButton("OK") { clock.close() }
            }

        case .ask:
            title(clock.title(for: clock.moment) + " " + emoji)
            line(clock.body(for: clock.moment))
            if let start = s.punchedIn, clock.moment != .morning {
                dayBar(start: start, end: s.punchedOut, place: s.place)
            }
            HStack(spacing: 8) { buttons(isIn: isIn, done: s.punchedOut != nil) }
        }
    }

    @ViewBuilder private func buttons(isIn: Bool, done: Bool) -> some View {
        switch clock.moment {
        case .morning:
            PrimaryButton(verbatim: String(localized: "punch.in")) { clock.cardPunch() }
            SecondaryButton(verbatim: String(localized: "punch.later")) { clock.later() }
        case .lunch:
            PrimaryButton(verbatim: String(localized: "punch.lunch-ok")) { clock.close() }
        case .evening:
            PrimaryButton(verbatim: String(localized: "punch.out")) { clock.cardPunch() }
            SecondaryButton(verbatim: String(localized: "punch.not-yet-btn")) { clock.later() }
        case .manual:
            if !done {
                PrimaryButton(verbatim: String(localized: isIn ? "punch.out" : "punch.in")) { clock.cardPunch() }
            }
            SecondaryButton("OK") { clock.close() }
        }
    }

    /// Today towards 9 hours: in at, worked so far, Office or Remote.
    private func dayBar(start: Date, end: Date?, place: String?) -> some View {
        let worked = (end ?? Date()).timeIntervalSince(start)
        let fraction = max(0.03, min(1, worked / (9 * 3600)))
        return VStack(alignment: .leading, spacing: 3) {
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.08))
                    Capsule()
                        .fill(LinearGradient(colors: [Color(hex: "#60A5FA"), Self.green],
                                             startPoint: .leading, endPoint: .trailing))
                        .frame(width: g.size.width * fraction)
                }
            }
            .frame(height: 6)
            HStack(spacing: 6) {
                Text(String(format: String(localized: "punch.in-at"), PunchClock.time(start)))
                if let end { Text(verbatim: "→ " + PunchClock.time(end)) }
                Spacer(minLength: 4)
                Text(verbatim: PunchClock.duration(worked) + (place.map { "  ·  📍 \($0)" } ?? ""))
            }
            .font(.system(size: 10.5))
            .foregroundColor(Self.gray)
            .lineLimit(1)
        }
        .frame(maxWidth: 320)
    }

    private func title(_ s: String) -> some View {
        Text(s)
            .font(.system(size: 14, weight: .semibold))
            .foregroundColor(Self.text)
            .lineLimit(1)
    }

    private func line(_ s: String) -> some View {
        Text(s)
            .font(.system(size: 11))
            .foregroundColor(Self.gray)
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
    }
}
#endif
