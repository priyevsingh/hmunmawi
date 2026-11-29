import Foundation

/// Calendar arithmetic on "yyyy-MM-dd" report days (Apple's own day names), with no time zone or locale involved.
public enum DayMath {
    /// Days since 1970-01-01 for a "yyyy-MM-dd" string; nil when it isn't a real date.
    public static func serial(_ day: String) -> Int? {
        let p = day.split(separator: "-", omittingEmptySubsequences: false)
        guard p.count == 3, p[0].count == 4, p[1].count == 2, p[2].count == 2,
              let y = Int(p[0]), let m = Int(p[1]), let d = Int(p[2]), (1...12).contains(m), (1...31).contains(d) else { return nil }
        let y2 = m <= 2 ? y - 1 : y
        let era = (y2 >= 0 ? y2 : y2 - 399) / 400
        let yoe = y2 - era * 400
        let doy = (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + d - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        let z = era * 146_097 + doe - 719_468
        return self.day(fromSerial: z) == day ? z : nil      // rejects 2026-02-31
    }

    public static func day(fromSerial serial: Int) -> String {
        let z = serial + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let doe = z - era * 146_097
        let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let d = doy - (153 * mp + 2) / 5 + 1
        let m = mp < 10 ? mp + 3 : mp - 9
        let y = yoe + era * 400 + (m <= 2 ? 1 : 0)
        return String(format: "%04d-%02d-%02d", y, m, d)
    }

    /// The day `n` days after (negative: before) `day`.
    public static func shift(_ day: String, by n: Int) -> String? { serial(day).map { self.day(fromSerial: $0 + n) } }

    /// Whole days from `a` to `b` (positive when `b` is later).
    public static func between(_ a: String, _ b: String) -> Int? {
        guard let x = serial(a), let y = serial(b) else { return nil }
        return y - x
    }

    /// "2026-11-27" -> "27 Nov".
    public static func short(_ day: String) -> String? {
        let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        let p = day.split(separator: "-")
        guard serial(day) != nil, let m = Int(p[1]), let d = Int(p[2]) else { return nil }
        return "\(d) \(months[m - 1])"
    }
}

/// How one app is named when two senders report the same day ("X: Pro", "X", "x" and a feed slug "x" are one app).
public enum AppNameKey {
    public static func short(_ full: String) -> String {
        String(full.split(separator: ":", maxSplits: 1).first ?? Substring(full)).trimmingCharacters(in: .whitespaces)
    }
    public static func key(_ app: String?) -> String {
        short(app ?? "").lowercased().filter { $0.isLetter || $0.isNumber }
    }
}
