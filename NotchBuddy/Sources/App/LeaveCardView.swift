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
        header(String(localized: "leave.title") + " 🌴")
        if !GradiiHR.hasAccount {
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
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .topLeading), count: 3),
                          alignment: .leading, spacing: 8) {
                    ForEach(hr.balances.prefix(9)) { b in balanceChip(b) }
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
