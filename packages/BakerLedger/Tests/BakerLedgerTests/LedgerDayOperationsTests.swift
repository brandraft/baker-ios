import XCTest
@testable import BakerLedger

final class LedgerDayOperationsTests: XCTestCase {
    let utc = TimeZone(secondsFromGMT: 0)!
    let now = date("2026-10-11T06:00:00.000Z")

    func testMoveUpdatesBothDayTotalsAndGuardsTheSnapshot() async throws {
        let store = try LedgerStore(directory: temporaryDirectory())
        let yesterday = date("2026-10-09T22:30:00.000Z")
        for itemless in [false, true] {
            var meal = sampleMeal(id: String(itemless))
            if itemless { meal.items = [] }
            let original = try await store.save(meal)
            let moved = try await store.moveMeal(original, to: yesterday, now: now, timeZone: utc)
            XCTAssertEqual(moved.items, original.items)
            XCTAssertEqual(moved.id, original.id)
            XCTAssertEqual(moved.createdAt, yesterday)
            XCTAssertEqual(moved.updatedAt, now)
            do {
                _ = try await store.moveMeal(original, to: now, now: now, timeZone: utc)
                XCTFail("stale move succeeded")
            } catch LedgerError.mealConflict {}
        }
        let old = await store.meals(on: "2026-10-10")
        let new = await store.meals(on: "2026-10-09")
        XCTAssertTrue(old.isEmpty)
        XCTAssertEqual(new.reduce(0) { $0 + $1.totals.calories }, 1190)
    }

    func testCopiesOfAnImportedMealAreOrdinaryEntries() async throws {
        let store = try LedgerStore(directory: temporaryDirectory())
        var imported = sampleMeal(id: "mf1-abc")
        imported.provenance.calculator = .imported
        let original = try await store.save(imported)
        let copies = try await store.copyDay("2026-10-10", to: now, batchID: "copy", now: now, timeZone: utc)
        let single = try await store.logToday(mealID: original.id, newID: "today", now: now, timeZone: utc)
        for copy in copies + [single] {
            XCTAssertEqual(copy.provenance.calculator, .userEntered)
            XCTAssertFalse(copy.id.hasPrefix("mf1-"))
            XCTAssertEqual(copy.totals, original.totals)
        }
        let source = await store.meal(id: original.id)
        XCTAssertEqual(source?.provenance.calculator, .imported)
    }

    func testCopyAppendsOnceKeepsSourceAndClampsToNow() async throws {
        let store = try LedgerStore(directory: temporaryDirectory())
        let photo = try await store.storePhoto(jpegBytes, contentType: "image/jpeg")
        var first = sampleMeal(id: "early", photo: photo)
        first.createdAt = date("2026-10-10T03:00:00.000Z")
        let early = try await store.save(first)
        let late = try await store.save(sampleMeal(id: "late"))
        let other = try await store.save(sampleMeal(id: "existing", day: "2026-10-11"))
        for _ in 0..<2 {
            let copies = try await store.copyDay("2026-10-10", to: now, batchID: "batch", now: now, timeZone: utc)
            XCTAssertEqual(copies.map(\.id), ["batch-0", "batch-1"])
            XCTAssertEqual(copies[0].createdAt, date("2026-10-11T03:00:00.000Z"))
            XCTAssertEqual(copies[1].createdAt, now)
            XCTAssertEqual(copies[0].photo, early.photo)
            XCTAssertEqual(copies[0].items[0].id, "batch-0-0")
        }
        let source = await store.meals(on: "2026-10-10")
        let destination = await store.meals(on: "2026-10-11")
        XCTAssertEqual(source, [early, late])
        XCTAssertEqual(destination.count, 3)
        XCTAssertTrue(destination.contains(other))
        let single = try await store.logToday(mealID: early.id, newID: "single", now: now, timeZone: utc)
        XCTAssertEqual(single.createdAt, now)
        XCTAssertEqual(single.items[0].id, "single-0")
    }

