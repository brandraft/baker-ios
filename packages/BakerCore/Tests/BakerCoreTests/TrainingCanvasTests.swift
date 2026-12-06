import BakerLedger
import XCTest

@testable import BakerCore

/// The workout canvas: its tally, Remove exercise with Undo, superset links, drag reordering and clock edits.
final class TrainingCanvasTests: XCTestCase {
    private let bench = TrainingCatalog.exercise("barbell-bench-press")!
    private let row = TrainingCatalog.exercise("seated-cable-row")!
    private let fly = TrainingCatalog.exercise("cable-chest-fly")!
    private let plank = TrainingCatalog.exercise("plank")!

    private func movement(_ exercise: TrainingExercise, done: Int, pending: Int, superset: String? = nil) -> TrainingMovement {
        TrainingMovement(exercise: exercise,
                         sets: (0..<done).map { _ in TrainingSet(weightKg: 60, reps: 8, completed: true) }
                             + (0..<pending).map { _ in TrainingSet(weightKg: 60, reps: 8) },
                         supersetID: superset)
    }

    private func groups(_ list: [TrainingMovement]) -> [[String]] {
        var runs: [[String]] = []
        var last: String?
        for m in list {
            if let group = m.supersetID, group == last { runs[runs.count - 1].append(m.id) } else if m.supersetID != nil { runs.append([m.id]) }
            last = m.supersetID
        }
        return runs
    }

    // MARK: Tally and hub

    func testTallyCountsLoggedSetsAndWeightedVolumeOnly() {
        let w = TrainingWorkout(name: "A", movements: [movement(bench, done: 2, pending: 1), movement(plank, done: 1, pending: 0)])
        let tally = TrainingCanvas.tally(w, unit: .kilograms)
        XCTAssertEqual(tally.done, 3)
        XCTAssertEqual(tally.total, 4)
        XCTAssertEqual(tally.volume, 2 * 60 * 8, accuracy: 0.001, "timed sets add no volume")
    }

    func testRecentListsFinishedWorkoutsNewestFirst() {
        let base = Date(timeIntervalSince1970: 1_000_000)
        let workouts = (0..<5).map { i in
            TrainingWorkout(name: "W\(i)", startedAt: base.addingTimeInterval(Double(i) * 86_400),
                            endedAt: base.addingTimeInterval(Double(i) * 86_400 + 3_600))
        }
        var open = TrainingWorkout(name: "Open", startedAt: base.addingTimeInterval(10 * 86_400))
        open.endedAt = nil
        XCTAssertEqual(TrainingCanvas.recent(workouts.shuffled() + [open]).map(\.name), ["W4", "W3", "W2"])
        XCTAssertEqual(TrainingCanvas.recent([], limit: 3), [])
    }

    // MARK: Remove exercise

    func testRemovingAnExerciseTakesItsLoggedSetsAndUndoPutsItBack() throws {
        let a = movement(bench, done: 2, pending: 1)
        let b = movement(row, done: 0, pending: 2)
        let w = TrainingWorkout(name: "A", movements: [a, b])
        let removed = try XCTUnwrap(TrainingSessionEdit.removingMovement(a.id, in: w, selected: nil))
        XCTAssertEqual(removed.workout.movements.map(\.id), [b.id])
        XCTAssertEqual(removed.skip.removedMovement, a.id)
        XCTAssertTrue(removed.skip.removedWhole)
        XCTAssertEqual(removed.skip.skippedSets, 3)
        XCTAssertEqual(removed.skip.next, b.sets[0].id)
        let restored = try XCTUnwrap(TrainingSessionEdit.undoing(removed.skip, in: removed.workout))
        XCTAssertEqual(restored.movements, w.movements)
        XCTAssertNil(TrainingSessionEdit.removingMovement("missing", in: w, selected: nil))
    }

    func testRemovingTheLastExerciseEndsTheRestAndFreesItsPartner() throws {
        let a = movement(bench, done: 1, pending: 0, superset: "g")
        let b = movement(row, done: 1, pending: 0, superset: "g")
        let w = TrainingWorkout(name: "A", movements: [a, b], restEndsAt: Date().addingTimeInterval(60))
        let removed = try XCTUnwrap(TrainingSessionEdit.removingMovement(b.id, in: w, selected: nil))
        XCTAssertNil(removed.workout.movements[0].supersetID, "a lone partner is a plain exercise again")
        XCTAssertNil(removed.skip.next)
        XCTAssertNil(removed.workout.restEndsAt)
        let fresh = movement(fly, done: 0, pending: 2)
        let untouched = try XCTUnwrap(TrainingSessionEdit.removingMovement(fresh.id, in: TrainingWorkout(name: "A", movements: [a, fresh]), selected: nil))
        XCTAssertTrue(untouched.skip.removedWhole, "Remove says removed, logged or not")
        let skipped = try XCTUnwrap(TrainingSessionEdit.skippingRemaining(of: fresh.id, in: TrainingWorkout(name: "A", movements: [a, fresh]), selected: nil))
        XCTAssertFalse(skipped.skip.removedWhole, "a skip stays a skip")
    }

