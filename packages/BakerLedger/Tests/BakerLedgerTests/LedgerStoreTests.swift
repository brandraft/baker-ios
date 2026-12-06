import Foundation
import XCTest
import BakerNutrition
@testable import BakerLedger

final class LedgerStoreTests: XCTestCase {
    func testProfileAndPreferencesCommitTogetherAndPreserveDiary() async throws {
        let directory = try temporaryDirectory()
        let store = try LedgerStore(directory: directory)
        try await store.save(sampleMeal())
        try await store.setPreference("unrelated", to: "retained")
        try await store.saveProfile(sampleProfile(), preferences: ["units": "metric", "theme": "dark"])

        let reopened = try LedgerStore(directory: directory)
        let saved = await reopened.snapshot()
        XCTAssertEqual(saved.profile?.name, sampleProfile().name)
        XCTAssertEqual(saved.preferences, ["units": "metric", "theme": "dark", "unrelated": "retained"])
        XCTAssertEqual(saved.meals.map(\.id), ["meal-1"])

        // Force the atomic write to fail: no partial preference changes may
        // become visible in memory, even if the caller retries later.
        let documentURL = directory.appendingPathComponent("ledger.json")
        try FileManager.default.removeItem(at: documentURL)
        try FileManager.default.createDirectory(at: documentURL, withIntermediateDirectories: true)
        do {
            try await store.saveProfile(sampleProfile(), preferences: ["units": "imperial", "theme": "light"])
            XCTFail("reported success when persistence failed")
        } catch {}
        let afterFailure = await store.snapshot()
        XCTAssertEqual(afterFailure, saved)
    }