    func testInvalidDestinationOrConflictingBatchWritesNothing() async throws {
        let store = try LedgerStore(directory: temporaryDirectory())
        let original = try await store.save(sampleMeal(id: "first"))
        try await store.save(sampleMeal(id: "second"))
        try await store.save(sampleMeal(id: "collision-1", day: "2026-10-11"))
        let before = await store.snapshot()
        let cases: [(String, Date, String, LedgerError)] = [
            (original.day, original.createdAt, "same", .invalidMeal("same day")),
            (original.day, now.addingTimeInterval(86400), "future", .invalidMeal("future day")),
            (original.day, now, "collision", .mealConflict("collision")),
            ("2026-10-01", now, "empty", .invalidMeal("empty day"))
        ]
        for (source, destination, batch, expected) in cases {
            do {
                _ = try await store.copyDay(source, to: destination, batchID: batch, now: now, timeZone: utc)
                XCTFail("invalid copy succeeded")
            } catch { XCTAssertEqual(error as? LedgerError, expected) }
        }
        do {
            _ = try await store.logToday(mealID: "collision-1", newID: "again", now: now, timeZone: utc)
            XCTFail("logged today's meal again")
        } catch { XCTAssertEqual(error as? LedgerError, .invalidMeal("only a past meal can be logged to today")) }
        do {
            _ = try await store.moveMeal(original, to: now.addingTimeInterval(60), now: now, timeZone: utc)
            XCTFail("future move succeeded")
        } catch { XCTAssertEqual(error as? LedgerError, .invalidMeal("future meal time")) }
        let after = await store.snapshot()
        XCTAssertEqual(before, after)
    }

    func testDeletingCopyPreservesOriginalPhotoAndRefusesTombstonedBatch() async throws {
        let store = try LedgerStore(directory: temporaryDirectory())
        let photo = try await store.storePhoto(jpegBytes, contentType: "image/jpeg")
        let source = try await store.save(sampleMeal(id: "source", photo: photo))
        try await store.copyDay(source.day, to: now, batchID: "snapshot", now: now, timeZone: utc)
        try await store.deleteMeal(id: "snapshot-0", at: now)
        XCTAssertEqual(try Data(contentsOf: store.photoURL(for: photo)), jpegBytes)
        do {
            try await store.copyDay(source.day, to: now, batchID: "snapshot", now: now, timeZone: utc)
            XCTFail("deleted copy was recreated")
        } catch { XCTAssertEqual(error as? LedgerError, .mealDeleted("snapshot-0")) }
        let meals = await store.snapshot().meals
        XCTAssertEqual(meals, [source])
    }

    func testLocalTimesAcrossDSTAndMidnight() throws {
        // New York skips 02:30 in March and repeats 01:30 in November.
        // Nuuk skips the final hour of March 30. The last valid local minute is 22:59.
        let cases = [
            ("America/New_York", "2024-03-09T07:30", "2024-03-10", "2024-03-10T07:00", 3, 0),
            ("America/New_York", "2024-11-02T05:30", "2024-11-03", "2024-11-03T05:30", 1, 30),
            ("America/Nuuk", "2024-03-30T01:30", "2024-03-30", "2024-03-31T00:59", 22, 59),
            ("America/New_York", "2024-03-09T05:00", "2024-03-10", "2024-03-10T05:00", 0, 0)
        ]
        for (zone, original, day, instant, hour, minute) in cases {
            let tz = try XCTUnwrap(TimeZone(identifier: zone))
            var source = sampleMeal(id: "source")
            source.createdAt = date(original + ":00.000Z")
            source.day = LedgerDay.string(for: source.createdAt, timeZone: tz)
            let expected = date(instant + ":00.000Z")
            let copy = try LedgerDayOperations.copied(source, id: "copy", to: .day(date(day + "T12:00:00.000Z")), now: now, timeZone: tz)
            XCTAssertEqual(copy.day, day)
            XCTAssertEqual(copy.createdAt, expected)
            let moved = try LedgerDayOperations.moved(source, to: expected, now: now, timeZone: tz)
            XCTAssertEqual(moved.day, day)
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = tz
            XCTAssertEqual(calendar.dateComponents([.hour, .minute], from: moved.createdAt), DateComponents(hour: hour, minute: minute))
            XCTAssertEqual(LedgerDay.string(for: moved.createdAt, timeZone: tz), day)
            XCTAssertEqual(moved.createdAt, expected)
        }
    }
}
