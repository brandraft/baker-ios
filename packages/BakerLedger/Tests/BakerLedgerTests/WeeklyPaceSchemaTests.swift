import Foundation
import XCTest
import BakerNutrition
@testable import BakerLedger

/// Schema 8: the profile's optional chosen pace, through every path that encodes or
/// decodes a profile (the diary file, backups, the archive merge).
final class WeeklyPaceSchemaTests: XCTestCase {
    private func losingProfile(pace: Double? = -0.75, updatedAt: String = "2026-10-01T00:00:00.000Z") -> LedgerProfile {
        LedgerProfile(name: "Sam", gender: "male", birthYear: 1995, heightCm: 175, weightKg: 80, activityLevel: "moderate",
                      goal: "lose", calorieGoal: 1953, proteinGoal: 146, carbsGoal: 195, fatGoal: 65,
                      onboardingComplete: true, updatedAt: date(updatedAt), createdAt: date("2026-09-01T08:00:00.000Z"),
                      calorieTargetCustomised: false, suggestedCalorieGoal: 1953,
                      weightEntries: [LedgerWeightEntry(day: "2026-09-01", kg: 80, updatedAt: date("2026-09-01T08:00:00.000Z"))],
                      weeklyWeightChangeKg: pace)
    }

    /// A full diary (profile, meal, deletion, preference, custom food, training) as the JSON object it encodes to.
    private func fullDocument(profile: LedgerProfile) throws -> [String: Any] {
        var document = LedgerDocument(profile: profile, meals: [sampleMeal()], deletedMeals: ["meal-0": date("2026-10-09T08:00:00.000Z")],
                                      preferences: ["theme": "dark"],
                                      customFoods: [LedgerFood(id: "custom:bar", name: "Oat bar", source: .user, nutrients: NutrientProfile([.energy: 400, .protein: 10, .carbs: 60, .fat: 12]),
                                                               createdAt: date("2026-10-01T08:00:00.000Z"), updatedAt: date("2026-10-01T08:00:00.000Z"))])
        document.deletedCustomFoods = ["custom:old": date("2026-10-02T08:00:00.000Z")]
        return try JSONSerialization.jsonObject(with: LedgerCoding.encoder().encode(document)) as! [String: Any]
    }

    /// The same diary written by a schema 7 build: no pace key and version 7.
    private func schema7(_ object: [String: Any]) -> [String: Any] {
        var object = object
        object["schemaVersion"] = 7
        object["recipes"] = nil
        object["deletedRecipes"] = nil
        var profile = object["profile"] as! [String: Any]
        profile["weeklyWeightChangeKg"] = nil
        object["profile"] = profile
        return object
    }

    private func archive(_ document: [String: Any], at url: URL) throws {
        let manifest: [String: Any] = ["format": LedgerArchive.format, "formatVersion": 1, "exportedAt": "2026-10-14T12:00:00.000Z", "document": document]
        try StoredZip.write(to: url, entries: [{ .init(name: LedgerArchive.documentEntry, data: try JSONSerialization.data(withJSONObject: manifest)) }])
    }

    private func encodedObject(_ document: LedgerDocument) throws -> NSDictionary {
        try JSONSerialization.jsonObject(with: LedgerCoding.encoder().encode(document)) as! NSDictionary
    }

    private func profileJSON(pace: Any?, goal: String = "lose") throws -> Data {
        var object = try fullDocument(profile: losingProfile(pace: nil))
        var profile = object["profile"] as! [String: Any]
        profile["goal"] = goal
        profile["weeklyWeightChangeKg"] = pace
        object["profile"] = profile
        return try JSONSerialization.data(withJSONObject: object)
    }

    // MARK: Schema 7 → 8

    private func expectedCurrentDocument(_ v7: [String: Any]) -> [String: Any] {
        var expected = v7
        expected["schemaVersion"] = LedgerDocument.currentSchemaVersion
        expected["recipes"] = [Any]()
        expected["deletedRecipes"] = [String: Any]()
        return expected
    }

    func testSchema7DocumentUpgradesWithNoPaceAndEveryOtherValueUnchanged() throws {
        let v7 = schema7(try fullDocument(profile: losingProfile(pace: nil)))
        let document = try LedgerStore.decodeDocument(JSONSerialization.data(withJSONObject: v7))
        XCTAssertEqual(document.schemaVersion, LedgerDocument.currentSchemaVersion)
        XCTAssertNil(document.profile?.weeklyWeightChangeKg)
        let expected = expectedCurrentDocument(v7)
        XCTAssertEqual(try encodedObject(document), expected as NSDictionary)
        let upgraded = LedgerMigration.upgrade(v7, from: 7)
        XCTAssertEqual(upgraded as NSDictionary, expected as NSDictionary)
    }