    func testExplicitUndoRestoresPhotoAndRepeatHasIndependentIdentity() async throws {
        let store = try LedgerStore(directory: try temporaryDirectory())
        let photo = try await store.storePhoto(jpegBytes, contentType: "image/jpeg")
        let original = try await store.save(sampleMeal(photo: photo))
        let now = date("2026-10-11T10:00:00.000Z")
        let receipt = try await store.deleteForUndo(id: original.id, at: now)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.photoURL(for: photo).path))
        let restored = try await store.restore(receipt)
        var expected = original
        expected.updatedAt = restored.updatedAt
        XCTAssertGreaterThan(restored.updatedAt, now)
        XCTAssertEqual(restored, expected)
        XCTAssertEqual(try Data(contentsOf: store.photoURL(for: photo)), jpegBytes)
        let copy = try await store.repeatMeal(id: restored.id, newID: "repeat", day: "2026-10-11", loggedAt: now)
        XCTAssertEqual(copy.totals, original.totals)
        XCTAssertEqual(copy.photo, original.photo)
        XCTAssertEqual(copy.id, "repeat")
        XCTAssertEqual(copy.day, "2026-10-11")
        do {
            _ = try await store.restore(receipt)
            XCTFail("a consumed receipt was accepted")
        } catch LedgerError.mealConflict {}
    }

    func testDiaryPersistsAcrossReopen() async throws {
        let directory = try temporaryDirectory()
        let store = try LedgerStore(directory: directory)
        let photo = try await store.storePhoto(jpegBytes, contentType: "image/jpeg")
        try await store.save(sampleMeal(photo: photo))
        try await store.save(sampleMeal(id: "meal-2", day: "2026-10-09"))
        try await store.saveProfile(sampleProfile())
        try await store.setPreference("units", to: "imperial")

        let reopened = try LedgerStore(directory: directory)
        let reopenedDocument = await reopened.snapshot()
        let originalDocument = await store.snapshot()
        XCTAssertEqual(reopenedDocument, originalDocument)
        let today = await reopened.meals(on: "2026-10-10")
        XCTAssertEqual(today.map(\.id), ["meal-1"])
        XCTAssertEqual(try Data(contentsOf: reopened.photoURL(for: photo)), jpegBytes)
    }

    func testEditReplacesAndDeleteIsFinal() async throws {
        let store = try LedgerStore(directory: try temporaryDirectory())
        try await store.save(sampleMeal())
        try await store.save(sampleMeal(updatedAt: "2026-10-10T09:00:00.000Z", calories: 450))
        let edited = await store.meal(id: "meal-1")
        XCTAssertEqual(edited?.totals.calories, 450)
        let count = await store.snapshot().meals.count
        XCTAssertEqual(count, 1)

        try await store.deleteMeal(id: "meal-1", at: date("2026-10-10T10:00:00.000Z"))
        let deleted = await store.meal(id: "meal-1")
        XCTAssertNil(deleted)
        do {
            try await store.save(sampleMeal())
            XCTFail("a deleted meal was saved again")
        } catch {
            XCTAssertEqual(error as? LedgerError, .mealDeleted("meal-1"))
        }
    }

    func testDeletingTheLastMealUsingAPhotoRemovesTheFile() async throws {
        let store = try LedgerStore(directory: try temporaryDirectory())
        let photo = try await store.storePhoto(jpegBytes, contentType: "image/jpeg")
        try await store.save(sampleMeal(photo: photo))
        try await store.deleteMeal(id: "meal-1")
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.photoURL(for: photo).path))
    }

    func testUndoDeletionRestoresMealItemsAndPhoto() async throws {
        let store = try LedgerStore(directory: try temporaryDirectory())
        let photo = try await store.storePhoto(jpegBytes, contentType: "image/jpeg")
        let meal = try await store.save(sampleMeal(photo: photo))
        let receipt = try await store.deleteForUndo(id: meal.id, at: date("2026-10-10T10:00:00.000Z"))
        let returned = try await store.restore(receipt)
        let restored = await store.meal(id: meal.id)
        XCTAssertEqual(restored, returned)
        var expected = meal
        expected.updatedAt = returned.updatedAt
        XCTAssertEqual(restored, expected)
        XCTAssertEqual(restored?.items, meal.items)
        XCTAssertEqual(try Data(contentsOf: store.photoURL(for: photo)), jpegBytes)
        do {
            _ = try await store.restore(receipt)
            XCTFail("a receipt can only be used once")
        } catch LedgerError.mealConflict(meal.id) {}
    }

    func testStoredPhotoSurvivesCleanupUntilItsMealIsSaved() async throws {
        let store = try LedgerStore(directory: try temporaryDirectory())
        try await store.save(sampleMeal(id: "other"))
        let photo = try await store.storePhoto(jpegBytes, contentType: "image/jpeg")
        // Another task deletes a meal (which runs cleanup) before this meal is saved.
        try await store.deleteMeal(id: "other")
        try await store.save(sampleMeal(photo: photo))
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.photoURL(for: photo).path))
    }

    func testRejectsInvalidMeals() async throws {
        let store = try LedgerStore(directory: try temporaryDirectory())
        var badDay = sampleMeal()
        badDay.day = "2026-02-30"
        var duplicateItems = sampleMeal()
        duplicateItems.items += duplicateItems.items
        var negative = sampleMeal()
        negative.totals.calories = -1
        let missingPhoto = sampleMeal(photo: LedgerPhoto(sha256: String(repeating: "0", count: 64), contentType: "image/jpeg", byteCount: 1))
        var wrongSize = try await store.storePhoto(jpegBytes, contentType: "image/jpeg")
        wrongSize.byteCount += 1
        let wrongSizePhoto = sampleMeal(photo: wrongSize)

        for meal in [badDay, duplicateItems, negative, missingPhoto, wrongSizePhoto] {
            do {
                try await store.save(meal)
                XCTFail("accepted invalid meal")
            } catch {}
        }
        let count = await store.snapshot().meals.count
        XCTAssertEqual(count, 0)
    }

    func testNewerSchemaOnDiskIsNotOpenedOrOverwritten() throws {
        let directory = try temporaryDirectory()
        let newer = Data(#"{"schemaVersion":99,"meals":[],"futureField":true}"#.utf8)
        try newer.write(to: directory.appendingPathComponent("ledger.json"))
        XCTAssertThrowsError(try LedgerStore(directory: directory)) { error in
            XCTAssertEqual(error as? LedgerError, .newerSchema(found: 99, supported: LedgerDocument.currentSchemaVersion))
        }
        XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent("ledger.json")), newer)
    }

    func testExistingButUnreadableLedgerIsNotReplaced() throws {
        let directory = try temporaryDirectory()
        // A directory in place of the file makes the read fail the way a locked file would.
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("ledger.json"), withIntermediateDirectories: true)
        XCTAssertThrowsError(try LedgerStore(directory: directory)) { error in
            guard case .unreadableLedger? = error as? LedgerError else { return XCTFail("unexpected \(error)") }
        }
    }

    func testCorruptLedgerIsReportedNotReplaced() throws {
        let directory = try temporaryDirectory()
        try Data("{not json".utf8).write(to: directory.appendingPathComponent("ledger.json"))
        XCTAssertThrowsError(try LedgerStore(directory: directory))
    }

    func testTimestampsRoundTripExactly() async throws {
        let directory = try temporaryDirectory()
        let store = try LedgerStore(directory: directory)
        var meal = sampleMeal()
        meal.updatedAt = Date(timeIntervalSince1970: 1_791_000_000.123456)
        let saved = try await store.save(meal)
        let reopened = try LedgerStore(directory: directory)
        let loaded = await reopened.meal(id: "meal-1")
        XCTAssertEqual(loaded?.updatedAt, saved.updatedAt)
    }

    func testLedgerDayUsesGregorianCalendarInTheGivenTimeZone() {
        let instant = date("2026-10-09T21:30:00.000Z")
        XCTAssertEqual(LedgerDay.string(for: instant, timeZone: TimeZone(identifier: "Asia/Dubai")!), "2026-10-10")
        XCTAssertEqual(LedgerDay.string(for: instant, timeZone: TimeZone(identifier: "UTC")!), "2026-10-09")
        XCTAssertTrue(LedgerDay.isValid("2028-02-29"))
        XCTAssertFalse(LedgerDay.isValid("2026-13-01"))
        XCTAssertFalse(LedgerDay.isValid("2026-1-01"))
        for signed in ["2026-+1-01", "2026-01-+1", "+202-01-01", "2026-01--1"] {
            XCTAssertFalse(LedgerDay.isValid(signed), signed)
        }
    }

    func testEraseAllDataClearsDiaryAndPreservesRequestedPreferences() async throws {
        let directory = try temporaryDirectory()
        let store = try LedgerStore(directory: directory)
        let photo = try await store.storePhoto(Data([0xFF, 0xD8, 0xFF, 0xE0]), contentType: "image/jpeg")
        var meal = sampleMeal()
        meal.photo = photo
        _ = try await store.save(meal)
        try await store.setPreference("theme", to: "dark")
        var training = TrainingState()
        training.weightUnit = .pounds
        try await store.saveTraining(training)

        try await store.eraseAllData(preservingPreferences: ["appSettings": "{}"])

        let snapshot = await store.snapshot()
        XCTAssertTrue(snapshot.meals.isEmpty)
        XCTAssertTrue(snapshot.deletedMeals.isEmpty)
        XCTAssertNil(snapshot.profile)
        XCTAssertEqual(snapshot.training.weightUnit, .pounds)
        XCTAssertEqual(snapshot.preferences, ["appSettings": "{}"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.photoURL(for: photo).path))

        let reopened = try LedgerStore(directory: directory)
        let reloaded = await reopened.snapshot()
        XCTAssertTrue(reloaded.meals.isEmpty)
        XCTAssertEqual(reloaded.preferences, ["appSettings": "{}"])
    }
}
