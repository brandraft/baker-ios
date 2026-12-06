import BakerLedger
import XCTest

@testable import BakerCore

/// T1: adding and skipping sets in a running workout, snapshot Undo, and what Finish's Update would change.
final class TrainingSessionEditTests: XCTestCase {
    private let bench = TrainingCatalog.exercise("barbell-bench-press")!
    private let row = TrainingCatalog.exercise("seated-cable-row")!
    private let fly = TrainingCatalog.exercise("cable-chest-fly")!

    private func movement(_ exercise: TrainingExercise, done: Int, pending: Int, superset: String? = nil) -> TrainingMovement {
        TrainingMovement(exercise: exercise,
                         sets: (0..<done).map { _ in TrainingSet(weightKg: 60, reps: 8, completed: true) }
                             + (0..<pending).map { _ in TrainingSet(weightKg: 60, reps: 8) },
                         supersetID: superset)
    }

    // MARK: Add

    func testAddingASetCopiesTheLastAndFocusesItOnlyWhenTheExerciseWasDone() throws {
        let done = movement(bench, done: 3, pending: 0)
        let open = movement(row, done: 1, pending: 2)
        let w = TrainingWorkout(name: "A", movements: [done, open], restEndsAt: Date(timeIntervalSince1970: 100))
        let added = try XCTUnwrap(TrainingSessionEdit.addingSet(to: done.id, in: w))
        XCTAssertTrue(added.focusesNew)
        XCTAssertEqual(added.workout.movements[0].sets.count, 4)
        XCTAssertFalse(added.workout.movements[0].sets[3].completed)
        XCTAssertEqual(added.workout.movements[0].sets[3].weightKg, 60)
        XCTAssertEqual(added.workout.restEndsAt, w.restEndsAt, "the rest keeps running")
        let other = try XCTUnwrap(TrainingSessionEdit.addingSet(to: open.id, in: w))
        XCTAssertFalse(other.focusesNew, "a pending set keeps the focus")
    }

    // MARK: Skip

    func testSkippingASetMovesToTheNextPendingSetAfterIt() throws {
        let a = movement(bench, done: 1, pending: 3)
        let b = movement(row, done: 0, pending: 2)
        let w = TrainingWorkout(name: "A", movements: [a, b])
        let skipped = try XCTUnwrap(TrainingSessionEdit.skippingSet(a.sets[2].id, in: w, selected: a.sets[2].id))
        XCTAssertEqual(skipped.workout.movements[0].sets.count, 3)
        XCTAssertEqual(skipped.skip.next, a.sets[3].id, "the next one after the skipped position, not the first pending")
        XCTAssertEqual(skipped.skip.setNumber, 3)
        XCTAssertNil(skipped.skip.removedMovement)
        // Skipping the first exercise's last set goes on to the next exercise, not back to set 2.
        let last = try XCTUnwrap(TrainingSessionEdit.skippingSet(a.sets[3].id, in: w, selected: nil))
        XCTAssertEqual(last.skip.next, b.sets[0].id)
    }

    func testSkippingFromTheLastExerciseWrapsToAnEarlierPendingSet() throws {
        let a = movement(bench, done: 1, pending: 1)
        let b = movement(row, done: 1, pending: 1)
        let w = TrainingWorkout(name: "A", movements: [a, b])
        let skipped = try XCTUnwrap(TrainingSessionEdit.skippingSet(b.sets[1].id, in: w, selected: nil))
        XCTAssertEqual(skipped.skip.next, a.sets[1].id)
    }

    func testSkippingAnExercisesOnlySetTakesTheExerciseOutAndFreesItsSupersetPartner() throws {
        let a = movement(bench, done: 0, pending: 1, superset: "g")
        let b = movement(row, done: 1, pending: 1, superset: "g")
        let w = TrainingWorkout(name: "A", movements: [a, b])
        let skipped = try XCTUnwrap(TrainingSessionEdit.skippingSet(a.sets[0].id, in: w, selected: nil))
        XCTAssertEqual(skipped.workout.movements.map(\.id), [b.id])
        XCTAssertNil(skipped.workout.movements[0].supersetID, "a lone partner is a plain exercise again")
        XCTAssertEqual(skipped.skip.removedMovement, a.id)
        XCTAssertNil(skipped.skip.setNumber)
        XCTAssertEqual(skipped.skip.next, b.sets[1].id)
        XCTAssertNoThrow(try TrainingState(active: skipped.workout).validated(), "no movement is left with no sets")
    }

