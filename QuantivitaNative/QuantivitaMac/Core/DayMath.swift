import Foundation

/// A calendar day as a whole number: days since 1 January 1970 in the user's own calendar.
/// Workouts carry their local day, so time zones and daylight saving play no part in the maths.
typealias Day = Int

enum DayMath {
    static let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
    static let longMonths = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
    static let weekdays = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
    static let longWeekdays = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]

    /// Day number of a calendar date (proleptic Gregorian).
    static func day(_ year: Int, _ month: Int, _ dayOfMonth: Int) -> Day {
        let y = month <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let doy = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + dayOfMonth - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146_097 + doe - 719_468
    }

    static func ymd(_ day: Day) -> (year: Int, month: Int, day: Int) {
        let z = day + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let doe = z - era * 146_097
        let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let d = doy - (153 * mp + 2) / 5 + 1
        let m = mp < 10 ? mp + 3 : mp - 9
        return (yoe + era * 400 + (m <= 2 ? 1 : 0), m, d)
    }

    /// 0 = Monday … 6 = Sunday.
    static func weekdayIndex(_ day: Day) -> Int { (((day + 3) % 7) + 7) % 7 }

    /// The Monday of the week the day falls in. Weeks start on Monday.
    static func weekStart(_ day: Day) -> Day { day - weekdayIndex(day) }

    static func monthStart(_ day: Day) -> Day { let c = ymd(day); return self.day(c.year, c.month, 1) }

    static func monthEnd(_ day: Day) -> Day {
        let c = ymd(day)
        return c.month == 12 ? self.day(c.year + 1, 1, 1) - 1 : self.day(c.year, c.month + 1, 1) - 1
    }

    /// The local day of a moment in time, for real workouts.
    static func day(of date: Date, calendar: Calendar = .current) -> Day {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return day(c.year ?? 1970, c.month ?? 1, c.day ?? 1)
    }
}

/// Text formatting shared by every screen. English, kilometres, kilos, 24-hour clock.
struct Fmt {
    /// Dates in this year are written without the year.
    var currentYear: Int

    /// Rounds halves up, so 2.5 becomes 3 and -2.5 becomes -2.
    static func round(_ x: Double) -> Double { (x + 0.5).rounded(.down) }
    static func roundInt(_ x: Double) -> Int { Int(round(x)) }

    private static let formatters: [NumberFormatter] = (0...2).map { digits in
        let f = NumberFormatter()
        f.locale = Locale(identifier: "en_US")
        f.numberStyle = .decimal
        f.minimumFractionDigits = digits
        f.maximumFractionDigits = digits
        f.roundingMode = .halfUp
        return f
    }

    static func num(_ x: Double, _ digits: Int = 0) -> String {
        formatters[min(2, max(0, digits))].string(from: NSNumber(value: x)) ?? String(x)
    }

    static func num(_ x: Int) -> String { num(Double(x), 0) }

    /// A plain number: 84 stays "84", 82.5 stays "82.5".
    static func plain(_ x: Double) -> String { x == x.rounded() ? String(Int(x)) : String(x) }

    private static func two(_ n: Int) -> String { n < 10 ? "0\(n)" : String(n) }

    /// Minutes and seconds, such as 5:46.
    static func mmss(_ seconds: Double) -> String {
        let s = roundInt(seconds)
        return "\(s / 60):\(two(s % 60))"
    }

    /// Like `mmss`, with hours once there are any: 1:53:48.
    static func clock(_ seconds: Double) -> String {
        let s = roundInt(seconds)
        return s >= 3600 ? "\(s / 3600):\(two(s % 3600 / 60)):\(two(s % 60))" : mmss(seconds)
    }

    /// A duration in words: "48 min" or "30 h 32".
    static func hm(_ seconds: Double) -> String {
        let m = roundInt(seconds / 60)
        return m < 60 ? "\(m) min" : "\(m / 60) h \(two(m % 60))"
    }

    /// Kilometres: one decimal under 100, none above.
    static func km(_ x: Double) -> String { num(x, x < 100 ? 1 : 0) }

    static func plural(_ n: Int, _ word: String) -> String { "\(n) \(word)\(n == 1 ? "" : "s")" }

    /// Time of day from minutes after midnight: 14:07.
    static func hhmm(minutes: Int) -> String { "\(two(minutes / 60 % 24)):\(two(minutes % 60))" }

    static func dayMonth(_ day: Day) -> String {
        let c = DayMath.ymd(day)
        return "\(c.day) \(DayMath.months[c.month - 1])"
    }

    func date(_ day: Day) -> String {
        let year = DayMath.ymd(day).year
        return Self.dayMonth(day) + (year == currentYear ? "" : " \(year)")
    }

    func span(_ a: Day, _ b: Day) -> String { "\(date(a)) to \(date(b))" }

    static func weekday(_ day: Day) -> String { DayMath.weekdays[DayMath.weekdayIndex(day)] }

    /// "Thursday 24 December"
    static func longDate(_ day: Day) -> String {
        let c = DayMath.ymd(day)
        return "\(DayMath.longWeekdays[DayMath.weekdayIndex(day)]) \(c.day) \(DayMath.longMonths[c.month - 1])"
    }
}
