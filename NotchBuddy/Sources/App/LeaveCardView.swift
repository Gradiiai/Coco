#if !APPSTORE
import SwiftUI

// MARK: - Opening the card

extension GradiiHR {
    enum Page: Equatable { case balances, apply, result(ok: Bool, message: String) }

    /// Menu bar, Dock or "Hey Coco, leave balance": the card, with fresh balances.
    func openCard(apply: Bool = false) {
        LeaveCardModel.shared.page = apply ? .apply : .balances
        NotificationCenter.default.post(name: .hookExpand, object: IslandView.leave)
        NotificationCenter.default.post(name: .triggerEmote, object: BotEmote.happy)
        SoundEngine.shared.play("open")
        Task { await refresh() }
    }
}

/// The card's own state (what page, the form), kept apart from the HR client.
@MainActor
final class LeaveCardModel: ObservableObject {
    static let shared = LeaveCardModel()
    @Published var page: GradiiHR.Page = .balances
    enum Tab: String, CaseIterable { case punch, balance, requests, holidays }
    @Published var tab: Tab = .balance
    /// The request whose Cancel was clicked once (a second click on Confirm cancels it).
    @Published var confirmingCancel: String?
    @Published var typeId: String = ""
    @Published var day: GradiiHR.DayType = .full
    @Published var secondHalf = false
    @Published var from = Calendar.current.startOfDay(for: Date())
    @Published var to = Calendar.current.startOfDay(for: Date())
    @Published var reason = ""

    func resetForm() {
        day = .full
        secondHalf = false
        from = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: Date())) ?? Date()
        to = from
        reason = ""
    }
}

// MARK: - Notch card

struct LeaveCardView: View {
    @ObservedObject private var hr = GradiiHR.shared
    @ObservedObject private var m = LeaveCardModel.shared
    @ObservedObject private var clock = PunchClock.shared
    /// What the last punch from the Punch tab said ("Punched in at 9:32 · Office").
    @State private var punchLine: String?

    private static let text = Color(hex: "#F1F2F4")
    private static let gray = Color(hex: "#8E939C")
    private static let blue = Color(hex: "#93C5FD")