    func testSkippingRemainingSetsKeepsLoggedWorkAndClearsRestWhenNothingIsLeft() throws {
        let a = movement(bench, done: 2, pending: 2)
        let w = TrainingWorkout(name: "A", movements: [a], restEndsAt: Date(timeIntervalSince1970: 100))
        let skipped = try XCTUnwrap(TrainingSessionEdit.skippingRemaining(of: a.id, in: w, selected: nil))
        XCTAssertEqual(skipped.workout.movements[0].sets.count, 2)
        XCTAssertTrue(skipped.workout.movements[0].sets.allSatisfy(\.completed))
        XCTAssertEqual(skipped.skip.skippedSets, 2)
        XCTAssertNil(skipped.skip.next)
        XCTAssertNil(skipped.workout.restEndsAt, "no rest runs towards a set that isn't there")
        // With nothing logged the exercise leaves today.
        let fresh = movement(row, done: 0, pending: 3)
        let gone = try XCTUnwrap(TrainingSessionEdit.skippingRemaining(of: fresh.id, in: TrainingWorkout(name: "A", movements: [a, fresh]), selected: nil))
        XCTAssertEqual(gone.workout.movements.map(\.id), [a.id])
        XCTAssertEqual(gone.skip.removedMovement, fresh.id)
    }

    func testLoggedSetsAreNotSkipped() {
        let a = movement(bench, done: 1, pending: 1)
        XCTAssertNil(TrainingSessionEdit.skippingSet(a.sets[0].id, in: TrainingWorkout(name: "A", movements: [a]), selected: nil))
    }

    func testSkipInsideASupersetFollowsTheRounds() throws {
        let a = movement(bench, done: 1, pending: 2, superset: "g")
        let b = movement(row, done: 1, pending: 2, superset: "g")
        let w = TrainingWorkout(name: "A", movements: [a, b])
        let skipped = try XCTUnwrap(TrainingSessionEdit.skippingSet(a.sets[1].id, in: w, selected: nil))
        XCTAssertEqual(skipped.skip.next, b.sets[1].id, "round 2 goes on with the partner")
    }

    func testSkippingElsewhereKeepsFocusEvenWhenTheSkipHasADifferentNextSet() throws {
        let a = movement(bench, done: 0, pending: 3)
        let w = TrainingWorkout(name: "A", movements: [a])
        let implicitFocus = TrainingLogic.focus(w)?.setID
        let skip = try XCTUnwrap(TrainingSessionEdit.skippingSet(a.sets[1].id, in: w, selected: nil)).skip
        XCTAssertEqual(skip.next, a.sets[2].id)
        XCTAssertEqual(TrainingSessionEdit.focus(after: skip, focused: implicitFocus), .unchanged)
        XCTAssertEqual(TrainingSessionEdit.focus(after: skip, focused: nil), .unchanged)
    }

    func testSkippingTheFocusedSetSlidesOnlyToAnotherExercise() throws {
        let a = movement(bench, done: 0, pending: 2)
        let b = movement(row, done: 0, pending: 1)
        let w = TrainingWorkout(name: "A", movements: [a, b])
        let same = try XCTUnwrap(TrainingSessionEdit.skippingSet(a.sets[0].id, in: w, selected: nil)).skip
        XCTAssertEqual(TrainingSessionEdit.focus(after: same, focused: a.sets[0].id), .move(to: a.sets[1].id, slides: false))
        let other = try XCTUnwrap(TrainingSessionEdit.skippingRemaining(of: a.id, in: w, selected: nil)).skip
        XCTAssertEqual(TrainingSessionEdit.focus(after: other, focused: a.sets[0].id), .move(to: b.sets[0].id, slides: true))

        let last = try XCTUnwrap(TrainingSessionEdit.skippingSet(b.sets[0].id, in: TrainingWorkout(name: "A", movements: [b]), selected: nil)).skip
        XCTAssertEqual(TrainingSessionEdit.focus(after: last, focused: b.sets[0].id), .move(to: nil, slides: false))
    }

    // MARK: Undo

