import Foundation
import XCTest
import BakerNutrition
@testable import BakerLedger

final class ProfileHistoryTests: XCTestCase {
    private func legacy(_ profile: LedgerProfile, createdAt: Date? = nil) throws -> Data {
        var object = try JSONSerialization.jsonObject(with: LedgerCoding.encoder().encode(LedgerDocument(profile: profile))) as! [String: Any]
        object["schemaVersion"] = 6
        var record = object["profile"] as! [String: Any]
        for key in ["calorieTargetCustomised", "suggestedCalorieGoal", "weightEntries", "createdAt"] { record[key] = nil }
        if let createdAt { record["createdAt"] = ISO8601DateFormatter().string(from: createdAt) }
        object["profile"] = record
        return try JSONSerialization.data(withJSONObject: object)
    }
    func testV6MigrationInfersTargetAndSeedsCreationOrMigrationDay() throws {
        let now = Date(); let year = Calendar(identifier: .gregorian).component(.year, from: now)
        var profile = sampleProfile()
        let terms = EnergyGoalTerms.storedProfile(gender: profile.gender, birthYear: profile.birthYear, heightCm: profile.heightCm, weightKg: profile.weightKg, activity: profile.activityLevel, goal: profile.goal, year: year)!
        for customised in [false, true] {
            profile.calorieGoal = terms.target + (customised ? 100 : 0)
            let seeded = try LedgerStore.decodeDocument(legacy(profile, createdAt: date("2026-03-03T12:00:00.000Z")))
            XCTAssertEqual(seeded.schemaVersion, LedgerDocument.currentSchemaVersion)
            XCTAssertEqual(seeded.profile?.calorieTargetCustomised, customised)
            XCTAssertEqual(seeded.profile?.suggestedCalorieGoal, terms.target)
            XCTAssertEqual(seeded.profile?.weightEntries.map(\.day), ["2026-03-03"])
            XCTAssertEqual(seeded.profile?.weightEntries.map(\.kg), [profile.weightKg])
            let migrated = try LedgerStore.decodeDocument(legacy(profile))
            XCTAssertEqual(migrated.profile?.weightEntries.map(\.day), [LedgerDay.string(for: now)])
        }
    }
    func testChangedWeightReplacesSameDayAndRenamePreservesHistory() async throws {
        let directory = try temporaryDirectory(); let store = try LedgerStore(directory: directory)
        var profile = sampleProfile(updatedAt: "2026-10-01T12:00:00.000Z")
        profile.calorieTargetCustomised = true; profile.suggestedCalorieGoal = 2100
        try await store.saveProfile(profile)
        profile.weightKg = 60; profile.updatedAt = date("2026-10-02T12:00:00.000Z")
        try await store.saveProfile(profile)
        profile.weightKg = 59.5; profile.updatedAt = date("2026-10-02T13:00:00.000Z")
        try await store.saveProfile(profile)
        profile.name = "Rename"; profile.updatedAt = date("2026-10-03T12:00:00.000Z")
        try await store.saveProfile(profile)
        let result = await store.profile()
        XCTAssertEqual(result?.weightEntries.map(\.kg), [61, 59.5])
        XCTAssertEqual(result?.createdAt, date("2026-10-01T12:00:00.000Z"))
        XCTAssertEqual(result?.calorieTargetCustomised, true)
        let reopened = try LedgerStore(directory: directory)
        let restored = await reopened.profile(); XCTAssertEqual(result, restored)
        let archive = directory.appendingPathComponent("history.bakerbackup"); try await store.export(to: archive)
        let imported = try LedgerStore(directory: try temporaryDirectory()); try await imported.importArchive(at: archive)
        let roundTrip = await imported.profile(); XCTAssertEqual(roundTrip, result)
    }
    func testVersionSixArchiveUsesSameMigrationAndContainerVersion() async throws {
        let source = try temporaryDirectory(); let url = source.appendingPathComponent("old.bakerbackup")
        let document = try JSONSerialization.jsonObject(with: legacy(sampleProfile(), createdAt: date("2026-03-03T12:00:00.000Z")))
        let manifest: [String: Any] = ["format": LedgerArchive.format, "formatVersion": 1, "exportedAt": "2026-10-14T12:00:00.000Z", "document": document]
        try StoredZip.write(to: url, entries: [{ .init(name: LedgerArchive.documentEntry, data: try JSONSerialization.data(withJSONObject: manifest)) }])
        let store = try LedgerStore(directory: try temporaryDirectory()); try await store.importArchive(at: url)
        let profile = await store.profile(); XCTAssertEqual(profile?.weightEntries.map(\.day), ["2026-03-03"])
        XCTAssertEqual(LedgerArchive.currentFormatVersion, 1)
    }
    func testOldArchiveUnknownWeightDayDoesNotOverwriteTodaysRealEntry() async throws {
        let directory = try temporaryDirectory(); let store = try LedgerStore(directory: directory)
        var current = sampleProfile(); current.weightKg = 50; current.updatedAt = Date()
        try await store.saveProfile(current)
        let document = try JSONSerialization.jsonObject(with: legacy(sampleProfile()))
        let manifest: [String: Any] = ["format": LedgerArchive.format, "formatVersion": 1, "exportedAt": "2026-10-14T12:00:00.000Z", "document": document]
        let url = directory.appendingPathComponent("older.bakerbackup")
        try StoredZip.write(to: url, entries: [{ .init(name: LedgerArchive.documentEntry, data: try JSONSerialization.data(withJSONObject: manifest)) }])
        try await store.importArchive(at: url)
        let profile = await store.profile()
        XCTAssertEqual(profile?.weightKg, 50)
        XCTAssertEqual(profile?.weightEntries.map(\.kg), [50])
    }

