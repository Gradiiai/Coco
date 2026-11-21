#if !APPSTORE
import Foundation

// MARK: - My leave requests and the holiday calendar (hr.gradii.ai)
//
// Read from the same pages the employee sees in the browser: "My leaves"
// (cmd=leaves.listleaves) and "Holidays" (cmd=leaves.listholidays). Their tables are read by
// column name (not position), so a column HR adds or moves doesn't shift the data.

extension GradiiHR {
    struct LeaveRequest: Identifiable, Equatable {
        let id: String          // the row number on the page, stable while it is open
        let cancelId: String?   // set for a pending request the employee can cancel
        let type: String
        let from: String
        let to: String
        let duration: String
        let status: String      // PENDING, APPROVED, REJECTED, CANCELLED…
        var isPending: Bool { status.uppercased().hasPrefix("PENDING") }
    }

    struct Holiday: Identifiable, Equatable {
        var id: String { name + "|" + (date.map { ISO8601DateFormatter().string(from: $0) } ?? raw) }
        let name: String
        let date: Date?
        let raw: String
        let optional: Bool
    }

    static var listLeavesURL: URL {
        URL(string: "index.php?option=com_hrm&cmd=leaves.listleaves", relativeTo: base)!.absoluteURL
    }
    static var holidaysURL: URL {
        URL(string: "index.php?option=com_hrm&view=leaves&cmd=leaves.listholidays", relativeTo: base)!.absoluteURL
    }

    /// The next holidays from today (optional ones included, marked).
    var upcomingHolidays: [Holiday] {
        let today = Calendar.current.startOfDay(for: Date())
        return holidays.filter { ($0.date ?? .distantPast) >= today }.sorted { ($0.date ?? .distantFuture) < ($1.date ?? .distantFuture) }
    }

    // MARK: Parsing (nonisolated, testable on saved pages)

    /// A page's main table: its header names (lowercased) and each row's cells (raw HTML).
    nonisolated static func table(in page: String) -> (headers: [String], rows: [[String]]) {
        guard let table = firstMatch(#"<table[\s\S]*?</table>"#, in: page) else { return ([], []) }
        let head = firstMatch(#"<thead[\s\S]*?</thead>"#, in: table) ?? ""
        let headers = matches(#"<th[^>]*>([\s\S]*?)</th>"#, in: head).map { text($0[0]).lowercased() }
        let body = firstMatch(#"<tbody[\s\S]*?</tbody>"#, in: table) ?? table
        let rows = matches(#"<tr[^>]*>([\s\S]*?)</tr>"#, in: body).map { row in
            // Each cell runs to the next <td (hr.gradii.ai leaves some cells unclosed).
            matches(#"<td(?:\s[^>]*)?>([\s\S]*?)(?=<td[\s>]|\z)"#, in: row[0])
                .map { $0[0].replacingOccurrences(of: #"</td>\s*$"#, with: "", options: .regularExpression) }
        }.filter { $0.count >= 3 }
        return (headers, rows)
    }

    /// Visible text of an HTML fragment.
    nonisolated static func text(_ html: String) -> String {
        var t = html.replacingOccurrences(of: #"<sup>([^<]*)</sup>"#, with: "$1", options: .regularExpression)
        t = t.replacingOccurrences(of: #"<br\s*/?>|</div>"#, with: " ", options: .regularExpression)
        t = t.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
        t = decode(t).replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Column of the first header that contains one of the words.
    nonisolated static func column(_ headers: [String], _ words: [String]) -> Int? {
        headers.firstIndex { h in words.contains { h.contains($0) } }
    }

    nonisolated static func parseRequests(_ page: String) -> [LeaveRequest] {
        let (headers, rows) = table(in: page)
        guard let typeCol = column(headers, ["leave type", "type"]),
              let statusCol = column(headers, ["status"]) else { return [] }
        let fromCol = column(headers, ["from"])
        let toCol = headers.firstIndex { $0 == "to" || $0.hasPrefix("to ") }
        let durCol = column(headers, ["duration", "days"])
        // Header cells and data cells line up (the checkbox and number columns included).
        return rows.enumerated().compactMap { n, cells in
            guard cells.count == headers.count else { return nil }
            func cell(_ i: Int?) -> String { i.map { text(cells[$0]) } ?? "" }
            let cancel = cells.joined().range(of: #"cancelLeave\('([^']+)'\)"#, options: .regularExpression)
                .map { String(cells.joined()[$0]) }
                .flatMap { firstMatch(#"(?<=cancelLeave\(')[^']+"#, in: $0) }
            let status = cell(statusCol).uppercased()
            guard !cell(typeCol).isEmpty, !status.isEmpty else { return nil }
            return LeaveRequest(id: "\(n)", cancelId: status.hasPrefix("PENDING") ? cancel : nil,
                                type: cell(typeCol), from: cell(fromCol), to: cell(toCol),
                                duration: cell(durCol), status: status)
        }
    }

    nonisolated static func parseHolidays(_ page: String) -> [Holiday] {
        let (headers, rows) = table(in: page)
        let nameCol = column(headers, ["title", "holiday", "name", "occasion"])
        let dateCol = column(headers, ["date"])
        let optCol = column(headers, ["optional", "type"])
        return rows.compactMap { cells in
            let texts = cells.map(text)
            let raw = dateCol.flatMap { $0 < texts.count ? texts[$0] : nil } ?? texts.first(where: { parseDate($0) != nil }) ?? ""
            let date = parseDate(raw)
            let name = nameCol.flatMap { $0 < texts.count ? texts[$0] : nil }
                ?? texts.first(where: { !$0.isEmpty && parseDate($0) == nil && Int($0) == nil }) ?? ""
            guard !name.isEmpty, date != nil || !raw.isEmpty else { return nil }
            let opt = optCol.flatMap { $0 < texts.count ? texts[$0].lowercased() : nil } ?? ""
            return Holiday(name: name, date: date, raw: raw,
                           optional: opt.contains("optional") || opt == "yes" || opt.contains("restricted"))
        }
    }

    /// "Mon, 24-11-2026", "24-11-2026", "Nov 24, 2026", "Monday - Nov 24, 2026", "2026-11-24".
    nonisolated static func parseDate(_ s: String) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        let cleaned = s.replacingOccurrences(of: #"^(1st|2nd) Half,?\s*"#, with: "", options: .regularExpression)
        for pattern in [#"\d{2}-\d{2}-\d{4}"#, #"\d{4}-\d{2}-\d{2}"#, #"[A-Za-z]{3} \d{1,2}, \d{4}"#, #"\d{1,2} [A-Za-z]{3} \d{4}"#, #"\d{2}/\d{2}/\d{4}"#] {
            guard let part = firstMatch(pattern, in: cleaned) else { continue }
            for fmt in ["dd-MM-yyyy", "yyyy-MM-dd", "MMM d, yyyy", "d MMM yyyy", "dd/MM/yyyy"] {
                f.dateFormat = fmt
                if let d = f.date(from: part) { return d }
            }
        }
        return nil
    }
}
#endif