    func testUndoRestoresTheSnapshotOnlyWhileTheMovementsAreUnchanged() throws {
        let a = movement(bench, done: 0, pending: 1, superset: "g")
        let b = movement(row, done: 1, pending: 2, superset: "g")
        let w = TrainingWorkout(name: "A", movements: [a, b])
        let skipped = try XCTUnwrap(TrainingSessionEdit.skippingSet(a.sets[0].id, in: w, selected: a.sets[0].id))
        // A rest ending or a rename don't count as a change.
        var later = skipped.workout
        later.restEndsAt = nil
        later.name = "Push"
        let restored = try XCTUnwrap(TrainingSessionEdit.undoing(skipped.skip, in: later))
        XCTAssertEqual(restored.movements, w.movements, "the exercise and its superset group come back")
        XCTAssertEqual(restored.name, "Push")
        XCTAssertEqual(skipped.skip.selectedBefore, a.sets[0].id)
        // Any change to the movements ends it.
        var changed = skipped.workout
        changed.movements[0].sets[1].completed = true
        XCTAssertNil(TrainingSessionEdit.undoing(skipped.skip, in: changed))
    }

    @MainActor func testUndoAfterAConcurrentMovementEditKeepsTheNewerWorkoutWithoutASaveError() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = TrainingModel(ledger: LocalLedger(directory: directory), fixture: true)
        await model.load()
        let active = try XCTUnwrap(model.state.active)
        let skipped = try XCTUnwrap(TrainingSessionEdit.skippingSet(active.movements[0].sets[1].id, in: active, selected: nil))
        let saved = await model.updateActive { $0 = skipped.workout }
        XCTAssertTrue(saved)
        let edited = await model.updateActive { $0.movements[0].sets[1].reps += 1 }
        XCTAssertTrue(edited)
        let newer = model.state.active
        let restored = await model.undoSkip(skipped.skip)
        XCTAssertFalse(restored)
        XCTAssertNil(model.errorKey)
        XCTAssertEqual(model.state.active, newer)
        let reopened = TrainingModel(ledger: LocalLedger(directory: directory))
        await reopened.load()
        XCTAssertEqual(reopened.state.active?.movements, newer?.movements)
    }

    func testUndoPutsInterleavedSetsBackInPlace() throws {
        var a = movement(bench, done: 0, pending: 4)
        a.sets[0].completed = true
        a.sets[2].completed = true
        let w = TrainingWorkout(name: "A", movements: [a])
        let skipped = try XCTUnwrap(TrainingSessionEdit.skippingRemaining(of: a.id, in: w, selected: nil))
        XCTAssertEqual(skipped.workout.movements[0].sets.map(\.id), [a.sets[0].id, a.sets[2].id])
        XCTAssertEqual(try XCTUnwrap(TrainingSessionEdit.undoing(skipped.skip, in: skipped.workout)).movements[0].sets.map(\.id),
                       a.sets.map(\.id))
    }

    // MARK: What Update changes

    private func routine(_ movements: [TrainingMovement]) -> TrainingRoutine { TrainingRoutine(name: "Push", movements: movements) }

    func testRoutineChangesNameSetsDropsAndAdditions() {
        let before = routine([movement(bench, done: 0, pending: 3), movement(fly, done: 0, pending: 3)])
        let after = routine([movement(bench, done: 0, pending: 4), movement(row, done: 0, pending: 3)])
        let changes = TrainingRoutineChanges(routine: before, after: after)
        XCTAssertEqual(changes.named, [.sets(name: "Bench press", delta: 1), .dropped(name: TrainingCatalog.displayName(fly)),
                                       .added(name: TrainingCatalog.displayName(row))])
        XCTAssertFalse(changes.other, "adding or dropping doesn't count as an order change")
        XCTAssertEqual(changes.caption(), "+1 set Bench press · \(TrainingCatalog.displayName(fly)) dropped and\u{00A0}1\u{00A0}more")
    }

    func testRoutineChangesPluralUnnamedAndNone() {
        let before = routine([movement(bench, done: 0, pending: 4), movement(row, done: 0, pending: 3)])
        XCTAssertEqual(TrainingRoutineChanges(routine: before, after: before).caption(), "Today’s sets become the targets")
        XCTAssertTrue(TrainingRoutineChanges(routine: before, after: before).isEmpty)
        let fewer = routine([movement(bench, done: 0, pending: 2), movement(row, done: 0, pending: 3)])
        XCTAssertEqual(TrainingRoutineChanges(routine: before, after: fewer).caption(), "−2 sets Bench press")
        var rested = before
        rested.movements[1].restSeconds = 180
        XCTAssertEqual(TrainingRoutineChanges(routine: before, after: rested).caption(), "Order or settings changed")
        let swapped = routine([before.movements[1], before.movements[0]])
        XCTAssertTrue(TrainingRoutineChanges(routine: before, after: swapped).other)
        XCTAssertTrue(TrainingRoutineChanges(routine: before, after: swapped).named.isEmpty)
    }

    func testRoutineChangesMatchRepeatsByOccurrenceAndIgnoreTheLoggingMode() {
        let before = routine([movement(bench, done: 0, pending: 3), movement(row, done: 0, pending: 2), movement(bench, done: 0, pending: 2)])
        var after = before
        after.movements[2].sets.removeLast()
        XCTAssertEqual(TrainingRoutineChanges(routine: before, after: after).named, [.sets(name: "Bench press", delta: -1)])
        var moded = before
        moded.movements[1].exercise.mode = .bodyweight
        let changes = TrainingRoutineChanges(routine: before, after: moded)
        XCTAssertTrue(changes.named.isEmpty, "a mode change is not a drop and an add")
        XCTAssertTrue(changes.other)
    }

    func testRoutineChangesSupersetGroupingCountsOnlyAmongMatchedExercises() {
        let before = routine([movement(bench, done: 0, pending: 3, superset: "g"), movement(row, done: 0, pending: 3, superset: "g"),
                              movement(fly, done: 0, pending: 3)])
        // Dropping a partner is named; the group it leaves behind is not another change.
        var dropped = before
        dropped.movements.remove(at: 1)
        let drop = TrainingRoutineChanges(routine: before, after: dropped)
        XCTAssertEqual(drop.named, [.dropped(name: TrainingCatalog.displayName(row))])
        XCTAssertFalse(drop.other)
        // Pairing bench with fly instead of row is a grouping change.
        var regrouped = before
        regrouped.movements[1].supersetID = nil
        regrouped.movements[2].supersetID = "g"
        let regroup = TrainingRoutineChanges(routine: before, after: regrouped)
        XCTAssertTrue(regroup.named.isEmpty)
        XCTAssertTrue(regroup.other)
    }

    func testRoutineChangesSeeSetKindsAndCountUnnamedOnesInMore() {
        let before = routine([movement(bench, done: 0, pending: 3), movement(row, done: 0, pending: 3), movement(fly, done: 0, pending: 3)])
        var warmed = before
        warmed.movements[0].sets[0].kind = .warmup
        XCTAssertTrue(TrainingRoutineChanges(routine: before, after: warmed).other)
        // Three named changes and an unnamed one: two shown, "and 2 more".
        var after = warmed
        after.movements[0].sets.append(TrainingSet(weightKg: 60, reps: 8))
        after.movements[1].sets.removeLast()
        after.movements.remove(at: 2)
        let changes = TrainingRoutineChanges(routine: before, after: after)
        XCTAssertEqual(changes.named.count, 3)
        XCTAssertTrue(changes.other)
        XCTAssertEqual(changes.caption(), "+1 set Bench press · −1 set \(TrainingCatalog.displayName(row)) and\u{00A0}2\u{00A0}more")
    }

    func testUpdateComparesWhatFinishWouldWrite() throws {
        let plan = routine([movement(bench, done: 0, pending: 3)])
        var w = TrainingLogic.start(routine: plan)
        for i in 0..<2 { w.movements[0].sets[i].completed = true }
        let saved = try TrainingLogic.finished(w, at: w.startedAt.addingTimeInterval(600))
        let changes = TrainingRoutineChanges(routine: plan, after: TrainingLogic.routine(from: saved, name: plan.name))
        XCTAssertEqual(changes.named, [.sets(name: "Bench press", delta: -1)], "an unlogged set leaves the plan on Update")
    }

    func testFinishChoicesForADeletedRoutine() {
        XCTAssertEqual(TrainingFinishChoice.choices(routineID: "upper-a", routineExists: false), [.justThis, .saveNew])
        XCTAssertEqual(TrainingFinishChoice.choices(routineID: "upper-a", routineExists: true), [.keep, .saveNew, .update])
    }
}
