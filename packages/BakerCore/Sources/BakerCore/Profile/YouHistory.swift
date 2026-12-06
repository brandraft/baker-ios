import Foundation
import Observation
import BakerLedger

public struct CalendarLedgerDay: Equatable, Identifiable, Sendable {
    public var id: String { day }
    public let day: String
    public let meals: [Double]
    public let sessions: [YouTrainingSession]
    public var total: Double { meals.reduce(0, +) }
    public var isLogged: Bool { !meals.isEmpty }
}
public struct CalendarLedgerWeek: Equatable, Identifiable, Sendable {
    public var id: String { startDay }
    public let startDay: String
    public let days: [CalendarLedgerDay]
    public let intake: SevenDaySummary
    public var average: Double? { intake.average }
}
public extension CalendarLedgerWeek {
    /// The Monday that starts this week, even when the month clips its first days.
    var monday: String? {
        guard let day = days.first.flatMap({ YouDates.date($0.day) }) else { return nil }
        let weekday = YouDates.calendar.component(.weekday, from: day)
        return YouDates.calendar.date(byAdding: .day, value: -((weekday + 5) % 7), to: day).map(YouDates.string)
    }

    /// "This week" for the week holding `today`; otherwise its Monday-to-Sunday
    /// range, "16 – 22 Nov", or "27 Oct – 2 Nov" across a month boundary.
    func title(today: String, thisWeek: String) -> String {
        guard let monday, let start = YouDates.date(monday),
              let end = YouDates.calendar.date(byAdding: .day, value: 6, to: start) else { return startDay }
        if let now = YouDates.date(today), start <= now, now <= end { return thisWeek }
        func format(_ pattern: String, _ date: Date) -> String {
            let f = DateFormatter(); f.calendar = YouDates.calendar; f.timeZone = YouDates.calendar.timeZone
            f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = pattern; return f.string(from: date)
        }
        let sameMonth = YouDates.calendar.component(.month, from: start) == YouDates.calendar.component(.month, from: end)
        return "\(format(sameMonth ? "d" : "d MMM", start)) – \(format("d MMM", end))"
    }
}
public struct YouTrainingSession: Equatable, Sendable {
    public let name: String
    public let minutes: Int?
}
public struct SevenDaySummary: Equatable, Sendable {
    public let loggedDays: Int
    public let average: Double?
    public init(days: [CalendarLedgerDay], today: String) {
        let logged = days.filter { $0.isLogged && $0.day < today }
        loggedDays = logged.count
        average = logged.isEmpty ? nil : logged.reduce(0) { $0 + $1.total } / Double(logged.count)
    }
}
public struct YouHistory: Equatable, Sendable {
    public var meals: [LedgerMeal]
    public var workouts: [TrainingWorkout]
    public var active: TrainingWorkout?
    public init(meals: [LedgerMeal] = [], workouts: [TrainingWorkout] = [], active: TrainingWorkout? = nil) {
        self.meals = meals; self.workouts = workouts; self.active = active
    }
    public func day(_ day: String, timeZone: TimeZone = .current) -> CalendarLedgerDay {
        let sessions = (workouts + [active].compactMap { $0 }).filter { LedgerDay.string(for: $0.startedAt, timeZone: timeZone) == day }.map { workout in
            YouTrainingSession(name: workout.name, minutes: workout.endedAt.map { max(0, Int($0.timeIntervalSince(workout.startedAt) / 60)) })
        }
        return CalendarLedgerDay(day: day, meals: meals.filter { $0.day == day }.sorted { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) }.map { $0.totals.calories }, sessions: sessions)
    }
    public func weeks(month: String, today: String, timeZone: TimeZone = .current) -> [CalendarLedgerWeek] {
        guard let first = YouDates.date(month + "-01"), let range = YouDates.calendar.range(of: .day, in: .month, for: first) else { return [] }
        guard month <= CalendarPaging.month(containing: today) else { return [] }
        let calendar = YouDates.calendar
        let leadingDays = (calendar.component(.weekday, from: first) + 5) % 7
        let weekCount = (leadingDays + range.count + 6) / 7
        return (0..<weekCount).reversed().compactMap { week in
            let monday = week * 7 - leadingDays
            let fullWeek = (monday..<(monday + 7)).compactMap { offset -> CalendarLedgerDay? in
                guard let date = calendar.date(byAdding: .day, value: offset, to: first) else { return nil }
                let key = YouDates.string(date)
                return key <= today ? day(key, timeZone: timeZone) : nil
            }
            let rows = fullWeek.reversed().filter { $0.day.hasPrefix(month + "-") }
            guard let oldest = rows.last else { return nil }
            return CalendarLedgerWeek(startDay: oldest.day, days: rows, intake: SevenDaySummary(days: fullWeek, today: today))
        }
    }
    public func lastSevenDays(today: String, timeZone: TimeZone = .current) -> [CalendarLedgerDay] {
        guard let date = YouDates.date(today) else { return [] }
        return (-6...0).map { day(YouDates.string(YouDates.calendar.date(byAdding: .day, value: $0, to: date)!), timeZone: timeZone) }
    }
    public func trainingCount(month: String, timeZone: TimeZone = .current) -> Int {
        workouts.filter { LedgerDay.string(for: $0.startedAt, timeZone: timeZone).hasPrefix(month + "-") }.count
    }
}
public enum YouDates {
    public static func today(fixtureDay: String? = nil, now: Date = Date(), timeZone: TimeZone = .current) -> String {
        fixtureDay ?? LedgerDay.string(for: now, timeZone: timeZone)
    }
    public static var calendar: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(secondsFromGMT: 0)!; return c }
    public static func date(_ key: String) -> Date? { let f = formatter(); return f.date(from: key) }
    public static func string(_ date: Date) -> String { formatter().string(from: date) }
    public static func adding(_ days: Int, to key: String) -> String? { date(key).flatMap { calendar.date(byAdding: .day, value: days, to: $0) }.map(string) }
    private static func formatter() -> DateFormatter { let f = DateFormatter(); f.calendar = calendar; f.timeZone = calendar.timeZone; f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; return f }
}
@MainActor @Observable public final class YouHistoryModel {
    public private(set) var history = YouHistory()
    public private(set) var error = false
    public private(set) var loaded = false
    private let ledger: LocalLedger
    private let fixture: YouHistory?
    public init(ledger: LocalLedger = .onDevice(), fixture: YouHistory? = nil) { self.ledger = ledger; self.fixture = fixture }
    public func load() async {
        do {
            if let fixture { history = fixture }
            else { let store = try await ledger.open(); let document = await store.snapshot(); history = YouHistory(meals: document.meals, workouts: document.training.workouts, active: document.training.active) }
            loaded = true; error = false
        } catch { self.error = true }
    }
}

