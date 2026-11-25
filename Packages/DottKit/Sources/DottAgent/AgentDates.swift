import Foundation

/// How agents and Dott talk about dates. In: “YYYY-MM-DD”, “today”,
/// “tomorrow”, “HH:mm”, ISO 8601 (local time unless it carries an offset).
/// Out: ISO 8601 with the local offset (never “Z”), and the weekday, so an
/// agent never has to work out what day “2026-11-26” is.
///
/// A value type over a calendar and a “now”, so tests can pin both.
struct AgentDates: Sendable {
    var calendar: Calendar
    var now: Date

    init(calendar: Calendar = .current, now: Date = Date()) {
        self.calendar = calendar
        self.now = now
    }

    var today: Date { calendar.startOfDay(for: now) }

    func startOfDay(_ date: Date) -> Date { calendar.startOfDay(for: date) }

    func addingDays(_ n: Int, to date: Date) -> Date {
        calendar.date(byAdding: .day, value: n, to: date)!
    }

    // MARK: - Parsing

    /// A day, as its start: “today”, “tomorrow”, “yesterday”, “YYYY-MM-DD”,
    /// or an ISO 8601 date-time (its local day).
    func day(_ text: String, argument: String = "day") throws -> Date {
        let t = text.trimmingCharacters(in: .whitespaces).lowercased()
        switch t {
        case "today": return today
        case "tomorrow": return addingDays(1, to: today)
        case "yesterday": return addingDays(-1, to: today)
        default: break
        }
        if let d = date(t) { return d }
        if let moment = try? dateTime(text, defaultDay: today, argument: argument), !moment.dateOnly, !moment.timeOnly {
            return startOfDay(moment.date)
        }
        throw AgentToolError("“\(argument)” must be YYYY-MM-DD, “today” or “tomorrow”.")
    }

    /// A moment. `dateOnly` when the text named a day and no time (an
    /// all-day event's start); then `date` is that day's start.
    struct Moment {
        var date: Date
        var dateOnly: Bool
        /// Only a time was given (“14:00”), placed on `defaultDay`.
        var timeOnly: Bool = false
    }

    /// ISO 8601 (“2026-11-25T14:00”, “…:00+01:00”, “…Z”), “YYYY-MM-DD HH:mm”,
    /// “today 14:00”, “tomorrow 9:30”, a bare “HH:mm” (on `defaultDay`), or a
    /// day alone (`dateOnly`).
    func dateTime(_ text: String, defaultDay: Date, argument: String) throws -> Moment {
        let t = text.trimmingCharacters(in: .whitespaces)
        let invalid = AgentToolError("“\(argument)” must be ISO 8601 (2026-11-25T14:00), “YYYY-MM-DD HH:mm”, “today 14:00” or “HH:mm”.")
        guard !t.isEmpty else { throw invalid }
        if let (h, m, s) = time(t) {
            return Moment(date: try at(defaultDay, h, m, s, argument: argument), dateOnly: false, timeOnly: true)
        }
        // A day word or date, then a space (or T after a date), then a time
        // and maybe an offset.
        let dayText: String
        let timeText: String?
        if let space = t.firstIndex(of: " ") {
            dayText = String(t[..<space])
            timeText = String(t[t.index(after: space)...]).trimmingCharacters(in: .whitespaces)
        } else if t.count > 11, t[t.index(t.startIndex, offsetBy: 10)].lowercased() == "t" {
            dayText = String(t.prefix(10))
            timeText = String(t.dropFirst(11))
        } else {
            dayText = t
            timeText = nil
        }
        let dayPart: Date
        switch dayText.lowercased() {
        case "today": dayPart = today
        case "tomorrow": dayPart = addingDays(1, to: today)
        case "yesterday": dayPart = addingDays(-1, to: today)
        default:
            guard let d = date(dayText) else { throw invalid }
            dayPart = d
        }
        guard var rest = timeText else { return Moment(date: dayPart, dateOnly: true) }
        var zone: TimeZone?
        if rest.hasSuffix("Z") || rest.hasSuffix("z") {
            zone = TimeZone(secondsFromGMT: 0)
            rest.removeLast()
        } else if let sign = rest.lastIndex(where: { $0 == "+" || $0 == "-" }) {
            let offset = String(rest[sign...])
            guard let seconds = Self.offsetSeconds(offset) else { throw invalid }
            zone = TimeZone(secondsFromGMT: seconds)
            rest = String(rest[..<sign])
        }
        // Fractional seconds are dropped.
        if let dot = rest.firstIndex(of: ".") { rest = String(rest[..<dot]) }
        guard let (h, m, s) = time(rest) else { throw invalid }
        if let zone {
            var cal = calendar
            cal.timeZone = zone
            let c = calendar.dateComponents([.year, .month, .day], from: dayPart)
            guard let d = cal.date(from: DateComponents(year: c.year, month: c.month, day: c.day, hour: h, minute: m, second: s)) else { throw invalid }
            return Moment(date: d, dateOnly: false)
        }
        return Moment(date: try at(dayPart, h, m, s, argument: argument), dateOnly: false)
    }