    // MARK: Supersets

    func testLinkingWithPreviousJoinsOrExtendsAGroup() throws {
        let a = movement(bench, done: 0, pending: 1), b = movement(row, done: 0, pending: 1), c = movement(fly, done: 0, pending: 1)
        let linked = try XCTUnwrap(TrainingCanvas.linkingWithPrevious(b.id, in: [a, b, c]))
        XCTAssertEqual(groups(linked), [[a.id, b.id]])
        let three = try XCTUnwrap(TrainingCanvas.linkingWithPrevious(c.id, in: linked))
        XCTAssertEqual(groups(three), [[a.id, b.id, c.id]])
        XCTAssertNil(TrainingCanvas.linkingWithPrevious(a.id, in: [a, b, c]), "the first exercise has nothing above it")
    }

    func testUnlinkingFreesALonePartnerAndSplitsAGroup() throws {
        let a = movement(bench, done: 0, pending: 1, superset: "g"), b = movement(row, done: 0, pending: 1, superset: "g")
        let pair = try XCTUnwrap(TrainingCanvas.unlinking(b.id, in: [a, b]))
        XCTAssertEqual(groups(pair), [])
        let c = movement(fly, done: 0, pending: 1, superset: "g"), d = movement(plank, done: 0, pending: 1, superset: "g")
        let split = try XCTUnwrap(TrainingCanvas.unlinking(b.id, in: [a, b, c, d]))
        XCTAssertEqual(groups(split), [[c.id, d.id]], "a is alone, c and d still pair")
        XCTAssertNil(TrainingCanvas.unlinking(b.id, in: [movement(bench, done: 0, pending: 1)]))
    }

    func testUnlinkingFromPreviousKeepsTheExercisesBelowLinked() throws {
        let a = movement(bench, done: 0, pending: 1, superset: "g"), b = movement(row, done: 0, pending: 1, superset: "g")
        let c = movement(fly, done: 0, pending: 1, superset: "g")
        let split = try XCTUnwrap(TrainingCanvas.unlinkingFromPrevious(b.id, in: [a, b, c]))
        XCTAssertEqual(groups(split), [[b.id, c.id]])
        XCTAssertNil(split[0].supersetID)
        XCTAssertNil(TrainingCanvas.unlinkingFromPrevious(a.id, in: [a, b, c]), "nothing above to unlink from")
        let lone = movement(plank, done: 0, pending: 1)
        XCTAssertNil(TrainingCanvas.unlinkingFromPrevious(lone.id, in: [a, lone]))
    }

    // MARK: Reorder

    func testMovingFollowsListOnMoveIndicesAndKeepsSupersetsContiguous() {
        let a = movement(bench, done: 0, pending: 1), b = movement(row, done: 0, pending: 1), c = movement(fly, done: 0, pending: 1)
        XCTAssertEqual(TrainingCanvas.moving([a, b, c], from: [0], to: 3).map(\.id), [b.id, c.id, a.id])
        XCTAssertEqual(TrainingCanvas.moving([a, b, c], from: [2], to: 0).map(\.id), [c.id, a.id, b.id])
        XCTAssertEqual(TrainingCanvas.moving([a, b, c], from: [1], to: 1).map(\.id), [a.id, b.id, c.id])
        // Dragging a partner away from its superset leaves both as plain exercises.
        let x = movement(bench, done: 0, pending: 1, superset: "g"), y = movement(row, done: 0, pending: 1, superset: "g")
        let moved = TrainingCanvas.moving([x, y, c], from: [0], to: 3)
        XCTAssertEqual(moved.map(\.id), [y.id, c.id, x.id])
        XCTAssertTrue(moved.allSatisfy { $0.supersetID == nil })
    }

    func testNormalizingGivesASplitGroupsLaterRunItsOwnID() {
        let a = movement(bench, done: 0, pending: 1, superset: "g"), b = movement(row, done: 0, pending: 1, superset: "g")
        let c = movement(fly, done: 0, pending: 1)
        let d = movement(plank, done: 0, pending: 1, superset: "g"), e = movement(bench, done: 0, pending: 1, superset: "g")
        let list = TrainingCanvas.normalizedSupersets([a, b, c, d, e])
        XCTAssertEqual(groups(list), [[a.id, b.id], [d.id, e.id]])
        XCTAssertNotEqual(list[0].supersetID, list[3].supersetID)
    }