    func testSchema7BackupManifestUpgradesWithNoPaceAndEveryOtherValueUnchanged() throws {
        let v7 = schema7(try fullDocument(profile: losingProfile(pace: nil)))
        let manifest: [String: Any] = ["format": LedgerArchive.format, "formatVersion": 1, "exportedAt": "2026-10-14T12:00:00.000Z", "document": v7]
        let upgraded = try JSONSerialization.jsonObject(with: LedgerMigration.upgradingManifest(JSONSerialization.data(withJSONObject: manifest), from: 7)) as! [String: Any]
        var expected = manifest
        expected["document"] = expectedCurrentDocument(v7)
        XCTAssertEqual(upgraded as NSDictionary, expected as NSDictionary)
        let decoded = try LedgerCoding.decoder().decode(LedgerArchive.Manifest.self, from: JSONSerialization.data(withJSONObject: upgraded))
        XCTAssertEqual(decoded.document.schemaVersion, LedgerDocument.currentSchemaVersion)
        XCTAssertNil(decoded.document.profile?.weeklyWeightChangeKg)
        XCTAssertEqual(decoded.document.profile, losingProfile(pace: nil))
    }

    func testSchema7BackupImportsIntoAnEmptyDiaryWithNoPace() async throws {
        let directory = try temporaryDirectory()
        let url = directory.appendingPathComponent("v7.bakerbackup")
        try archive(schema7(try fullDocument(profile: losingProfile(pace: nil))), at: url)
        let store = try LedgerStore(directory: try temporaryDirectory())
        let summary = try await store.importArchive(at: url)
        XCTAssertTrue(summary.profileUpdated)
        let snapshot = await store.snapshot()
        XCTAssertEqual(snapshot.schemaVersion, LedgerDocument.currentSchemaVersion)
        XCTAssertEqual(snapshot.profile, losingProfile(pace: nil))
        XCTAssertEqual(snapshot.meals, [sampleMeal()])
        XCTAssertEqual(snapshot.customFoods.map(\.id), ["custom:bar"])
        XCTAssertEqual(snapshot.preferences, ["theme": "dark"])
    }

    func testSchema7DiaryOnDiskOpensWithNoPaceAndIsRewrittenOnlyOnSave() async throws {
        let directory = try temporaryDirectory()
        let bytes = try JSONSerialization.data(withJSONObject: schema7(try fullDocument(profile: losingProfile(pace: nil))))
        let url = directory.appendingPathComponent(LedgerStore.documentName)
        try bytes.write(to: url)
        let store = try LedgerStore(directory: directory)
        let profile = await store.profile()
        XCTAssertNil(profile?.weeklyWeightChangeKg)
        XCTAssertEqual(try Data(contentsOf: url), bytes, "opening alone does not rewrite the diary")
        try await store.setPreference("units", to: "metric")
        let written = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        XCTAssertEqual(written?["schemaVersion"] as? Int, LedgerDocument.currentSchemaVersion)
        XCTAssertNil((written?["profile"] as? [String: Any])?["weeklyWeightChangeKg"])
    }

    // MARK: Schema 8 round trips

    func testNoPaceIsNotWrittenAtAll() throws {
        let object = try fullDocument(profile: losingProfile(pace: nil))
        XCTAssertNil((object["profile"] as? [String: Any])?["weeklyWeightChangeKg"])
        XCTAssertEqual((try fullDocument(profile: losingProfile(pace: -0.75))["profile"] as? [String: Any])?["weeklyWeightChangeKg"] as? Double, -0.75)
    }

    func testSchema8PaceRoundTripsThroughSaveReopenExportAndImport() async throws {
        for pace in [-0.75, -1.0, -0.1, 0.42] {
            let directory = try temporaryDirectory()
            let store = try LedgerStore(directory: directory)
            var profile = losingProfile(pace: pace)
            if pace > 0 { profile.goal = "gain" }
            try await store.saveProfile(profile)
            let saved = await store.profile()
            XCTAssertEqual(saved?.weeklyWeightChangeKg, pace)
            let reopened = try LedgerStore(directory: directory)
            let restored = await reopened.profile()
            XCTAssertEqual(restored, saved)
            let url = directory.appendingPathComponent("pace.bakerbackup")
            try await store.export(to: url)
            let other = try LedgerStore(directory: try temporaryDirectory())
            try await other.importArchive(at: url)
            let imported = await other.profile()
            XCTAssertEqual(imported, saved)
            XCTAssertEqual(imported?.weeklyWeightChangeKg, pace)
        }
    }

    func testSchema8DocumentDecodesThePace() throws {
        let document = try LedgerStore.decodeDocument(profileJSON(pace: -0.6))
        XCTAssertEqual(document.profile?.weeklyWeightChangeKg, -0.6)
        XCTAssertEqual(try LedgerStore.decodeDocument(profileJSON(pace: 0.25, goal: "gain")).profile?.weeklyWeightChangeKg, 0.25)
    }

    // MARK: Bad values