/// Weights as You shows them: one decimal, always.
public enum YouFormat {
    static func calendar(_ locale: Locale) -> Calendar {
        var calendar = YouDates.calendar
        calendar.locale = locale
        return calendar
    }
    public static func kg(_ value: Double) -> String { String(format: "%.1f", (value * 10).rounded() / 10) }
    /// "6 Sep": day and short month, as the weight chart and its delta print dates.
    public static func dayMonth(_ day: String, locale: Locale = .current) -> String {
        guard let date = YouDates.date(day) else { return day }
        let c = YouDates.calendar
        return "\(c.component(.day, from: date)) \(calendar(locale).shortMonthSymbols[c.component(.month, from: date) - 1])"
    }
    static func weightChange(to kg: Double, since entry: LedgerWeightEntry, locale: Locale, l10n: BakerLocalization) -> String {
        let change = kg - entry.kg
        let day = dayMonth(entry.day, locale: locale)
        switch WeightDirection(change) {
        case .same: return l10n.text("s10.sameDay", values: ["day": day])
        case .down, .up:
            let value = (change < 0 ? "−" : "+") + self.kg(abs(change))
            return l10n.text("s10.weightDelta", values: ["change": value, "day": day])
        }
    }

    public static func weekday(_ day: String, locale: Locale = .current) -> String {
        guard let date = YouDates.date(day) else { return day }
        return calendar(locale).weekdaySymbols[YouDates.calendar.component(.weekday, from: date) - 1]
    }
    public static func monthName(_ day: String, locale: Locale = .current) -> String {
        guard let date = YouDates.date(day) else { return day }
        return calendar(locale).monthSymbols[YouDates.calendar.component(.month, from: date) - 1]
    }
}

/// The direction a weight moved, drawn as an arrow (or an equals sign) before the amount.
public enum WeightDirection: String, Equatable, Sendable {
    case down, up, same
    public init(_ delta: Double) {
        let rounded = (delta * 10).rounded() / 10
        self = rounded < 0 ? .down : rounded > 0 ? .up : .same
    }
}