    /// “YYYY-MM-DD”, as that day's local start; nil if it isn't one (or
    /// isn't a real date, like 2026-02-30).
    func date(_ text: String) -> Date? {
        let parts = text.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let y = Int(parts[0]), let mo = Int(parts[1]), let d = Int(parts[2]),
              let date = calendar.date(from: DateComponents(year: y, month: mo, day: d))
        else { return nil }
        let back = calendar.dateComponents([.year, .month, .day], from: date)
        guard back.year == y, back.month == mo, back.day == d else { return nil }
        return date
    }

    /// “H:mm”, “HH:mm” or “HH:mm:ss”, 24-hour.
    func time(_ text: String) -> (Int, Int, Int)? {
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2 || parts.count == 3,
              (1...2).contains(parts[0].count), parts[1].count == 2,
              parts.count == 2 || parts[2].count == 2,
              let h = Int(parts[0]), let m = Int(parts[1]),
              (0...23).contains(h), (0...59).contains(m) else { return nil }
        let s = parts.count == 3 ? Int(parts[2]) : 0
        guard let s, (0...59).contains(s) else { return nil }
        return (h, m, s)
    }

    private func at(_ day: Date, _ h: Int, _ m: Int, _ s: Int, argument: String) throws -> Date {
        guard let d = calendar.date(bySettingHour: h, minute: m, second: s, of: day) else {
            throw AgentToolError("“\(argument)” isn't a time that exists on that day.")
        }
        return d
    }

    /// “+01:00”, “-0530”, “+02”.
    private static func offsetSeconds(_ text: String) -> Int? {
        guard let sign = text.first, sign == "+" || sign == "-" else { return nil }
        let digits = text.dropFirst().replacingOccurrences(of: ":", with: "")
        guard digits.allSatisfy(\.isNumber), digits.count == 2 || digits.count == 4,
              let h = Int(digits.prefix(2)), let m = digits.count == 4 ? Int(digits.suffix(2)) : 0,
              h <= 14, m < 60 else { return nil }
        return (sign == "-" ? -1 : 1) * (h * 3600 + m * 60)
    }

    // MARK: - Formatting

    static let weekdays = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]

    func weekday(_ date: Date) -> String {
        Self.weekdays[calendar.component(.weekday, from: date) - 1]
    }

    /// “2026-11-25”.
    func isoDay(_ date: Date) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// “2026-11-25 (Wednesday)”.
    func dayLabel(_ date: Date) -> String {
        "\(isoDay(date)) (\(weekday(date)))"
    }

    /// “14:05”.
    func clock(_ date: Date) -> String {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }

    /// “+01:00” for `date` in the calendar's zone.
    func offset(_ date: Date) -> String {
        let seconds = calendar.timeZone.secondsFromGMT(for: date)
        let sign = seconds < 0 ? "-" : "+"
        let a = abs(seconds) / 60
        return String(format: "%@%02d:%02d", sign, a / 60, a % 60)
    }

    /// “2026-11-25T14:05+01:00”: ISO 8601 with the local offset.
    func iso(_ date: Date) -> String {
        "\(isoDay(date))T\(clock(date))\(offset(date))"
    }

    /// “2026-11-25T14:05+01:00 (Wednesday)”.
    func moment(_ date: Date) -> String {
        "\(iso(date)) (\(weekday(date)))"
    }

    /// “today”, “tomorrow”, “yesterday”, or nil.
    func relative(_ day: Date) -> String? {
        switch calendar.dateComponents([.day], from: today, to: startOfDay(day)).day {
        case 0: "today"
        case 1: "tomorrow"
        case -1: "yesterday"
        default: nil
        }
    }

    /// “Wednesday 2026-11-25 (today)”, for a day's heading.
    func heading(_ day: Date) -> String {
        "\(weekday(day)) \(isoDay(day))" + (relative(day).map { " (\($0))" } ?? "")
    }

    /// The zone line at the top of a reply that gives bare times.
    func zoneLine(_ date: Date) -> String {
        "Times are local: \(calendar.timeZone.identifier), UTC\(offset(date))."
    }

    /// An event's span. Timed on one day: “2026-11-25T10:00+01:00
    /// (Wednesday) – 11:00”; all-day: “2026-11-26 (Thursday), all day”.
    func span(start: Date, end: Date, allDay: Bool) -> String {
        if allDay {
            // All-day ends are the next day's start (or its last second).
            let last = startOfDay(max(start, end.addingTimeInterval(-1)))
            if calendar.isDate(last, inSameDayAs: start) { return "\(dayLabel(start)), all day" }
            return "\(dayLabel(start)) – \(dayLabel(last)), all day"
        }
        if calendar.isDate(start, inSameDayAs: end) { return "\(moment(start)) – \(clock(end))" }
        return "\(moment(start)) – \(moment(end))"
    }
}