    func testAPaceOutsideItsGoalsRangeDecodesAsNilAndTheDiaryStillOpens() throws {
        let cases: [(Any?, String)] = [
            (-1.5, "lose"), (-0.05, "lose"), (0.3, "lose"), (0, "lose"), (1e308, "lose"),
            (0.75, "gain"), (-0.3, "gain"), (0.05, "gain"),
            (-0.5, "maintain"), (0.3, "maintain"),
            ("fast", "lose"), (true, "lose"), (NSNull(), "lose"), (["kg": -0.5], "lose"),
        ]
        for (pace, goal) in cases {
            let document = try LedgerStore.decodeDocument(profileJSON(pace: pace, goal: goal))
            XCTAssertNil(document.profile?.weeklyWeightChangeKg, "\(pace ?? "nil") for \(goal)")
            XCTAssertEqual(document.profile?.goal, goal)
            XCTAssertEqual(document.profile?.weightKg, 80)
        }
    }

    func testABadPaceInABackupImportsAsTheDefault() async throws {
        let directory = try temporaryDirectory()
        let url = directory.appendingPathComponent("bad-pace.bakerbackup")
        try archive(JSONSerialization.jsonObject(with: profileJSON(pace: -3)) as! [String: Any], at: url)
        let store = try LedgerStore(directory: try temporaryDirectory())
        try await store.importArchive(at: url)
        let profile = await store.profile()
        XCTAssertNotNil(profile)
        XCTAssertNil(profile?.weeklyWeightChangeKg)
    }

    func testABadPaceIsNeverWritten() async throws {
        let directory = try temporaryDirectory()
        let store = try LedgerStore(directory: directory)
        try await store.saveProfile(losingProfile(pace: -0.75))
        let before = await store.snapshot()
        var bad: [LedgerProfile] = [-1.5, 0.3, -0.05, .infinity, .nan].map { losingProfile(pace: $0, updatedAt: "2026-10-05T00:00:00.000Z") }
        var maintain = losingProfile(pace: -0.5, updatedAt: "2026-10-05T00:00:00.000Z"); maintain.goal = "maintain"
        var gain = losingProfile(pace: -0.5, updatedAt: "2026-10-05T00:00:00.000Z"); gain.goal = "gain"
        bad += [maintain, gain]
        for profile in bad {
            do {
                try await store.saveProfile(profile)
                XCTFail("saved pace \(profile.weeklyWeightChangeKg!) for \(profile.goal)")
            } catch {
                XCTAssertEqual(error as? LedgerError, .invalidProfile("invalid weekly pace"))
            }
        }
        let after = await store.snapshot()
        XCTAssertEqual(after, before)
        let reopened = try LedgerStore(directory: directory)
        let reread = await reopened.snapshot()
        XCTAssertEqual(reread, before)
    }

    // MARK: Archive merge

    func testMergeTakesThePaceWithTheNewerProfileAndKeepsTheLocalOneOtherwise() async throws {
        let source = try temporaryDirectory()
        let url = source.appendingPathComponent("merge.bakerbackup")

        // A newer exported profile brings its pace.
        let exporter = try LedgerStore(directory: source)
        try await exporter.saveProfile(losingProfile(pace: -0.9, updatedAt: "2026-10-10T00:00:00.000Z"))
        try await exporter.export(to: url)
        let local = try LedgerStore(directory: try temporaryDirectory())
        try await local.saveProfile(losingProfile(pace: -0.75, updatedAt: "2026-10-05T00:00:00.000Z"))
        let newerSummary = try await local.importArchive(at: url)
        XCTAssertTrue(newerSummary.profileUpdated)
        let adopted = await local.profile()
        XCTAssertEqual(adopted?.weeklyWeightChangeKg, -0.9)

        // An older exported profile leaves the local pace alone.
        let keeper = try LedgerStore(directory: try temporaryDirectory())
        try await keeper.saveProfile(losingProfile(pace: -0.6, updatedAt: "2026-10-20T00:00:00.000Z"))
        try await keeper.importArchive(at: url)
        let kept = await keeper.profile()
        XCTAssertEqual(kept?.weeklyWeightChangeKg, -0.6)

        // An older schema 7 backup has no pace and cannot clear a newer local one.
        let v7URL = source.appendingPathComponent("v7.bakerbackup")
        try archive(schema7(try fullDocument(profile: losingProfile(pace: nil, updatedAt: "2026-10-01T00:00:00.000Z"))), at: v7URL)
        try await keeper.importArchive(at: v7URL)
        let stillKept = await keeper.profile()
        XCTAssertEqual(stillKept?.weeklyWeightChangeKg, -0.6)

        // A newer schema 7 profile replaces the whole profile, pace included: it was made at the default pace.
        let replaced = try LedgerStore(directory: try temporaryDirectory())
        try await replaced.saveProfile(losingProfile(pace: -0.6, updatedAt: "2026-09-20T00:00:00.000Z"))
        try await replaced.importArchive(at: v7URL)
        let defaulted = await replaced.profile()
        XCTAssertNil(defaulted?.weeklyWeightChangeKg)
        XCTAssertEqual(defaulted?.updatedAt, date("2026-10-01T00:00:00.000Z"))
    }
}
