import Foundation
import XCTest
import BakerNutrition
@testable import BakerLedger

final class RecipeSchemaTests: XCTestCase {
    private func existingDiary() -> LedgerDocument {
        var profile = sampleProfile()
        profile.goal = "lose"
        profile.weeklyWeightChangeKg = -0.6
        let date = profile.updatedAt
        let food = LedgerFood(id: "custom:oats", name: "Oats", source: .user, nutrients: .init([.fiber: 8]),
                              createdAt: date, updatedAt: date)
        var diary = LedgerDocument(profile: profile, meals: [sampleMeal()], deletedMeals: ["removed": date],
                                   preferences: ["theme": "light"], customFoods: [food])
        diary.deletedCustomFoods = ["custom:removed": date]
        diary.training.deletedIDs["routine-removed"] = date
        return diary
    }

    private func schema8(_ diary: LedgerDocument) throws -> [String: Any] {
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: LedgerCoding.encoder().encode(diary)) as? [String: Any])
        object["schemaVersion"] = 8
        object["recipes"] = nil
        object["deletedRecipes"] = nil
        return object
    }

    private func writeBackup(_ document: [String: Any], to url: URL) throws {
        let manifest: [String: Any] = ["format": LedgerArchive.format, "formatVersion": 1,
                                       "exportedAt": "2026-10-14T12:00:00.000Z", "document": document]
        let data = try JSONSerialization.data(withJSONObject: manifest)
        try StoredZip.write(to: url, entries: [{ .init(name: LedgerArchive.documentEntry, data: data) }])
    }

    func testSchema8DiaryOpensWithEmptyRecipesAndPreservesAllOtherValuesOnSave() async throws {
        XCTAssertEqual(LedgerDocument.currentSchemaVersion, 9)
        let expected = existingDiary()
        let directory = try temporaryDirectory()
        let file = directory.appendingPathComponent(LedgerStore.documentName)
        let bytes = try JSONSerialization.data(withJSONObject: schema8(expected))
        try bytes.write(to: file)
        let store = try LedgerStore(directory: directory)
        let opened = await store.snapshot()
        XCTAssertEqual(opened, expected)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        try await store.setPreference("units", to: "metric")
        let saved = try LedgerCoding.decoder().decode(LedgerDocument.self, from: Data(contentsOf: file))
        var expectedAfterSave = expected
        expectedAfterSave.preferences["units"] = "metric"
        XCTAssertEqual(saved, expectedAfterSave)
    }

    func testFormat1BackupWithSchema8DocumentImportsWithoutDataLoss() async throws {
        XCTAssertEqual(LedgerArchive.currentFormatVersion, 1)
        let expected = existingDiary()
        let directory = try temporaryDirectory()
        let url = directory.appendingPathComponent("older.bakerbackup")
        try writeBackup(schema8(expected), to: url)
        let store = try LedgerStore(directory: directory)
        try await store.importArchive(at: url)
        let imported = await store.snapshot()
        XCTAssertEqual(imported, expected)
    }

    func testSchema10OnDiskIsRefusedOnOpenAndOnWriteAfterOpening() async throws {
        let directory = try temporaryDirectory()
        let file = directory.appendingPathComponent(LedgerStore.documentName)
        let store = try LedgerStore(directory: directory)
        let newer = Data(#"{"schemaVersion":10,"futureField":true}"#.utf8)
        try newer.write(to: file)
        XCTAssertThrowsError(try LedgerStore(directory: directory)) {
            XCTAssertEqual($0 as? LedgerError, .newerSchema(found: 10, supported: 9))
        }
        do {
            try await store.setPreference("theme", to: "dark")
            XCTFail("overwrote a schema 10 diary")
        } catch { XCTAssertEqual(error as? LedgerError, .newerSchema(found: 10, supported: 9)) }
        XCTAssertEqual(try Data(contentsOf: file), newer)
        let current = await store.snapshot()
        XCTAssertEqual(current, .empty)
    }

    func testSchema10InFormat1ArchiveIsRefusedBeforeMerge() async throws {
        let directory = try temporaryDirectory()
        let file = directory.appendingPathComponent(LedgerStore.documentName)
        let store = try LedgerStore(directory: directory)
        try await store.save(sampleMeal())
        let before = try Data(contentsOf: file)
        let url = directory.appendingPathComponent("newer.bakerbackup")
        try writeBackup(["schemaVersion": 10], to: url)
        do {
            try await store.importArchive(at: url)
            XCTFail("imported a schema 10 diary")
        } catch { XCTAssertEqual(error as? LedgerArchiveError, .newerFormat(found: 10, supported: 9)) }
        XCTAssertEqual(try Data(contentsOf: file), before)
    }

    func testRepeatCreatesIndependentItemsAndClearsOnlyImportCalculatorAndLegacyRevision() async throws {
        let store = try LedgerStore(directory: try temporaryDirectory())
        let now = date("2026-10-11T15:00:00.000Z")
        for calculator: LedgerProvenance.Calculator in [.imported, .device, .legacyServer, .userEntered] {
            var original = sampleMeal(id: calculator.rawValue)
            original.provenance.calculator = calculator
            original.provenance.legacyRevision = "previous"
            try await store.save(original)
            let copy = try await store.repeatMeal(id: original.id, newID: "repeat-" + original.id, day: "2026-10-11", loggedAt: now)
            XCTAssertEqual(copy.createdAt, now)
            XCTAssertEqual(copy.updatedAt, now)
            XCTAssertEqual(copy.items.map(\.id), [copy.id + "-0"])
            var provenance = original.provenance
            provenance.legacyRevision = nil
            if calculator == .imported { provenance.calculator = .userEntered }
            XCTAssertEqual(copy.provenance, provenance)
            let storedOriginal = await store.meal(id: original.id)
            XCTAssertEqual(storedOriginal, original)
        }
    }

    func testTypedImportProvenanceSurvivesFileAndBackupRoundTrips() async throws {
        let directory = try temporaryDirectory()
        let store = try LedgerStore(directory: directory)
        var meal = sampleMeal()
        meal.source = "manual"
        meal.mealType = "snack"
        meal.provenance = LedgerProvenance(calculator: .imported)
        try await store.save(meal)
        let food = LedgerFood(id: "custom:oats", name: "Oats", source: .imported, nutrients: .init([.energy: 400]),
                              createdAt: meal.createdAt, updatedAt: meal.updatedAt)
        try await store.upsertCustomFood(food)
        let reopened = try LedgerStore(directory: directory)
        let url = directory.appendingPathComponent("imported.bakerbackup")
        try await reopened.export(to: url)
        let other = try LedgerStore(directory: try temporaryDirectory())
        try await other.importArchive(at: url)
        let restored = await other.snapshot()
        XCTAssertEqual(restored.meals, [meal])
        XCTAssertEqual(restored.customFoods, [food])
    }
}
