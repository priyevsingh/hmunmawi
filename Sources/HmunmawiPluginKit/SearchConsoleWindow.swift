import Foundation

/// Search Console windows end on Google's latest available day, the same way the Bing add-on ends on Bing's latest day.
public enum SearchConsoleWindow {
    private static var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private static var dayFormatter: DateFormatter {
        let day = DateFormatter()
        day.dateFormat = "yyyy-MM-dd"
        day.timeZone = TimeZone(identifier: "UTC")
        day.locale = Locale(identifier: "en_US_POSIX")
        return day
    }

    /// Newest `yyyy-MM-dd` key from a Search Console daily query.
    public static func latestDate(fromDailyKeys keys: [String]) -> String? {
        keys.filter { dayFormatter.date(from: $0) != nil }.max()
    }

    public static func shift(_ day: String, by days: Int) -> String? {
        guard let date = dayFormatter.date(from: day),
              let shifted = utcCalendar.date(byAdding: .day, value: days, to: date) else { return nil }
        return dayFormatter.string(from: shifted)
    }

    /// Inclusive 7-day and 28-day windows that end on `end`.
    public static func windows(ending end: String) -> (start7: String, start28: String, end: String)? {
        guard let start7 = shift(end, by: -6), let start28 = shift(end, by: -27) else { return nil }
        return (start7, start28, end)
    }
}