    func testLegacySeedKeepsAnAlreadyKnownObservationDay() async throws {
        let directory = try temporaryDirectory(); let store = try LedgerStore(directory: directory)
        let original = sampleProfile(updatedAt: "2026-03-03T12:00:00.000Z")
        try await store.saveProfile(original)
        let before = await store.snapshot()
        let document = try JSONSerialization.jsonObject(with: legacy(original))
        let manifest: [String: Any] = ["format": LedgerArchive.format, "formatVersion": 1, "exportedAt": "2026-10-14T12:00:00.000Z", "document": document]
        let url = directory.appendingPathComponent("same-observation.bakerbackup")
        try StoredZip.write(to: url, entries: [{ .init(name: LedgerArchive.documentEntry, data: try JSONSerialization.data(withJSONObject: manifest)) }])
        try await store.importArchive(at: url)
        let after = await store.snapshot(); XCTAssertEqual(after, before)
    }

    func testInvalidWeightHistoryCannotReplaceDiaryOnSaveOrImport() async throws {
        let directory = try temporaryDirectory(); let store = try LedgerStore(directory: directory)
        try await store.saveProfile(sampleProfile())
        let before = await store.snapshot()
        var invalid = sampleProfile(updatedAt: "2026-10-14T12:00:00.000Z")
        invalid.weightEntries = [LedgerWeightEntry(day: "2026-02-30", kg: 60, updatedAt: invalid.updatedAt)]
        do { try await store.saveProfile(invalid); XCTFail("saved invalid history") } catch { XCTAssertTrue(error is LedgerError) }
        let manifest = LedgerArchive.Manifest(format: LedgerArchive.format, formatVersion: 1, exportedAt: invalid.updatedAt, document: LedgerDocument(profile: invalid))
        let url = directory.appendingPathComponent("invalid.bakerbackup")
        try StoredZip.write(to: url, entries: [{ .init(name: LedgerArchive.documentEntry, data: try LedgerCoding.encoder().encode(manifest)) }])
        do { try await store.importArchive(at: url); XCTFail("imported invalid history") } catch { XCTAssertTrue(error is LedgerArchiveError) }
        let after = await store.snapshot(); XCTAssertEqual(after, before)
    }

    func testFirstProfileWithExplicitHistoricalWeighInDoesNotSynthesizeToday() async throws {
        let directory = try temporaryDirectory()
        let store = try LedgerStore(directory: directory)
        var profile = sampleProfile(updatedAt: "2026-10-14T12:00:00.000Z")
        profile.weightKg = 74.2
        profile.weightEntries = [
            LedgerWeightEntry(day: "2026-10-08", kg: 74.2, updatedAt: date("2026-10-14T12:00:00.000Z"))
        ]
        try await store.saveProfile(profile)
        let stored = await store.profile()
        XCTAssertEqual(stored?.weightEntries.map(\.day), ["2026-10-08"])
        XCTAssertEqual(stored?.weightEntries.map(\.kg), [74.2])
    }

    func testNewerFileReplacedAfterOpenCannotBeOverwritten() async throws {
        let directory = try temporaryDirectory(); let store = try LedgerStore(directory: directory)
        let newer = LedgerDocument.currentSchemaVersion + 1
        let bytes = Data("{\"schemaVersion\":\(newer),\"newShape\":true}".utf8)
        let url = directory.appendingPathComponent("ledger.json"); try bytes.write(to: url)
        do { try await store.saveProfile(sampleProfile()); XCTFail("overwrote newer diary") }
        catch { XCTAssertEqual(error as? LedgerError, .newerSchema(found: newer, supported: LedgerDocument.currentSchemaVersion)) }
        XCTAssertEqual(try Data(contentsOf: url), bytes)
    }
}
