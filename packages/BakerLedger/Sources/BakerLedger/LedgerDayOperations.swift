import Foundation

/// A day copy keeps the local wall clock. A row logged to today uses the tap time.
public enum MealCopyDestination: Sendable {
    case day(Date)
    case now
}

public enum LedgerDayOperations {
    public static func moved(_ meal: LedgerMeal, to date: Date, now: Date, timeZone: TimeZone = .current) throws -> LedgerMeal {
        guard date <= now else { throw LedgerError.invalidMeal("future meal time") }
        var moved = meal
        moved.day = LedgerDay.string(for: date, timeZone: timeZone)
        moved.createdAt = date
        moved.updatedAt = now
        return moved
    }

    public static func copied(_ meal: LedgerMeal, id: String, to destination: MealCopyDestination,
                              now: Date, timeZone: TimeZone = .current) throws -> LedgerMeal {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let timestamp: Date
        switch destination {
        case .now:
            guard meal.day < LedgerDay.string(for: now, timeZone: timeZone) else {
                throw LedgerError.invalidMeal("only a past meal can be logged to today")
            }
            timestamp = now
        case let .day(date):
            guard calendar.startOfDay(for: date) <= now else { throw LedgerError.invalidMeal("future day") }
            let clock = calendar.dateComponents([.hour, .minute, .second], from: meal.createdAt)
            guard let hour = clock.hour, let minute = clock.minute, let second = clock.second,
                  let interval = calendar.dateInterval(of: .day, for: date) else { throw LedgerError.invalidMeal("invalid day") }
            let time = calendar.date(bySettingHour: hour, minute: minute, second: second, of: date,
                                       matchingPolicy: .nextTime)
            let lastMinute = interval.end.addingTimeInterval(-60)
            timestamp = min(time.flatMap { interval.start <= $0 && $0 < interval.end ? $0 : nil } ?? lastMinute, now)
        }
        let day = LedgerDay.string(for: timestamp, timeZone: timeZone)
        guard day != meal.day else { throw LedgerError.invalidMeal("same day") }
        return meal.copiedAsNewEntry(id: id, day: day, createdAt: timestamp, updatedAt: now)
    }
}

extension LedgerStore {
    @discardableResult
    public func moveMeal(_ expected: LedgerMeal, to date: Date, now: Date = Date(), timeZone: TimeZone = .current) throws -> LedgerMeal {
        let moved = try LedgerDayOperations.moved(expected, to: date, now: now, timeZone: timeZone)
        return try save(moved, ifStoredIs: expected)
    }

    @discardableResult
    public func logToday(mealID: String, newID: String, now: Date = Date(), timeZone: TimeZone = .current) throws -> LedgerMeal {
        guard let source = meal(id: mealID) else { throw LedgerError.mealNotFound(mealID) }
        return try insert(LedgerDayOperations.copied(source, id: newID, to: .now, now: now, timeZone: timeZone))
    }

    /// Keep batchID and now together across retries. Compare the entire batch before a single commit.
    @discardableResult
    public func copyDay(_ source: String, to destination: Date, batchID: String, now: Date = Date(),
                        timeZone: TimeZone = .current) throws -> [LedgerMeal] {
        let originals = meals(on: source)
        guard !originals.isEmpty else { throw LedgerError.invalidMeal("empty day") }
        let copies = try originals.enumerated().map { index, original in
            let copy = try LedgerDayOperations.copied(original, id: "\(batchID)-\(index)", to: .day(destination),
                                                      now: now, timeZone: timeZone)
            return try Self.validated(copy)
        }
        var next = snapshot()
        let ids = Set(copies.map(\.id))
        for copy in copies {
            guard next.deletedMeals[copy.id] == nil else { throw LedgerError.mealDeleted(copy.id) }
            if let photo = copy.photo, !storedPhotoMatches(photo) { throw LedgerError.invalidPhoto(photo.fileName) }
        }
        let existing = next.meals.filter { ids.contains($0.id) }
        if !existing.isEmpty {
            guard existing == copies else { throw LedgerError.mealConflict(batchID) }
            return existing
        }
        next.meals.append(contentsOf: copies)
        try commit(next)
        return copies
    }
}
