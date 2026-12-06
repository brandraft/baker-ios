import Foundation

public enum MealEntryDate {
    /// Preserve an existing timestamp. Otherwise combine the chosen local day with the current local time.
    public static func initialDate(selectedDay: String, existingTimestamp: String? = nil, isSelectedToday: Bool = false,
                                   now: Date = Date(), timeZone: TimeZone = .current) -> Date {
        if let existingTimestamp {
            let parser = ISO8601DateFormatter()
            parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let parsed = parser.date(from: existingTimestamp) { return parsed }
            parser.formatOptions = [.withInternetDateTime]
            if let parsed = parser.date(from: existingTimestamp) { return parsed }
        }
        if isSelectedToday { return now }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.calendar = calendar
        parser.timeZone = timeZone
        parser.dateFormat = "yyyy-MM-dd"
        parser.isLenient = false
        guard let day = parser.date(from: selectedDay) else { return now }
        if calendar.isDate(day, inSameDayAs: now) { return now }
        let clock = calendar.dateComponents([.hour, .minute, .second], from: now)
        return calendar.date(bySettingHour: clock.hour ?? 12, minute: clock.minute ?? 0,
                             second: clock.second ?? 0, of: day) ?? day
    }
}