    var body: some View {
        ZStack {
            CardBackground(wash: wash)
            VStack(alignment: .leading, spacing: 8) {
                switch m.page {
                case .balances: balancesPage
                case .apply: applyPage
                case .result(let ok, let message): resultPage(ok: ok, message: message)
                }
            }
            .padding(.leading, 116)
            .padding(.trailing, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .animation(.spring(response: 0.35, dampingFraction: 0.85), value: m.page)
        }
    }

    private var wash: CardBackground<EmptyView>.Wash {
        switch m.page {
        case .balances: return .cyan
        case .apply: return .indigo
        case .result(let ok, _): return ok ? .green : .red
        }
    }

    // MARK: Balances

    @ViewBuilder private var balancesPage: some View {
        HStack(spacing: 8) {
            header(m.tab == .punch ? "Gradii HR ⏱" : String(localized: "leave.title") + " 🌴")
            if GradiiHR.hasAccount || PunchClock.isAvailable { tabs }
        }
        if m.tab == .punch {
            punchTab
        } else if !GradiiHR.hasAccount {
            line(String(localized: "leave.no-account"))
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                PrimaryButton(verbatim: String(localized: "leave.open-settings")) {
                    NotificationCenter.default.post(name: .openFullSettings, object: "integrations")
                }
                SecondaryButton("OK") { close() }
            }
        } else {
            if hr.balances.isEmpty {
                if hr.loading {
                    HStack(spacing: 7) { ProgressView().controlSize(.small); line(String(localized: "leave.loading")) }
                } else {
                    line(hr.error ?? String(localized: "leave.none"))
                    if hr.error != nil {
                        PrimaryButton(verbatim: String(localized: "leave.open-settings")) {
                            NotificationCenter.default.post(name: .openFullSettings, object: "integrations")
                        }
                    }
                }
            } else {
                switch m.tab {
                case .balance:
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .topLeading), count: 3),
                              alignment: .leading, spacing: 8) {
                        ForEach(hr.balances.prefix(9)) { b in balanceChip(b) }
                    }
                case .requests: requestsList
                case .holidays: holidaysList
                case .punch: EmptyView()   // drawn by punchTab above
                }
            }
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                PrimaryButton(verbatim: String(localized: "leave.apply")) {
                    m.resetForm()
                    if m.typeId.isEmpty || !hr.types.contains(where: { $0.id == m.typeId }) {
                        m.typeId = hr.types.first?.id ?? ""
                    }
                    m.page = .apply
                }
                .disabled(hr.types.isEmpty)
                SecondaryButton(verbatim: String(localized: "leave.refresh")) { Task { await hr.refresh() } }
                SecondaryButton("OK") { close() }
            }
        }
    }

    // MARK: Punch (in and out whenever you need, each one a click)

    @ViewBuilder private var punchTab: some View {
        if !PunchClock.isAvailable {
            line(String(localized: "punch.not-set"))
            Spacer(minLength: 0)
            HStack(spacing: 8) { SecondaryButton("OK") { close() } }
        } else {
            // Once a minute while it shows: the hours worked move on.
            TimelineView(.periodic(from: .now, by: 60)) { tl in punchStatus(at: tl.date) }
            Spacer(minLength: 0)
            let s = clock.status
            let isIn = s.punchedIn != nil && s.punchedOut == nil
            HStack(spacing: 8) {
                PrimaryButton(verbatim: clock.busy ? String(localized: "leave.sending")
                              : String(localized: isIn ? "punch.out" : "punch.in")) { punch(in: !isIn) }
                    .disabled(clock.busy)
                SecondaryButton("OK") { close() }
            }
        }
    }

    private func punchStatus(at date: Date) -> some View {
        let s = clock.status
        let worked = s.punchedIn.map { (s.punchedOut ?? date).timeIntervalSince($0) }
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(verbatim: worked.map { PunchClock.duration($0) } ?? String(localized: "punch.not-yet"))
                    .font(.system(size: worked == nil ? 15 : 22, weight: .bold))
                    .monospacedDigit()
                    .foregroundColor(Self.text)
                    .lineLimit(1)
                if let line = punchStateLine(s) {
                    Text(verbatim: line)
                        .font(.system(size: 11))
                        .foregroundColor(Self.gray)
                        .lineLimit(1)
                }
            }
            if let worked {
                // Today towards 9 hours.
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.08))
                        Capsule()
                            .fill(LinearGradient(colors: [Color(hex: "#60A5FA"), Color(hex: "#34D399")],
                                                 startPoint: .leading, endPoint: .trailing))
                            .frame(width: g.size.width * max(0.03, min(1, worked / (9 * 3600))))
                    }
                }
                .frame(height: 6)
                .frame(maxWidth: 420)
            }
            if let msg = punchLine ?? clock.lastError { line(msg) }
        }
    }

    /// "Punched in at 9:32 · Office" or "Punched out at 18:05".
    private func punchStateLine(_ s: PunchClock.Status) -> String? {
        if let out = s.punchedOut {
            return String(format: String(localized: "punch.out-at"), PunchClock.time(out))
        }
        if let t = s.punchedIn {
            return String(format: String(localized: "punch.in-at"), PunchClock.time(t)) + (s.place.map { " · \($0)" } ?? "")
        }
        return nil
    }

    /// One click, one punch: in, or out, as many times as the day needs.
    private func punch(in punchIn: Bool) {
        punchLine = nil
        Task {
            let r = await clock.punch(in: punchIn)
            punchLine = r.message
            NotificationCenter.default.post(name: .triggerEmote,
                                            object: r.ok ? (punchIn ? BotEmote.happy : BotEmote.proud) : BotEmote.annoyed)
            SoundEngine.shared.play(r.ok ? (punchIn ? "approve" : "proud") : "error")
        }
    }

    // MARK: Tabs

    private var tabs: some View {
        HStack(spacing: 4) {
            ForEach(LeaveCardModel.Tab.allCases, id: \.self) { t in
                let on = m.tab == t
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) { m.tab = t; m.confirmingCancel = nil }
                } label: {
                    Text(verbatim: tabTitle(t))
                        .font(.system(size: 10.5, weight: on ? .semibold : .medium))
                        .foregroundColor(on ? .white : Self.gray)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(on ? Color.white.opacity(0.16) : Color.clear))
                        .fixedSize()
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(Capsule().fill(Color.white.opacity(0.05)))
    }

    private func tabTitle(_ t: LeaveCardModel.Tab) -> String {
        switch t {
        case .punch: return String(localized: "hr.tab.punch")
        case .balance: return String(localized: "hr.tab.balance")
        case .requests:
            let pending = hr.requests.filter(\.isPending).count
            return String(localized: "hr.tab.requests") + (pending > 0 ? " \(pending)" : "")
        case .holidays: return String(localized: "hr.tab.holidays")
        }
    }

    // MARK: My requests

    @ViewBuilder private var requestsList: some View {
        if hr.requests.isEmpty {
            line(String(localized: "hr.requests.none"))
        } else {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 5) {
                    ForEach(hr.requests.prefix(12)) { r in requestRow(r) }
                }
            }
            .frame(maxHeight: 112)
        }
    }

    private func requestRow(_ r: GradiiHR.LeaveRequest) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: r.type)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(Self.text)
                    .lineLimit(1)
                Text(verbatim: Self.range(r))
                    .font(.system(size: 10))
                    .foregroundColor(Self.gray)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            statusChip(r.status)
            if r.cancelId != nil {
                if m.confirmingCancel == r.id {
                    Button {
                        Task {
                            let res = await hr.cancel(r)
                            m.confirmingCancel = nil
                            m.page = .result(ok: res.ok, message: res.message)
                        }
                    } label: {
                        Text(verbatim: String(localized: "hr.cancel.confirm"))
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(Capsule().fill(Color(hex: "#F4505E")))
                    }
                    .buttonStyle(.plain)
                    .disabled(hr.loading)
                } else {
                    Button { m.confirmingCancel = r.id } label: {
                        Text(verbatim: String(localized: "hr.cancel"))
                            .font(.system(size: 10, weight: .medium))
                            .foregroundColor(Self.text)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(Capsule().fill(Color.white.opacity(0.09)))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.05)))
    }

    /// "Mon 24 Nov" or "Mon 24 → Wed 26 Nov · 3 days", with the half when there is one.
    static func range(_ r: GradiiHR.LeaveRequest) -> String {
        let from = GradiiHR.parseDate(r.from), to = GradiiHR.parseDate(r.to)
        let f = Date.FormatStyle().weekday(.abbreviated).day().month(.abbreviated)
        var s: String
        if let from, let to, !Calendar.current.isDate(from, inSameDayAs: to) {
            s = from.formatted(f) + " → " + to.formatted(f)
        } else {
            s = from.map { $0.formatted(f) } ?? r.from
        }
        if r.from.hasPrefix("2nd Half") || r.duration == "0.5" {
            s += " · " + String(localized: "leave.day.half")
        }
        if let d = Double(r.duration), d > 1 { s += " · " + String(format: String(localized: "hr.days %@"), r.duration) }
        return s
    }

    private func statusChip(_ status: String) -> some View {
        let color: Color
        let label: String
        switch status {
        case let s where s.hasPrefix("APPROVED"): color = Color(hex: "#34D399"); label = String(localized: "hr.status.approved")
        case let s where s.hasPrefix("PENDING"): color = Color(hex: "#F5A524"); label = String(localized: "hr.status.pending")
        case let s where s.hasPrefix("REJECT"): color = Color(hex: "#F4505E"); label = String(localized: "hr.status.rejected")
        case let s where s.hasPrefix("CANCEL"): color = Self.gray; label = String(localized: "hr.status.cancelled")
        default: color = Self.gray; label = status.capitalized
        }
        return Text(verbatim: label)
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundColor(color)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(0.14)))
            .fixedSize()
    }

    // MARK: Holidays

    @ViewBuilder private var holidaysList: some View {
        let list = hr.upcomingHolidays
        if list.isEmpty {
            line(String(localized: "hr.holidays.none"))
        } else {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 5) {
                    ForEach(list.prefix(10)) { h in holidayRow(h) }
                }
            }
            .frame(maxHeight: 112)
        }
    }

    private func holidayRow(_ h: GradiiHR.Holiday) -> some View {
        let d = h.date ?? Date()
        return HStack(spacing: 10) {
            VStack(spacing: 0) {
                Text(verbatim: d.formatted(.dateTime.day()))
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(Self.text)
                Text(verbatim: d.formatted(.dateTime.month(.abbreviated)).uppercased())
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundColor(Color(hex: "#93C5FD"))
            }
            .frame(width: 34, height: 32)
            .background(RoundedRectangle(cornerRadius: 7).fill(Color(hex: "#3B82F6").opacity(0.16)))
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: h.name)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(Self.text)
                    .lineLimit(1)
                Text(verbatim: [d.formatted(.dateTime.weekday(.wide)), Self.untilText(d), Self.longWeekend(d)]
                    .compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 10))
                    .foregroundColor(Self.gray)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            if h.optional {
                Text(verbatim: String(localized: "hr.optional"))
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundColor(Self.gray)
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(Capsule().fill(Color.white.opacity(0.08)))
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.05)))
    }

    /// "Tomorrow", "In 5 days".
    static func untilText(_ d: Date) -> String? {
        let days = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: Date()),
                                                   to: Calendar.current.startOfDay(for: d)).day ?? 0
        if days == 0 { return String(localized: "leave.today") }
        if days == 1 { return String(localized: "leave.tomorrow") }
        return String(format: String(localized: "hr.in-days %lld"), Int64(days))
    }

    /// Friday or Monday: a long weekend. Thursday or Tuesday: one day off makes four.
    static func longWeekend(_ d: Date) -> String? {
        switch Calendar.current.component(.weekday, from: d) {
        case 6, 2: return String(localized: "hr.long-weekend")
        case 5: return String(localized: "hr.bridge-friday")
        case 3: return String(localized: "hr.bridge-monday")
        default: return nil
        }
    }

    private func balanceChip(_ b: GradiiHR.Balance) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(verbatim: b.days)
                .font(.system(size: 18, weight: .bold))
                .foregroundColor(Self.text)
            Text(verbatim: b.name)
                .font(.system(size: 9.5))
                .foregroundColor(Self.gray)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 9).fill(Color.white.opacity(0.06)))
    }

    // MARK: Apply

    @ViewBuilder private var applyPage: some View {
        header(String(localized: "leave.apply") + " ✈️")
        HStack(spacing: 8) {
            Picker("", selection: $m.typeId) {
                ForEach(hr.types) { t in Text(verbatim: t.name + balanceSuffix(t)).tag(t.id) }
            }
            .labelsHidden()
            .frame(maxWidth: 200)
            Picker("", selection: $m.day) {
                Text("leave.day.full").tag(GradiiHR.DayType.full)
                Text("leave.day.half").tag(GradiiHR.DayType.half)
                Text("leave.day.multiple").tag(GradiiHR.DayType.multiple)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 220)
        }
        HStack(spacing: 8) {
            quickDay("leave.today", offset: 0)
            quickDay("leave.tomorrow", offset: 1)
            DatePicker("", selection: $m.from, displayedComponents: .date)
                .labelsHidden()
                .datePickerStyle(.compact)
            if m.day == .multiple {
                Text(verbatim: "→").foregroundColor(Self.gray)
                DatePicker("", selection: $m.to, in: m.from..., displayedComponents: .date)
                    .labelsHidden()
                    .datePickerStyle(.compact)
            }
            if m.day == .half {
                Picker("", selection: $m.secondHalf) {
                    Text("leave.first-half").tag(false)
                    Text("leave.second-half").tag(true)
                }
                .labelsHidden()
                .frame(maxWidth: 130)
            }
        }
        TextField(String(localized: "leave.reason"), text: $m.reason)
            .textFieldStyle(.roundedBorder)
            .font(.system(size: 12))
            .frame(maxWidth: 440)
        Spacer(minLength: 0)
        HStack(spacing: 8) {
            PrimaryButton(verbatim: hr.loading ? String(localized: "leave.sending") : String(localized: "leave.send")) { send() }
                .disabled(hr.loading || m.typeId.isEmpty || m.reason.trimmingCharacters(in: .whitespaces).isEmpty)
            SecondaryButton(verbatim: String(localized: "leave.back")) { m.page = .balances }
            Text(verbatim: summary)
                .font(.system(size: 10.5))
                .foregroundColor(Self.gray)
                .lineLimit(1)
        }
    }

    private func quickDay(_ key: String.LocalizationValue, offset: Int) -> some View {
        let day = Calendar.current.date(byAdding: .day, value: offset, to: Calendar.current.startOfDay(for: Date())) ?? Date()
        let on = Calendar.current.isDate(m.from, inSameDayAs: day)
        return Button {
            m.from = day
            if m.to < day { m.to = day }
        } label: {
            Text(String(localized: key))
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(on ? .white : Self.text)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Capsule().fill(on ? Color(hex: "#3B82F6") : Color.white.opacity(0.08)))
        }
        .buttonStyle(.plain)
    }

    private func balanceSuffix(_ t: GradiiHR.LeaveType) -> String {
        guard let b = hr.balances.first(where: { $0.name.caseInsensitiveCompare(t.name) == .orderedSame }) else { return "" }
        return "  (\(b.days))"
    }

    /// "Casual Leave · Fri 21 Nov · Full day": what Apply sends.
    private var summary: String {
        let type = hr.types.first(where: { $0.id == m.typeId })?.name ?? ""
        let f = Date.FormatStyle().weekday(.abbreviated).day().month(.abbreviated)
        var dates = m.from.formatted(f)
        if m.day == .multiple, m.to > m.from { dates += " → " + m.to.formatted(f) }
        let kind: String
        switch m.day {
        case .full: kind = String(localized: "leave.day.full")
        case .half: kind = String(localized: m.secondHalf ? "leave.second-half" : "leave.first-half")
        case .multiple: kind = String(localized: "leave.day.multiple")
        }
        return [type, dates, kind].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func send() {
        guard let type = hr.types.first(where: { $0.id == m.typeId }) else { return }
        Task {
            let r = await hr.apply(type: type, from: m.from, to: m.to, day: m.day,
                                   secondHalf: m.secondHalf, reason: m.reason)
            m.page = .result(ok: r.ok, message: r.message)
            NotificationCenter.default.post(name: .triggerEmote, object: r.ok ? BotEmote.love : BotEmote.annoyed)
            SoundEngine.shared.play(r.ok ? "approve" : "error")
        }
    }

    // MARK: Result

    @ViewBuilder private func resultPage(ok: Bool, message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: 20, weight: .semibold))
                .foregroundColor(ok ? Color(hex: "#34D399") : Color(hex: "#F4505E"))
            Text(verbatim: message)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(Self.text)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
        }
        line(String(localized: ok ? "leave.sent-hint" : "leave.failed-hint"))
        Spacer(minLength: 0)
        HStack(spacing: 8) {
            if ok {
                PrimaryButton(verbatim: String(localized: "leave.see-balance")) { m.page = .balances }
            } else {
                PrimaryButton(verbatim: String(localized: "leave.back")) { m.page = .apply }
            }
            SecondaryButton("OK") { close() }
        }
    }

    // MARK: Bits

    private func close() {
        m.page = .balances
        NotificationCenter.default.post(name: .islandCollapse, object: nil)
    }

    private func header(_ s: String) -> some View {
        HStack(spacing: 8) {
            Text(verbatim: s)
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(Self.text)
                .lineLimit(1)
            Spacer(minLength: 6)
            if hr.loading { ProgressView().controlSize(.mini) }
            if let u = hr.updated, m.page == .balances {
                Text(verbatim: u.formatted(date: .omitted, time: .shortened))
                    .font(.system(size: 10))
                    .foregroundColor(Self.gray)
            }
        }
    }

    private func line(_ s: String) -> some View {
        Text(verbatim: s)
            .font(.system(size: 11))
            .foregroundColor(Self.gray)
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
    }
}
#endif