/// The You weight card: today's reading, the change since the first weigh-in, and the chart.
public struct WeightCard: Equatable, Sendable {
    public let latest: LedgerWeightEntry?
    public let first: LedgerWeightEntry?
    public init(entries: [LedgerWeightEntry]) {
        let sorted = LedgerWeightEntry.merging([], entries).sorted { $0.day < $1.day }
        latest = sorted.last; first = sorted.first
    }
    public var direction: WeightDirection { WeightDirection((latest?.kg ?? 0) - (first?.kg ?? 0)) }
    /// Signed change from the first entry, or nil with a single weigh-in.
    public func delta(l10n: BakerLocalization = BakerLocalization(), locale: Locale = .current) -> String? {
        guard let latest, let first, latest.day != first.day else { return nil }
        return YouFormat.weightChange(to: latest.kg, since: first, locale: locale, l10n: l10n)
    }
}

/// The weight chart's geometry in its own coordinates (prototype `youWeightChart`): a smoothed
/// trend through every weigh-in in range, each weigh-in a dot, month or week ticks underneath.
public struct WeightChartLayout: Equatable, Sendable {
    public struct Point: Equatable, Sendable { public let x: Double; public let y: Double; public let trendY: Double; public let day: String; public let kg: Double }
    public struct Tick: Equatable, Sendable { public let x: Double; public let label: String; public let centered: Bool }
    public let width: Double
    public let height: Double
    public let points: [Point]
    public let ticks: [Tick]
    public var baseline: Double { height - 26 }

    public init(entries: [LedgerWeightEntry], today: String, months: Int, width: Double = 330, height: Double = 136, locale: Locale = .current) {
        self.width = width; self.height = height
        let c = YouDates.calendar
        guard let end = YouDates.date(today),
              let back = c.date(byAdding: .month, value: -months, to: end),
              let start = c.date(byAdding: .day, value: -2, to: back) else { points = []; ticks = []; return }
        let rows = LedgerWeightEntry.merging([], entries).filter { $0.day <= today }.sorted { $0.day < $1.day }
            .compactMap { entry in YouDates.date(entry.day).flatMap { $0 >= start ? (entry, $0) : nil } }
        let span = max(end.timeIntervalSince(start), 1)
        func x(_ date: Date) -> Double { 6 + date.timeIntervalSince(start) / span * (width - 12) }
        let kgs = rows.map(\.0.kg)
        let low = (kgs.min() ?? 0) - 0.35, high = (kgs.max() ?? 0) + 0.35
        func y(_ value: Double) -> Double { 8 + (high - value) / max(high - low, 0.0001) * (height - 34) }
        var ema: Double?
        points = rows.map { entry, date in
            let next = ema.map { $0 + 0.4 * (entry.kg - $0) } ?? entry.kg
            ema = next
            return Point(x: x(date), y: y(entry.kg), trendY: y(next), day: entry.day, kg: entry.kg)
        }
        var marks: [Tick] = []
        if months == 1 {
            for back in [21, 14, 7] {
                if let date = c.date(byAdding: .day, value: -back, to: end) {
                    marks.append(Tick(x: x(date), label: YouFormat.dayMonth(YouDates.string(date), locale: locale), centered: true))
                }
            }
        } else {
            var comps = c.dateComponents([.year, .month], from: start)
            comps.day = 1
            var month = c.date(from: comps).flatMap { c.date(byAdding: .month, value: 1, to: $0) }
            while let m = month, m <= end {
                marks.append(Tick(x: x(m), label: YouFormat.calendar(locale).shortMonthSymbols[c.component(.month, from: m) - 1], centered: false))
                month = c.date(byAdding: .month, value: 1, to: m)
            }
        }
        ticks = marks
    }

    public func accessibilityLabel(l10n: BakerLocalization = BakerLocalization()) -> String {
        guard let first = points.first, let last = points.last else { return l10n.text("s10.noWeight") }
        return l10n.text("s10.weightChart", values: ["from": YouFormat.kg(first.kg), "to": YouFormat.kg(last.kg)])
    }
}

/// The selected reading and the six weigh-ins immediately preceding its date.
public struct WeighInPreview: Equatable, Sendable {
    public struct Point: Equatable, Sendable { public let x: Double; public let y: Double; public let label: String }
    public let width: Double = 362
    public let height: Double = 150
    public let past: [Point]
    public let selected: Point
    public let previous: LedgerWeightEntry?
    public let reading: Double

