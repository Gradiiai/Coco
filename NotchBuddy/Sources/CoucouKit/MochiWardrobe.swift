import Foundation

enum Outfit: String, CaseIterable {
    case auto, none, partyHat, beanie, crown, sunglasses, roundGlasses,
         bow, scarf, witchHat, pumpkin, santaHat, bunnyEars, marigold, flowerCrown

    var displayName: String {
        switch self {
        case .auto:         return String(localized: "Auto (seasons)")
        case .none:         return String(localized: "None")
        case .partyHat:     return String(localized: "Party hat")
        case .beanie:       return String(localized: "Beanie")
        case .crown:        return String(localized: "Crown")
        case .sunglasses:   return String(localized: "Sunglasses")
        case .roundGlasses: return String(localized: "Round glasses")
        case .bow:          return String(localized: "Bow")
        case .scarf:        return String(localized: "Scarf")
        case .witchHat:     return String(localized: "Witch hat")
        case .pumpkin:      return String(localized: "Pumpkin")
        case .santaHat:     return String(localized: "Santa hat")
        case .bunnyEars:    return String(localized: "Bunny ears")
        case .marigold:     return String(localized: "outfit.marigold")
        case .flowerCrown:  return String(localized: "outfit.flower-crown")
        }
    }

    // Returns the seasonal outfit for the given date (user's local calendar).
    // Priority: partyHat > santaHat > witchHat > bunnyEars > sunglasses > none
    static func seasonal(for date: Date, calendar: Calendar) -> Outfit {
        // A theme chosen by hand (Settings → Appearance → Theme) dresses Mochi to match.
        switch Theme.stored {
        case .nature:    return .flowerCrown
        case .diwali:    return .marigold
        case .christmas: return .santaHat
        case .newYear:   return .partyHat
        case .auto, .classic: break
        }
        let day   = calendar.component(.day,   from: date)
        let month = calendar.component(.month, from: date)
        let year  = calendar.component(.year,  from: date)

        // Diwali, two days either side → marigold garland
        if Theme.isDiwali(date, calendar: calendar) { return .marigold }

        // Dec 31 – Jan 2 → party hat
        if (month == 12 && day == 31) || (month == 1 && day <= 2) { return .partyHat }

        // Dec 1–26 → santa hat
        if month == 12 && day <= 26 { return .santaHat }

        // Oct 1 – Nov 1 → witch hat
        if month == 10 || (month == 11 && day == 1) { return .witchHat }

        // Easter −2 / +1 → bunny ears (Meeus/Jones/Butcher algorithm)
        let (eMonth, eDay) = easterDate(year: year)
        let eComps         = DateComponents(year: year, month: eMonth, day: eDay)
        if let easterDate  = calendar.date(from: eComps) {
            let delta = calendar.dateComponents([.day], from: easterDate, to: date).day ?? 0
            if delta >= -2 && delta <= 1 { return .bunnyEars }
        }

        // Jun 21 – Aug 31 → sunglasses
        if (month == 6 && day >= 21) || month == 7 || month == 8 { return .sunglasses }

        return .none
    }

    // If selection == .auto → seasonal; otherwise selection itself.
    static func resolved(selection: Outfit, date: Date, calendar: Calendar) -> Outfit {
        selection == .auto ? seasonal(for: date, calendar: calendar) : selection
    }

    // UserDefaults key "mochiOutfit", default "auto", unknown value → .auto
    static var stored: Outfit {
        get {
            let raw = UserDefaults.standard.string(forKey: "mochiOutfit") ?? "auto"
            return Outfit(rawValue: raw) ?? .auto
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: "mochiOutfit")
        }
    }
}

// Meeus/Jones/Butcher algorithm — returns (month, day) of Easter Sunday for the given year.
private func easterDate(year: Int) -> (Int, Int) {
    let a = year % 19
    let b = year / 100
    let c = year % 100
    let d = b / 4
    let e = b % 4
    let f = (b + 8) / 25
    let g = (b - f + 1) / 3
    let h = (19 * a + b - d - g + 15) % 30
    let i = c / 4
    let k = c % 4
    let l = (32 + 2 * e + 2 * i - h - k) % 7
    let m = (a + 11 * h + 22 * l) / 451
    let month = (h + l - 7 * m + 114) / 31
    let day   = (h + l - 7 * m + 114) % 31 + 1
    return (month, day)
}

// MARK: - Theme (Settings → Appearance → Theme)

/// The look of the open notch: a light animated layer (leaves, diyas, snow, confetti) and
/// Mochi's matching outfit. Classic draws nothing; Auto follows the festivals.
enum Theme: String, CaseIterable {
    case classic, auto, nature, diwali, christmas, newYear

    var displayName: String {
        switch self {
        case .classic:   return String(localized: "theme.classic")
        case .auto:      return String(localized: "theme.auto")
        case .nature:    return String(localized: "theme.nature")
        case .diwali:    return String(localized: "theme.diwali")
        case .christmas: return String(localized: "theme.christmas")
        case .newYear:   return String(localized: "theme.new-year")
        }
    }

    static let key = "appTheme"
    static var stored: Theme {
        get { Theme(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .classic }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: key) }
    }

    /// The theme to draw today: Auto turns into the festival of the day, or Classic.
    static func resolved(_ theme: Theme = stored, date: Date = Date(), calendar: Calendar = .current) -> Theme {
        guard theme == .auto else { return theme }
        let day = calendar.component(.day, from: date), month = calendar.component(.month, from: date)
        if (month == 12 && day >= 30) || (month == 1 && day <= 2) { return .newYear }
        if month == 12 && day >= 18 && day <= 27 { return .christmas }
        if isDiwali(date, calendar: calendar) { return .diwali }
        return .classic
    }

    /// Diwali (Lakshmi Puja) follows the lunar calendar: the dates, two days either side.
    static let diwaliDates: [Int: (month: Int, day: Int)] = [
        2026: (11, 8), 2027: (10, 29), 2028: (10, 17), 2029: (11, 5), 2030: (10, 26),
    ]
    static func isDiwali(_ date: Date, calendar: Calendar) -> Bool {
        let year = calendar.component(.year, from: date)
        guard let d = diwaliDates[year],
              let diwali = calendar.date(from: DateComponents(year: year, month: d.month, day: d.day)) else { return false }
        let delta = calendar.dateComponents([.day], from: calendar.startOfDay(for: diwali),
                                            to: calendar.startOfDay(for: date)).day ?? 99
        return abs(delta) <= 2
    }
}
