import Foundation

/// Formats a meal's saved-time line through a single English `DateFormatter`
/// in the user's local time zone.
public enum EntryTimestampFormatter {
    public static func timeString(for timestamp: String, timeZone: TimeZone = .current, compact: Bool = false) -> String? {
        let parser = ISO8601DateFormatter()
        parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var date = parser.date(from: timestamp)
        if date == nil {
            parser.formatOptions = [.withInternetDateTime]
            date = parser.date(from: timestamp)
        }
        guard let date else { return nil }
        let formatter = makeFormatter(timeZone: timeZone)
        formatter.dateStyle = .none
        if compact { formatter.dateFormat = "HH:mm" }
        return formatter.string(from: date)
    }

    /// The 24-hour clock time Today prints beside a meal, without a leading zero: "7:40", "13:05".
    /// Today prints one for every meal each time it redraws, so its formatters are made once:
    /// building them per row held the main thread about 0.3 s after a save on a long day.
    public static func clockString(for timestamp: String, timeZone: TimeZone = .current) -> String? {
        guard let date = BakerTimestamp.date(from: timestamp) else { return nil }
        return clock(date, timeZone: timeZone)
    }

    /// The same 24-hour clock for a `Date`: every place a meal's time shows uses it.
    public static func clockString(for date: Date, timeZone: TimeZone = .current) -> String {
        clock(date, timeZone: timeZone)
    }

    /// A meal's day and time off Today, day-month first like the rest of the app: "14 Oct · 20:00",
    /// with the year only when it is not this year's.
    public static func dayClockString(for date: Date, now: Date = Date(), timeZone: TimeZone = .current) -> String {
        let formatter = makeFormatter(timeZone: timeZone)
        let sameYear = formatter.calendar.component(.year, from: date) == formatter.calendar.component(.year, from: now)
        formatter.dateFormat = sameYear ? "d MMM" : "d MMM yyyy"
        return formatter.string(from: date) + " · " + clock(date, timeZone: timeZone)
    }

    private static let clockLock = NSLock()
    private static var clockFormatters: [String: DateFormatter] = [:]

    /// Looks up (or makes) the zone's formatter and formats with it under one lock, so a shared
    /// formatter is never used from two threads at once.
    private static func clock(_ date: Date, timeZone: TimeZone) -> String {
        clockLock.lock()
        defer { clockLock.unlock() }
        if let formatter = clockFormatters[timeZone.identifier] { return formatter.string(from: date) }
        let formatter = makeFormatter(timeZone: timeZone)
        formatter.dateFormat = "H:mm"
        clockFormatters[timeZone.identifier] = formatter
        return formatter.string(from: date)
    }

    /// A `DateFormatter` configured for combined medium-date + short-time output
    /// in English and the user's local time zone. Tests pass an explicit zone.
    public static func makeFormatter(timeZone: TimeZone = .current) -> DateFormatter {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en")
        calendar.timeZone = timeZone

        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "en")
        formatter.timeZone = timeZone
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }

    /// Format a `Date` into the saved-time string.
    public static func string(for date: Date, timeZone: TimeZone = .current) -> String {
        makeFormatter(timeZone: timeZone).string(from: date)
    }
}