    public init(entries: [LedgerWeightEntry], today: String, selectedDay: String? = nil, reading: Double, locale: Locale = .current, l10n: BakerLocalization = BakerLocalization()) {
        self.reading = reading
        let day = selectedDay ?? today
        let before = LedgerWeightEntry.merging([], entries).filter { $0.day < day }.sorted { $0.day < $1.day }.suffix(6)
        previous = before.last
        let kgs = before.map(\.kg)
        let low = (kgs.min() ?? reading) - 0.8, high = (kgs.max() ?? reading) + 0.7
        let width = 362.0, height = 150.0, step = (width - 40) / 6
        func y(_ kg: Double) -> Double { 12 + (high - max(low, min(high, kg))) / (high - low) * (height - 40) }
        past = before.enumerated().map { Point(x: 12 + Double($0.offset) * step, y: y($0.element.kg), label: YouFormat.dayMonth($0.element.day, locale: locale)) }
        selected = Point(x: 12 + Double(before.count) * step, y: y(reading), label: day == today ? l10n.text("training.today") : YouFormat.dayMonth(day, locale: locale))
    }

    public var direction: WeightDirection { WeightDirection(reading - (previous?.kg ?? reading)) }
    /// Signed change from the last entry before the selected date.
    public func delta(l10n: BakerLocalization = BakerLocalization(), locale: Locale = .current) -> String? {
        guard let previous else { return nil }
        return YouFormat.weightChange(to: reading, since: previous, locale: locale, l10n: l10n)
    }

    public static func prefill(on day: String, profile: Profile) -> Double {
        let kg = profile.weightEntries?.filter { $0.day <= day }.max { $0.day < $1.day }?.kg ?? profile.weightKg
        // A skipped diary (D1) has no weight yet: open on setup's default, never on 0 kg.
        guard kg > 0 else { return OnboardingDraft.defaultWeightKg }
        return (kg * 10).rounded() / 10
    }

    /// A day keeps one weigh-in. Targets are untouched.
    public static func saving(_ reading: Double, on day: String, to profile: Profile, at time: Date = Date()) -> Profile {
        var updated = profile
        let entries = profile.weightEntries ?? []
        let latest = entries.filter { $0.day == day }.map(\.updatedAt).max()
        let stamp = max(time, latest?.addingTimeInterval(0.001) ?? time)
        updated.weightEntries = LedgerWeightEntry.merging(entries, [LedgerWeightEntry(day: day, kg: reading, updatedAt: stamp)])
        return updated
    }
}

/// The You month of training: a dot a day, filled when trained, half-filled while today's session runs.
public struct TrainingMonth: Equatable, Sendable {
    public enum State: String, Equatable, Sendable { case rest, trained, underway, today, future }
    public struct Cell: Equatable, Identifiable, Sendable {
        public var id: String { day }
        public let day: String
        public let number: Int
        public let state: State
        public let accessibilityLabel: String
    }
    public let name: String
    public let leadingBlanks: Int
    public let cells: [Cell]
    public let sessions: Int

    public init(history: YouHistory, today: String, timeZone: TimeZone = .current, l10n: BakerLocalization = BakerLocalization(), locale: Locale = .current) {
        let month = String(today.prefix(7))
        let name = YouFormat.monthName(today, locale: locale)
        self.name = name
        sessions = history.trainingCount(month: month, timeZone: timeZone)
        guard let first = YouDates.date(month + "-01"), let range = YouDates.calendar.range(of: .day, in: .month, for: first) else {
            leadingBlanks = 0; cells = []; return
        }
        leadingBlanks = (YouDates.calendar.component(.weekday, from: first) + 5) % 7
        let activeDay = history.active.map { LedgerDay.string(for: $0.startedAt, timeZone: timeZone) }
        let done = Set(history.workouts.map { LedgerDay.string(for: $0.startedAt, timeZone: timeZone) })
        cells = range.map { number in
            let day = String(format: "%@-%02d", month, number)
            let state: State = day > today ? .future
                : day == today ? (activeDay == today ? .underway : done.contains(day) ? .trained : .today)
                : done.contains(day) ? .trained : .rest
            let base = "\(number) \(name)"
            let label = switch state {
            case .trained: base + l10n.text("s10.dayTrained")
            case .underway: base + l10n.text("s10.dayUnderway")
            default: base
            }
            return Cell(day: day, number: number, state: state, accessibilityLabel: label)
        }
    }
}

/// The Calendar's month paging, over `yyyy-MM` keys. It opens on today's month and stops there:
/// a later month has no days to show.
public enum CalendarPaging {
    public static func month(containing day: String) -> String { String(day.prefix(7)) }
    public static func adding(_ months: Int, to month: String) -> String {
        guard let first = YouDates.date(month + "-01"),
              let shifted = YouDates.calendar.date(byAdding: .month, value: months, to: first) else { return month }
        return self.month(containing: YouDates.string(shifted))
    }
    public static func canPageForward(from month: String, today: String) -> Bool { month < self.month(containing: today) }
}
