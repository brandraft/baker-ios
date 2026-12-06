import XCTest

@testable import BakerLedger

final class TrainingStorageTests: XCTestCase {
    func directory() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString) }
    func sample() -> TrainingState {
        let e = TrainingExercise(
            id: "custom", name: "Custom press", category: "Chest", equipment: "Machine", mode: .weighted)
        let m = TrainingMovement(exercise: e, sets: [TrainingSet(weightKg: 20, reps: 8, completed: true)])
        let date = Date(timeIntervalSince1970: 1000)
        let w = TrainingWorkout(
            id: "saved", name: "Workout", startedAt: date, endedAt: date.addingTimeInterval(60), movements: [m])
        return TrainingState(
            exercises: [e], routines: [TrainingRoutine(name: "Plan", movements: [m])], workouts: [w],
            active: TrainingWorkout(name: "Active", movements: [m]))
    }
    func testStopwatchAndUnitSurviveStorage() async throws {
        let dir = directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try LedgerStore(directory: dir)
        var s = sample()
        s.weightUnit = .pounds
        s.active!.movements[0].sets[0].completed = false
        s.active!.movements[0].sets[0].timerStartedAt = Date(timeIntervalSince1970: 1000)
        s.active!.movements[0].sets[0].timerElapsedSeconds = 17
        try await store.saveTraining(s)
        let reopen = try LedgerStore(directory: dir)
        let restored = await reopen.training()
        XCTAssertEqual(restored.weightUnit, .pounds)
        XCTAssertEqual(restored.active?.movements[0].sets[0].timerElapsedSeconds, 17)
        XCTAssertEqual(restored.active?.movements[0].sets[0].timerStartedAt, Date(timeIntervalSince1970: 1000))
    }
    func testV2MigrationAddsEmptyTrainingWithoutChangingMeals() throws {
        let data = Data(#"{"schemaVersion":2,"meals":[],"deletedMeals":{},"preferences":{"theme":"dark"}}"#.utf8)
        let d = try LedgerStore.decodeDocument(data)
        XCTAssertEqual(d.schemaVersion, LedgerDocument.currentSchemaVersion)
        XCTAssertEqual(d.training, TrainingState())
        XCTAssertEqual(d.customFoods, [])
        XCTAssertEqual(d.preferences["theme"], "dark")
    }
    func testTrainingRoundTripAndArchiveRestore() async throws {
        let a = directory()
        let b = directory()
        defer {
            try? FileManager.default.removeItem(at: a)
            try? FileManager.default.removeItem(at: b)
        }
        let store = try LedgerStore(directory: a)
        let s = sample()
        try await store.saveTraining(s)
        let reopened = try LedgerStore(directory: a)
        let loaded = await reopened.training()
        XCTAssertEqual(loaded.workouts[0].movements[0].sets[0].weightKg, 20)
        let archive = a.appendingPathComponent("training.bakerbackup")
        try await store.export(to: archive)
        let destination = try LedgerStore(directory: b)
        _ = try await destination.importArchive(at: archive)
        let restored = await destination.training()
        XCTAssertEqual(restored.routines.count, 1)
        XCTAssertEqual(restored.exercises.count, 1)
        XCTAssertEqual(restored.workouts.count, 1)
        XCTAssertNotNil(restored.active)
    }
    func testStaleBackupCannotResurrectDeletedWorkout() throws {
        let s = sample()
        var local = TrainingState()
        local.deletedIDs["saved"] = Date().addingTimeInterval(60)
        XCTAssertTrue(try local.merging(s).workouts.isEmpty)
    }
    func testCurrentDraftWinsWhenImportingAnotherDraft() throws {
        var local = TrainingState()
        local.active = TrainingWorkout(name: "Current")
        XCTAssertEqual(try local.merging(sample()).active?.name, "Current")
    }
    func testInvalidPerformanceRejectedWithoutCommit() async throws {
        let dir = directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try LedgerStore(directory: dir)
        let original = sample()
        try await store.saveTraining(original)
        var invalid = original
        invalid.workouts[0].movements[0].sets[0].reps = 0
        do {
            try await store.saveTraining(invalid)
            XCTFail("invalid reps accepted")
        } catch {}
        let current = await store.training()
        XCTAssertEqual(current, original)
    }
    func testInvalidTrainingArchiveLeavesDestinationUnchanged() async throws {
        let a = directory(), b = directory()
        defer { try? FileManager.default.removeItem(at: a); try? FileManager.default.removeItem(at: b) }
        let source = try LedgerStore(directory: a); try await source.saveTraining(sample())
        let archive = a.appendingPathComponent("invalid.bakerbackup"); try await source.export(to: archive)
        let entries = try StoredZip.read(Data(contentsOf: archive))
        var manifest = try JSONSerialization.jsonObject(with: entries[LedgerArchive.documentEntry]!()) as! [String: Any]
        var document = manifest["document"] as! [String: Any]
        var training = document["training"] as! [String: Any]
        training["routines"] = [["id": "broken"]]
        document["training"] = training; manifest["document"] = document
        try StoredZip.write(to: archive, entries: [{ StoredZip.Entry(name: LedgerArchive.documentEntry, data: try JSONSerialization.data(withJSONObject: manifest)) }])
        let destination = try LedgerStore(directory: b); let original = sample(); try await destination.saveTraining(original)
        do { _ = try await destination.importArchive(at: archive); XCTFail("invalid training imported") } catch { }
        let after = await destination.training(); XCTAssertEqual(after, original)
    }
}