    // MARK: Workout clock

    func testClockEditsMoveTheStartWithinOneDay() {
        let now = Date(timeIntervalSince1970: 2_000_000)
        XCTAssertEqual(TrainingCanvas.start(forMinutes: 45, endingAt: now), now.addingTimeInterval(-45 * 60))
        XCTAssertEqual(TrainingCanvas.start(forMinutes: 0, endingAt: now), now.addingTimeInterval(-60), "at least a minute")
        XCTAssertEqual(TrainingCanvas.start(forMinutes: 5_000, endingAt: now), now.addingTimeInterval(-86_400))
        XCTAssertEqual(TrainingCanvas.clampedStart(now.addingTimeInterval(600), endingAt: now), now, "never in the future")
        XCTAssertEqual(TrainingCanvas.clampedStart(now.addingTimeInterval(-100_000), endingAt: now), now.addingTimeInterval(-86_400))
        XCTAssertEqual(TrainingCanvas.elapsedMinutes(from: now.addingTimeInterval(-24 * 60 - 10), to: now), 24)
        XCTAssertEqual(TrainingCanvas.elapsedMinutes(from: now.addingTimeInterval(60), to: now), 0)
    }

    func testFinishDurationMovesTheEndThenReachesBackIntoTheStart() {
        let now = Date(timeIntervalSince1970: 2_000_000)
        let start = now.addingTimeInterval(-60 * 60)
        let shorter = TrainingCanvas.span(start: start, minutes: 45, latest: now)
        XCTAssertEqual(shorter.start, start, "a shorter workout ends earlier")
        XCTAssertEqual(shorter.end, start.addingTimeInterval(45 * 60))
        let longer = TrainingCanvas.span(start: start, minutes: 70, latest: now)
        XCTAssertEqual(longer.end, now, "never past now")
        XCTAssertEqual(longer.start, now.addingTimeInterval(-70 * 60))
        XCTAssertEqual(TrainingCanvas.span(start: start, minutes: 0, latest: now).end, start.addingTimeInterval(60))
    }

    @MainActor func testFinishSavesTheEditedStartButNeverAfterTheEnd() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let model = TrainingModel(ledger: LocalLedger(directory: dir))
        await model.load()
        let started = await model.start(TrainingLogic.fixture().routines[0])
        XCTAssertTrue(started)
        let live = try XCTUnwrap(model.state.active)
        let completed = await model.complete(movementID: live.movements[0].id, setID: live.movements[0].sets[0].id,
                                             weightKg: 60, reps: 8, seconds: 0)
        XCTAssertTrue(completed)
        let end = live.startedAt.addingTimeInterval(3_600)
        let earlier = live.startedAt.addingTimeInterval(-1_800)
        let saved = await model.finish(name: "", note: "", startedAt: earlier, endedAt: end)
        XCTAssertTrue(saved)
        let receipt = try XCTUnwrap(model.state.workouts.first { $0.id == live.id })
        XCTAssertEqual(receipt.startedAt, earlier)
        XCTAssertEqual(TrainingLogic.sessionMinutes(receipt, now: end), 90)
    }

    func testReplacingMovementReplacesInPlaceAndUndoesCleanly() throws {
        var workout = TrainingLogic.start(routine: TrainingLogic.fixture().routines[0])
        workout.movements[0].sets[0].completed = true
        workout.movements[0].sets[0].weightKg = 80
        let original = workout.movements[0]
        let replacement = try XCTUnwrap(TrainingCatalog.exercise("incline-dumbbell-press"))
        let seed = TrainingSet(weightKg: 24, reps: 10)
        let edited = try XCTUnwrap(TrainingSessionEdit.replacingMovement(original.id, with: replacement, seed: seed, in: workout))
        XCTAssertTrue(edited.skip.replaced)
        XCTAssertEqual(edited.workout.movements[0].id, original.id)
        XCTAssertEqual(edited.workout.movements[0].exercise.id, replacement.id)
        XCTAssertEqual(edited.workout.movements[0].sets, [seed])
        let restored = try XCTUnwrap(TrainingSessionEdit.undoing(edited.skip, in: edited.workout))
        XCTAssertEqual(restored.movements, workout.movements)
        XCTAssertTrue(restored.movements[0].sets[0].completed)
        XCTAssertEqual(restored.movements[0].sets[0].weightKg, 80)
    }
}
