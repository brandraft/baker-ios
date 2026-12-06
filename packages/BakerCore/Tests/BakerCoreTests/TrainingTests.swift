import BakerLedger
import XCTest

@testable import BakerCore

final class TrainingTests: XCTestCase {
    func testEditorHistoryUsesLatestCompletedMovementAndExactPositions() {
        let exercise = TrainingCatalog.exercise("lat-pulldown")!
        let date = Date(timeIntervalSince1970: 10000)
        let first = TrainingSet(weightKg: 50, reps: 10, completed: true)
        let second = TrainingSet(weightKg: 45, reps: 8, completed: true)
        let older = TrainingWorkout(id: "older", name: "Back", startedAt: date, endedAt: date.addingTimeInterval(60),
                                    movements: [TrainingMovement(exercise: exercise, sets: [first, second, TrainingSet()])])
        var newer = older; newer.id = "newer"; newer.startedAt = date.addingTimeInterval(100); newer.endedAt = date.addingTimeInterval(160)
        newer.movements[0].sets[0].weightKg = 55
        var active = newer; active.id = "active"; active.endedAt = nil
        let history = [older, active, newer]
        XCTAssertEqual(TrainingLogic.editorHistory(for: exercise, workouts: history).map(\.weightKg), [55,45])
        XCTAssertEqual(TrainingLogic.editorHistory(for: exercise, workouts: history, excluding: "newer", before: newer.startedAt), [first, second])
        var timed = exercise; timed.mode = .timed
        XCTAssertTrue(TrainingLogic.editorHistory(for: timed, workouts: history).isEmpty)
        let movement = TrainingLogic.editorMovement(exercise, workouts: [older])
        XCTAssertEqual(movement.sets.map(\.weightKg), [50,45,45])
        XCTAssertTrue(movement.sets.allSatisfy { !$0.completed && $0.timerStartedAt == nil && $0.timerElapsedSeconds == nil })
        XCTAssertNotEqual(movement.sets[0].id, first.id)
        XCTAssertEqual(TrainingLogic.editorSet(previous: second, history: [first]).weightKg, 45)
        XCTAssertEqual(TrainingLogic.editorSet(previous: nil, history: [first]).weightKg, 50)
        XCTAssertEqual(TrainingLogic.editorMovement(exercise, workouts: []).sets[0].weightKg, 0)
    }
    func testEditorNamingAndAllModeDifferences() {
        let back = TrainingCatalog.exercise("lat-pulldown")!
        var workout = TrainingWorkout(name: "Open session", movements: [TrainingMovement(exercise: back)])
        XCTAssertEqual(TrainingLogic.routine(from: workout).name, "Back")
        workout.name = "My own name"
        XCTAssertEqual(TrainingLogic.routine(from: workout).name, "My own name")
        workout.name = "Open session"; workout.routineID = "existing"
        XCTAssertEqual(TrainingLogic.routine(from: workout).name, "Open session")
        workout.routineID = nil
        workout.movements.append(TrainingMovement(exercise: TrainingCatalog.exercise("barbell-bench-press")!))
        XCTAssertEqual(TrainingLogic.suggestedRoutineName(workout), "Lat pulldown + 1")
        var custom = back; custom.name = "My movement"; custom.category = "Custom"
        XCTAssertEqual(TrainingLogic.suggestedRoutineName(TrainingWorkout(name: "", movements: [TrainingMovement(exercise: custom)])), "My movement")
        let last = TrainingSet(weightKg: 50, reps: 8, seconds: 30)
        let next = TrainingSet(weightKg: 52.5, reps: 9, seconds: 35)
        XCTAssertEqual(TrainingLogic.editorImprovement(next, over: last, mode: .weighted, unit: .kilograms), 2.5)
        XCTAssertEqual(TrainingLogic.editorImprovement(next, over: last, mode: .bodyweight, unit: .kilograms), 1)
        XCTAssertEqual(TrainingLogic.editorImprovement(next, over: last, mode: .timed, unit: .kilograms), 5)
        XCTAssertNil(TrainingLogic.editorImprovement(next, over: last, mode: .assisted, unit: .kilograms))
        XCTAssertEqual(TrainingLogic.editorImprovement(last, over: next, mode: .assisted, unit: .kilograms), 2.5)
        XCTAssertNil(TrainingLogic.editorImprovement(last, over: last, mode: .weighted, unit: .kilograms))
    }
    func testWeightUnitsRoundTripWithoutChangingStoredLoad() {
        XCTAssertEqual(TrainingWeightUnit.pounds.displayed(100), 220.46226218, accuracy: 0.000001)
        XCTAssertEqual(TrainingWeightUnit.pounds.kilograms(220.46226218), 100, accuracy: 0.000001)
    }
    func testCatalogHasUniqueEightyExercisesAndLoggingModes() {
        XCTAssertEqual(TrainingCatalog.exercises.count, 80)
        XCTAssertEqual(Set(TrainingCatalog.exercises.map(\.id)).count, 80)
        XCTAssertEqual(TrainingCatalog.exercise("assisted-pull-up")?.mode, .assisted)
        XCTAssertEqual(TrainingCatalog.exercise("assisted-dip")?.mode, .assisted)
        for id in [
            "upper-back-machine-row", "incline-machine-chest-press", "lying-leg-curl", "hip-abduction-machine",
            "machine-preacher-curl",
        ] {
            XCTAssertEqual(TrainingCatalog.exercise(id)?.equipment, "Machine")
            XCTAssertEqual(TrainingCatalog.exercise(id)?.mode, .weighted)
        }
        XCTAssertEqual(TrainingCatalog.exercise("plank")?.mode, .timed)
        XCTAssertEqual(TrainingCatalog.exercise("push-up")?.mode, .bodyweight)
    }
    func testRoutineTargetsDoNotBecomeCompletedPerformance() throws {
        let r = TrainingLogic.fixture().routines[0]
        let w = TrainingLogic.start(routine: r)
        XCTAssertEqual(w.completedSets, 0)
        XCTAssertNotEqual(w.movements[0].sets[0].id, r.movements[0].sets[0].id)
        XCTAssertThrowsError(try TrainingLogic.finished(w))
    }
    func testOnlyCompletedSetsEnterHistoryAndTemplateStaysUnchanged() throws {
        let r = TrainingLogic.fixture().routines[0]
        let date = Date(timeIntervalSince1970: 1000)
        let w = TrainingLogic.start(routine: r, at: date)
        let done = try TrainingLogic.completing(
            w, movementID: w.movements[0].id, setID: w.movements[0].sets[0].id, weightKg: 62.5, reps: 9, seconds: 0,
            at: date)
        let saved = try TrainingLogic.finished(done, at: date.addingTimeInterval(600))
        XCTAssertEqual(saved.completedSets, 1)
        XCTAssertEqual(saved.movements.count, 1)
        XCTAssertEqual(saved.movements[0].sets[0].weightKg, 62.5)
        XCTAssertEqual(r.movements[0].sets[0].weightKg, 60)
        XCTAssertNil(saved.restEndsAt)
    }
    func testRoutineEditCascadesThroughDefaultsAndKeepsDeliberateBackOff() {
        let exercise = TrainingCatalog.exercise("barbell-bench-press")!
        var movement = TrainingLogic.editorMovement(exercise, workouts: [])
        func edit(_ index: Int, _ load: Double) {
            let followers = TrainingLogic.matchingFollowers(after: index, in: movement)
            movement.sets[index].weightKg = load
            TrainingLogic.applyPrescription(movement.sets[index], to: followers, in: &movement)
        }
        edit(0, 60)
        XCTAssertEqual(movement.sets.map(\.weightKg), [60, 60, 60])
        edit(1, 20)
        XCTAssertEqual(movement.sets.map(\.weightKg), [60, 20, 20])
        edit(0, 65)
        XCTAssertEqual(movement.sets.map(\.weightKg), [65, 20, 20])
    }

    func testRoutineEditStopsAtKindOrValueBoundaryEvenWhenTypingPassesThroughThatValue() {
        let exercise = TrainingCatalog.exercise("barbell-bench-press")!
        for boundary in [TrainingSet(kind: .drop, weightKg: 20), TrainingSet(weightKg: 6)] {
            let rows = [TrainingSet(weightKg: 20), TrainingSet(weightKg: 20), boundary, TrainingSet(weightKg: 20)]
            var movement = TrainingMovement(exercise: exercise, sets: rows)
            let followers = TrainingLogic.matchingFollowers(after: 0, in: movement)
            for load in [6.0, 60.0] {
                movement.sets[0].weightKg = load
                TrainingLogic.applyPrescription(movement.sets[0], to: followers, in: &movement)
            }
            XCTAssertEqual(movement.sets[1].weightKg, 60)
            XCTAssertEqual(Array(movement.sets.suffix(2)), Array(rows.suffix(2)))
        }
    }

    func testFirstCompletionCarriesOnlyThroughMatchingPendingPlans() throws {
        for startingLoad in [0.0, 20.0, 60.0] {
            let exercise = startingLoad == 0 ? "incline-dumbbell-press" : "barbell-bench-press"
            let rows = (0..<3).map { _ in TrainingSet(weightKg: startingLoad, reps: 8) }
            let drop = TrainingSet(kind: .drop, weightKg: 40, reps: 8)
            let movement = TrainingMovement(exercise: TrainingCatalog.exercise(exercise)!,
                                            sets: rows + [drop, TrainingSet(weightKg: startingLoad)])
            let workout = TrainingWorkout(name: "Straight sets", movements: [movement])
            let logged = startingLoad == 60 ? 62.5 : 60
            let result = try TrainingLogic.completing(workout, movementID: movement.id, setID: rows[0].id,
                                                      weightKg: logged, reps: 8, seconds: 0)
            for index in [1, 2] {
                XCTAssertEqual(TrainingComparison.suggestion(for: index, movement: result.movements[0], previous: []).weightKg, logged)
            }
            XCTAssertEqual(result.movements[0].sets[3], drop)
            XCTAssertEqual(result.movements[0].sets[4], movement.sets[4])
            var origins: [String: String] = [:]
            TrainingLogic.recordCarry(from: rows[0].id, before: movement, after: result.movements[0], in: &origins)
            let corrected = try TrainingLogic.completing(result, movementID: movement.id, setID: rows[0].id,
                                                         weightKg: 65, reps: 10, seconds: 0, carriedFrom: origins)
            XCTAssertEqual(corrected.movements[0].sets.prefix(3).map(\.weightKg), [65, 65, 65])
            XCTAssertEqual(corrected.movements[0].sets.prefix(3).map(\.reps), [10, 10, 10])
            XCTAssertEqual(corrected.movements[0].sets.suffix(2), movement.sets.suffix(2))
        }
    }

    func testCorrectionCarriesOnlyThroughUneditedPendingFollowers() throws {
        let exercise = TrainingCatalog.exercises[0]
        let movement = TrainingMovement(exercise: exercise, sets: (0..<3).map { _ in TrainingSet(weightKg: 20) })
        let rows = movement.sets
        let workout = TrainingWorkout(name: "Correction", movements: [movement])
        let typo = try TrainingLogic.completing(workout, movementID: movement.id, setID: rows[0].id, weightKg: 6, reps: 8, seconds: 0)
        var origins: [String: String] = [:]
        TrainingLogic.recordCarry(from: rows[0].id, before: movement, after: typo.movements[0], in: &origins)
        func correct(_ w: TrainingWorkout, drafts: Set<String> = []) throws -> [Double] {
            try TrainingLogic.completing(w, movementID: movement.id, setID: rows[0].id, weightKg: 60, reps: 8,
                                         seconds: 0, draftedSetIDs: drafts, carriedFrom: origins).movements[0].sets.map(\.weightKg)
        }
        XCTAssertEqual(typo.movements[0].sets.map(\.weightKg), [6, 6, 6])
        XCTAssertEqual(try correct(typo), [60, 60, 60])
        XCTAssertEqual(try correct(typo, drafts: [rows[1].id]), [60, 6, 6])
        var edited = typo
        edited.movements[0].sets[1].weightKg = 55
        XCTAssertEqual(try correct(edited), [60, 55, 6])
        edited = typo
        edited.movements[0].sets[1].completed = true
        XCTAssertEqual(try correct(edited), [60, 6, 6])
        edited.movements[0].sets = [typo.movements[0].sets[0]]
        XCTAssertEqual(try correct(edited), [60])
    }

    private func recompleteAfterUndo(at load: Double, editedSecondLoad: Double? = nil) throws
        -> (workout: TrainingWorkout, origins: [String: String])
    {
        let rows = (0..<3).map { _ in TrainingSet(weightKg: 20, reps: 8) }
        let movement = TrainingMovement(exercise: TrainingCatalog.exercise("barbell-bench-press")!, sets: rows)
        var workout = TrainingWorkout(name: "Undo", movements: [movement])
        var origins: [String: String] = [:]
        func complete(at weight: Double) throws {
            let before = workout.movements[0]
            workout = try TrainingLogic.completing(workout, movementID: movement.id, setID: rows[0].id,
                                                   weightKg: weight, reps: 8, seconds: 0, carriedFrom: origins)
            TrainingLogic.recordCarry(from: rows[0].id, before: before, after: workout.movements[0], in: &origins)
        }
        try complete(at: 6)
        workout.movements[0].sets[0].completed = false
        workout.restEndsAt = nil
        if let editedSecondLoad { workout.movements[0].sets[1].weightKg = editedSecondLoad }
        try complete(at: load)
        return (workout, origins)
    }

    func testRecompletionAfterUndoRetainsFollowersForCorrection() throws {
        let (workout, origins) = try recompleteAfterUndo(at: 6)
        let movement = workout.movements[0]
        let corrected = try TrainingLogic.completing(workout, movementID: movement.id, setID: movement.sets[0].id,
                                                     weightKg: 60, reps: 8, seconds: 0, carriedFrom: origins)
        XCTAssertEqual(corrected.movements[0].sets.map(\.weightKg), [60, 60, 60])
    }

    func testRecompletionAfterUndoAtCorrectLoadCarriesImmediately() throws {
        let (workout, origins) = try recompleteAfterUndo(at: 60)
        XCTAssertEqual(workout.movements[0].sets.map(\.weightKg), [60, 60, 60])
        let movement = workout.movements[0]
        let corrected = try TrainingLogic.completing(workout, movementID: movement.id, setID: movement.sets[0].id,
                                                     weightKg: 62.5, reps: 8, seconds: 0, carriedFrom: origins)
        XCTAssertEqual(corrected.movements[0].sets.map(\.weightKg), [62.5, 62.5, 62.5])
    }

    func testRecompletionAfterUndoDropsCarryAtEditedRow() throws {
        let (workout, origins) = try recompleteAfterUndo(at: 6, editedSecondLoad: 55)
        let movement = workout.movements[0]
        XCTAssertTrue(origins.isEmpty)
        let corrected = try TrainingLogic.completing(workout, movementID: movement.id, setID: movement.sets[0].id,
                                                     weightKg: 60, reps: 8, seconds: 0, carriedFrom: origins)
        XCTAssertEqual(corrected.movements[0].sets.map(\.weightKg), [60, 55, 6])
    }

    func testCorrectionPreservesIndependentPlanEqualToMistypedLoadOrReps() throws {
        for last in [TrainingSet(weightKg: 62.5, reps: 8), TrainingSet(weightKg: 60, reps: 6)] {
            let first = TrainingSet(weightKg: 60, reps: 8)
            let second = TrainingSet(weightKg: 60, reps: 8)
            let movement = TrainingMovement(exercise: TrainingCatalog.exercise("barbell-bench-press")!, sets: [first, second, last])
            let workout = TrainingWorkout(name: "Correction", movements: [movement])
            let typo = try TrainingLogic.completing(workout, movementID: movement.id, setID: first.id,
                                                    weightKg: last.weightKg, reps: last.reps, seconds: 0)
            var origins: [String: String] = [:]
            TrainingLogic.recordCarry(from: first.id, before: movement, after: typo.movements[0], in: &origins)
            XCTAssertEqual(origins, [second.id: first.id])
            let corrected = try TrainingLogic.completing(typo, movementID: movement.id, setID: first.id,
                                                         weightKg: 60, reps: 8, seconds: 0, carriedFrom: origins)
            XCTAssertEqual(corrected.movements[0].sets[1].weightKg, 60)
            XCTAssertEqual(corrected.movements[0].sets[1].reps, 8)
            XCTAssertEqual(corrected.movements[0].sets[2], last)
            let relaunched = try TrainingLogic.completing(typo, movementID: movement.id, setID: first.id,
                                                          weightKg: 60, reps: 8, seconds: 0)
            XCTAssertEqual(relaunched.movements[0].sets.dropFirst(), typo.movements[0].sets.dropFirst())
        }
    }

    func testSkippingDropStartsRestForItsMovementAfterCompletedRound() throws {
        let now = Date()
        for group in [nil, "pair"] as [String?] {
            let rows = [TrainingSet(), TrainingSet(kind: .drop), TrainingSet()]
            let m = TrainingMovement(exercise: TrainingCatalog.exercises[0], sets: rows, supersetID: group)
            var workout = TrainingWorkout(name: "Drop", movements: [m])
            if let group {
                let partner = TrainingMovement(exercise: TrainingCatalog.exercises[1], sets: [TrainingSet()], supersetID: group)
                workout.movements.append(partner)
            }
            workout = try TrainingLogic.completing(workout, movementID: m.id, setID: rows[0].id, weightKg: 20, reps: 8, seconds: 0)
            if group != nil {
                let midRound = try XCTUnwrap(TrainingSessionEdit.skippingSet(rows[1].id, in: workout, selected: rows[1].id))
                XCTAssertNil(midRound.workout.restEndsAt)
                workout.movements[1].sets[0].completed = true
            }
            let result = try XCTUnwrap(TrainingSessionEdit.skippingSet(rows[1].id, in: workout, selected: rows[1].id, at: now))
            XCTAssertEqual(result.workout.restEndsAt, now.addingTimeInterval(Double(m.restSeconds)))
            XCTAssertEqual(result.skip.restingMovementID, m.id)
            XCTAssertEqual(TrainingLogic.focus(result.workout)?.setID, rows[2].id)
        }
    }

    func testDropChainsSkipRestAndUndoRestoresDropFocus() throws {
        let kinds: [TrainingSetKind] = [.work, .drop, .drop, .work]
        let movement = TrainingMovement(exercise: TrainingCatalog.exercises[0], sets: kinds.map { TrainingSet(kind: $0) })
        var workout = TrainingWorkout(name: "Chain", movements: [movement])
        let now = Date()
        for i in 0..<3 {
            workout = try TrainingLogic.completing(workout, movementID: movement.id, setID: movement.sets[i].id,
                                                  weightKg: 20, reps: 8, seconds: 0, at: now)
            XCTAssertEqual(workout.restEndsAt, i == 2 ? now.addingTimeInterval(Double(movement.restSeconds)) : nil)
            if i < 2 {
                let skip = try XCTUnwrap(TrainingSessionEdit.skippingSet(movement.sets[i + 1].id, in: workout,
                                                                        selected: movement.sets[3].id, at: now))
                XCTAssertEqual(skip.workout.restEndsAt, i == 1 ? now.addingTimeInterval(Double(movement.restSeconds)) : nil)
                let restored = try XCTUnwrap(TrainingSessionEdit.undoing(skip.skip, in: skip.workout))
                XCTAssertEqual(restored, workout)
                XCTAssertEqual(TrainingLogic.focus(restored, selectedSet: skip.skip.selectedBefore)?.setID, movement.sets[3].id)
            }
        }
    }

    func testDropInAnotherMovementHonoursSupersetRounds() throws {
        for group in [nil, "pair"] as [String?] {
            let a = TrainingMovement(exercise: TrainingCatalog.exercises[0], supersetID: group)
            let b = TrainingMovement(exercise: TrainingCatalog.exercises[1],
                                     sets: [TrainingSet(kind: .drop), TrainingSet(kind: .drop), TrainingSet()], supersetID: group)
            var workout = TrainingWorkout(name: "Pair", movements: [a, b])
            workout = try TrainingLogic.completing(workout, movementID: a.id, setID: a.sets[0].id, weightKg: 20, reps: 8, seconds: 0)
            XCTAssertEqual(workout.restEndsAt == nil, group != nil)
            workout = try TrainingLogic.completing(workout, movementID: b.id, setID: b.sets[0].id, weightKg: 20, reps: 8, seconds: 0)
            XCTAssertNil(workout.restEndsAt)
            XCTAssertEqual(TrainingLogic.nextSet(after: b.sets[0].id, in: workout), b.sets[1].id)
        }
    }

    func testTopSetLeadsStraightToDropAndDropRestsBeforeNextWorkSet() throws {
        let movement = TrainingMovement(exercise: TrainingCatalog.exercises[0],
                                       sets: [TrainingSet(), TrainingSet(kind: .drop), TrainingSet()])
        var workout = TrainingWorkout(name: "Drop set", movements: [movement])
        let now = Date()
        for (index, set) in movement.sets.enumerated() {
            workout = try TrainingLogic.completing(workout, movementID: movement.id, setID: set.id,
                                                  weightKg: 20, reps: 8, seconds: 0, at: now)
            let expectedEnd = index == 1 ? now.addingTimeInterval(Double(movement.restSeconds)) : nil
            XCTAssertEqual(workout.restEndsAt, expectedEnd)
            XCTAssertEqual(TrainingLogic.nextSet(after: set.id, in: workout), movement.sets.dropFirst(index + 1).first?.id)
        }
    }

    func testSupersetAlternatesRoundsAndRestsOnlyAfterRound() throws {
        let e = TrainingCatalog.exercises[0]
        let a = TrainingMovement(exercise: e, sets: [TrainingSet(), TrainingSet()], supersetID: "A")
        let b = TrainingMovement(exercise: e, sets: [TrainingSet(), TrainingSet(), TrainingSet()], supersetID: "A")
        var w = TrainingWorkout(name: "Pair", movements: [a, b])
        w = try TrainingLogic.completing(w, movementID: a.id, setID: a.sets[0].id, weightKg: 20, reps: 8, seconds: 0)
        XCTAssertNil(w.restEndsAt)
        XCTAssertEqual(TrainingLogic.focus(w)?.movementID, b.id)
        w = try TrainingLogic.completing(w, movementID: b.id, setID: b.sets[0].id, weightKg: 20, reps: 8, seconds: 0)
        XCTAssertNotNil(w.restEndsAt)
        XCTAssertEqual(TrainingLogic.focus(w)?.setID, a.sets[1].id)
    }
    func testRestClockAdjustmentsAndExpiry() {
        let now = Date()
        let end = now.addingTimeInterval(0.1)
        let clock = TrainingRestClock(end: end, now: now, duration: 120)
        XCTAssertEqual(clock.remaining, 1)
        XCTAssertEqual(clock.elapsed, 119)
        XCTAssertEqual(TrainingRestClock.adjustedEnd(end, by: -15, now: now), now.addingTimeInterval(1))
        XCTAssertEqual(TrainingRestClock(end: end, now: now.addingTimeInterval(1), duration: 120).remaining, 0)
        XCTAssertEqual(TrainingRestClock(end: now.addingTimeInterval(135), now: now, duration: 120).duration, 135)
    }
    func testRestPlusFifteenGrowsTotalOnlyPastIt() {
        let now = Date(timeIntervalSince1970: 1000)
        let end = now.addingTimeInterval(84)
        let longer = TrainingRestClock.extended(end, total: 120, by: 15, now: now)
        XCTAssertEqual(longer.end, now.addingTimeInterval(99))
        XCTAssertEqual(longer.total, 120)
        let past = TrainingRestClock.extended(now.addingTimeInterval(115), total: 120, by: 15, now: now)
        XCTAssertEqual(past.total, 130)
    }
    func testRestTotalFallsBackToTheMovementJustLogged() throws {
        let now = Date(timeIntervalSince1970: 1000)
        let press = TrainingMovement(exercise: try XCTUnwrap(TrainingCatalog.exercise("incline-dumbbell-press")),
            sets: [TrainingSet(completed: true), TrainingSet(completed: true)], restSeconds: 120)
        let pulldown = TrainingMovement(exercise: try XCTUnwrap(TrainingCatalog.exercise("lat-pulldown")),
            sets: [TrainingSet(), TrainingSet()], restSeconds: 90)
        var w = TrainingWorkout(name: "A", movements: [press, pulldown], restEndsAt: now.addingTimeInterval(84))
        XCTAssertEqual(TrainingRestClock.fallbackTotal(for: w, now: now), 120)
        w.restEndsAt = now.addingTimeInterval(150)
        XCTAssertEqual(TrainingRestClock.fallbackTotal(for: w, now: now), 150, "never less than the time left")
        w.movements[1].sets[0].completed = true
        w.restEndsAt = now.addingTimeInterval(30)
        XCTAssertEqual(TrainingRestClock.fallbackTotal(for: w, now: now), 90)
        w.restEndsAt = nil
        w.movements = []
        XCTAssertEqual(TrainingRestClock.fallbackTotal(for: w, now: now), 0)
    }
    func testStopwatchAndComparisonSetFormats() {
        let set = TrainingSet(weightKg: 62.5, reps: 8, seconds: 75)
        XCTAssertEqual(TrainingFormat.totalMinutesClock(set.seconds), "1:15")
        XCTAssertEqual(TrainingFormat.comparisonSet(set, mode: .weighted, unit: .kilograms), "62.5 kg × 8")
        XCTAssertEqual(TrainingFormat.comparisonSet(set, mode: .bodyweight, unit: .kilograms), "8 reps")
        XCTAssertEqual(TrainingFormat.comparisonSet(set, mode: .timed, unit: .kilograms), "75 sec")
    }

    func testTrainingDisplayFormats() {
        let hold = TrainingSet(seconds: 75)
        XCTAssertEqual(TrainingFormat.compactSet(hold, mode: .timed, unit: .kilograms), "1:15")
        XCTAssertEqual(TrainingFormat.load(hold, mode: .timed, unit: .kilograms), "75 s")
        XCTAssertEqual(TrainingFormat.totalMinutesClock(3661), "61:01")
        XCTAssertEqual(TrainingFormat.clock(3661), "1:01:01")
        XCTAssertEqual(TrainingFormat.number(1234.125), "1234.12")
        XCTAssertEqual(TrainingDelta.down(1).text, "−1%")
    }

    func testFinishDeltaAndRecordsFormatting() throws {
        XCTAssertEqual(TrainingDelta(now: 6605, before: 6476), .up(2))
        XCTAssertEqual(TrainingDelta(now: 6476, before: 6605), .down(2))
        XCTAssertEqual(TrainingDelta(now: 100, before: 100), .same)
        XCTAssertEqual(TrainingDelta(now: 97.5, before: 100), .down(2), "half rounds up, as Math.round does")
        XCTAssertNil(TrainingDelta(now: 10, before: 0))
        XCTAssertEqual(TrainingDelta(fraction: 0.12).signedText, "+12%")
        XCTAssertEqual(TrainingDelta(fraction: -0.031).signedText, "−3%")
        XCTAssertEqual(TrainingDelta(fraction: 0.003).signedText, "same")
        XCTAssertEqual(TrainingDelta.up(2).text, "2%")
        XCTAssertTrue(TrainingDelta.up(2).improved)
        XCTAssertFalse(TrainingDelta.same.improved)

        let now = Date(timeIntervalSince1970: 100_000)
        let proof = TrainingLogic.workoutProof(at: now, finished: true, resting: false)
        let workout = try XCTUnwrap(proof.active)
        let summary = TrainingFinishSummary(workout: workout, history: proof.workouts, unit: .kilograms, now: now)
        XCTAssertEqual(summary.volume, 6604.5)
        XCTAssertEqual(summary.baseline, 6476)
        XCTAssertEqual(summary.delta, .up(2))
        XCTAssertEqual(summary.minutes, 58)
        XCTAssertEqual(summary.sets, 16)
        XCTAssertEqual(summary.records.map(\.load), ["62.5 × 8", "24 × 9"])
        XCTAssertEqual(summary.records.map(\.gain), ["2.5 kg", "2 kg"])
        XCTAssertEqual(summary.records.first?.spoken, "Record: Barbell bench press, 62.5 kilograms for 8")
        XCTAssertEqual(summary.spoken, "6,605 kilograms lifted, up 2 percent on last time")
        let first = TrainingFinishSummary(workout: workout, history: [], unit: .kilograms, now: now)
        XCTAssertNil(first.delta)
        XCTAssertEqual(first.spoken, "6,605 kilograms lifted")
    }
    func testWorkoutCopyAndOneIncrementPerKit() throws {
        let press = try XCTUnwrap(TrainingCatalog.exercise("incline-dumbbell-press"))
        let pulldown = try XCTUnwrap(TrainingCatalog.exercise("lat-pulldown"))
        let plank = try XCTUnwrap(TrainingCatalog.exercise("plank"))
        XCTAssertEqual(TrainingFormat.next(sets: 3, set: TrainingSet(weightKg: 55, reps: 10), mode: .weighted, unit: .kilograms), "3 × 10 · 55 kg")
        XCTAssertEqual(TrainingFormat.next(sets: 3, set: TrainingSet(seconds: 45), mode: .timed, unit: .kilograms), "3 × 45 s")
        XCTAssertEqual(TrainingFormat.next(sets: 2, set: TrainingSet(weightKg: 0, reps: 12), mode: .bodyweight, unit: .kilograms), "2 × 12")
        XCTAssertEqual(TrainingFormat.load(TrainingSet(weightKg: 22, reps: 9), mode: .weighted, unit: .kilograms), "22 × 9")
        XCTAssertEqual(TrainingFormat.load(TrainingSet(seconds: 45), mode: .timed, unit: .kilograms), "45 s")
        XCTAssertEqual(TrainingFormat.load(TrainingSet(reps: 9), mode: .bodyweight, unit: .kilograms), "9 reps")
        XCTAssertEqual(TrainingFormat.clock(38 * 60 + 12), "38:12")
        XCTAssertEqual(TrainingFormat.clock(3725), "1:02:05")
        XCTAssertEqual(TrainingFormat.grouped(6605.4), "6,605")
        XCTAssertEqual(TrainingLogic.increment(exercise: press, unit: .kilograms), 2)
        XCTAssertEqual(TrainingLogic.increment(exercise: pulldown, unit: .kilograms), 1.25)
        XCTAssertEqual(TrainingLogic.increment(exercise: try XCTUnwrap(TrainingCatalog.exercise("barbell-bench-press")), unit: .kilograms), 2.5)
        XCTAssertEqual(TrainingLogic.increment(exercise: try XCTUnwrap(TrainingCatalog.exercise("leg-press")), unit: .kilograms), 1.25)
        XCTAssertEqual(TrainingComparison.repetitionIncrement(for: plank.mode), 5)
        XCTAssertEqual(TrainingLogic.loadScale(equipment: "Barbell", unit: .kilograms).range, 20...200)
        XCTAssertEqual(TrainingLogic.loadScale(equipment: "Barbell", unit: .kilograms).step, 2.5)
    }
    /// Cables and machines move by the smallest plate; a barbell by a pair of them; dumbbells keep 2 kg racks.
    func testLoadStepsPerKitInBothUnits() throws {
        let expected: [(String, Double, Double, Int, Int)] = [
            ("Barbell", 2.5, 5, 4, 4), ("Dumbbell", 2, 5, 5, 5), ("Cable", 1.25, 2.5, 4, 4),
            ("Machine", 1.25, 2.5, 4, 4), ("Custom", 1.25, 2.5, 4, 4)]
        for (kit, kg, lb, kgMajor, lbMajor) in expected {
            XCTAssertEqual(TrainingLogic.loadScale(equipment: kit, unit: .kilograms).step, kg, kit)
            XCTAssertEqual(TrainingLogic.loadScale(equipment: kit, unit: .pounds).step, lb, kit)
            XCTAssertEqual(TrainingLogic.loadScale(equipment: kit, unit: .kilograms).major, kgMajor, kit)
            XCTAssertEqual(TrainingLogic.loadScale(equipment: kit, unit: .pounds).major, lbMajor, kit)
        }
        // Values logged on the old grids stay on the new ones: 62.5 on a barbell, 22 on dumbbells, 45 on a machine.
        func onGrid(_ value: Double, _ kit: String) -> Bool {
            let scale = TrainingLogic.loadScale(equipment: kit, unit: .kilograms)
            let steps = (value - scale.range.lowerBound) / scale.step
            return abs(steps - steps.rounded()) < 1e-9
        }
        XCTAssertTrue(onGrid(62.5, "Barbell"))
        XCTAssertTrue(onGrid(22, "Dumbbell"))
        XCTAssertTrue(onGrid(45, "Machine"))
        XCTAssertTrue(onGrid(31.25, "Cable"))
    }
    /// Less assistance is progress: the assisted nudge goes down a step, stops at 0 and hides at none.
    func testAssistedNudgeGoesDownAndStopsAtZero() throws {
        let dip = try XCTUnwrap(TrainingCatalog.exercises.first { $0.mode == .assisted })
        let row = try XCTUnwrap(TrainingCatalog.exercise("seated-cable-row"))
        XCTAssertEqual(TrainingLogic.loadNudge(exercise: dip, unit: .kilograms), -1.25)
        XCTAssertEqual(TrainingLogic.nudged(20, exercise: dip, unit: .kilograms), 18.75)
        XCTAssertEqual(TrainingLogic.nudged(1, exercise: dip, unit: .kilograms), 0)
        XCTAssertNil(TrainingLogic.nudged(0, exercise: dip, unit: .kilograms))
        XCTAssertEqual(TrainingLogic.nudged(30, exercise: row, unit: .kilograms), 31.25)
        XCTAssertEqual(TrainingLogic.nudged(0, exercise: row, unit: .pounds), 2.5)
    }
    func testWorkoutFocusSelectionVolumeAndRecord() throws {
        let exercise = try XCTUnwrap(TrainingCatalog.exercise("barbell-bench-press"))
        let prior = TrainingMovement(exercise: exercise, sets: [TrainingSet(weightKg: 50, reps: 8, completed: true)])
        let movement = TrainingMovement(exercise: exercise, sets: [TrainingSet(weightKg: 60, reps: 8, completed: true), TrainingSet()])
        let timed = TrainingMovement(exercise: try XCTUnwrap(TrainingCatalog.exercise("plank")))
        let w = TrainingWorkout(name: "A", movements: [movement, timed])
        XCTAssertEqual(TrainingLogic.focus(w, selectedSet: movement.sets[0].id)?.setID, movement.sets[0].id)
        XCTAssertEqual(TrainingLogic.focus(w, selectedSet: "removed")?.setID, movement.sets[1].id)
        XCTAssertEqual(TrainingLogic.nextSet(after: movement.sets[0].id, in: w), movement.sets[1].id)
        XCTAssertEqual(TrainingLogic.liftedVolume(w, unit: .kilograms), [480])
        let history = [TrainingWorkout(name: "A", endedAt: w.startedAt, movements: [prior])]
        XCTAssertEqual(TrainingLogic.weightRecords(w, history: history).first?.gain, 10)
        XCTAssertEqual(TrainingLogic.scale(exercise: exercise, weight: true, unit: .kilograms).step, 2.5)
        XCTAssertEqual(TrainingLogic.scale(exercise: timed.exercise, weight: false, unit: .kilograms).step, 5)
    }

    func testTimedSetsAndAssistanceValidation() throws {
        let timed = TrainingMovement(exercise: TrainingCatalog.exercise("plank")!)
        let w = TrainingWorkout(name: "Hold", movements: [timed])
        XCTAssertThrowsError(
            try TrainingLogic.completing(
                w, movementID: timed.id, setID: timed.sets[0].id, weightKg: 0, reps: 0, seconds: 0))
        let done = try TrainingLogic.completing(
            w, movementID: timed.id, setID: timed.sets[0].id, weightKg: 20, reps: 12, seconds: 43)
        XCTAssertEqual(done.movements[0].sets[0].seconds, 43)
        XCTAssertEqual(done.movements[0].sets[0].weightKg, 0)
        XCTAssertEqual(done.movements[0].sets[0].reps, 0)
        XCTAssertNil(TrainingLogic.maximumWeight(for: "assisted-pull-up", workouts: TrainingLogic.fixture().workouts))
    }
    func testPreviousUsesLatestSessionAndLastAvailableSet() {
        let fixture = TrainingLogic.fixture()
        XCTAssertEqual(
            TrainingLogic.previousSet(for: "barbell-bench-press", index: 10, workouts: fixture.workouts)?.weightKg, 60)
        XCTAssertNil(TrainingLogic.previousSet(for: "leg-press", index: 0, workouts: fixture.workouts))
    }
    @MainActor func testTodayCardSelectsTheWorkoutForItsDay() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let date = try XCTUnwrap(YouDates.date("2026-11-29")).addingTimeInterval(17 * 3600)
        let model = TrainingModel(ledger: LocalLedger(directory: directory), fixture: true, fixtureDate: date, todaySample: true)
        await model.load()
        let active = try XCTUnwrap(model.workout(on: "2026-11-29", timeZone: .gmt))
        XCTAssertNil(active.endedAt)
        XCTAssertEqual(active.completedSets, 9)
        XCTAssertEqual(active.movements.flatMap(\.sets).count, 16)
        let finished = try XCTUnwrap(model.workout(on: "2026-11-27", timeZone: .gmt))
        XCTAssertNotNil(finished.endedAt)
        XCTAssertEqual(finished.completedSets, 18)
        XCTAssertNil(model.workout(on: "2026-11-28", timeZone: .gmt))
    }

    @MainActor func testNewSessionAndFinishUseTheFixtureClock() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let date = Date(timeIntervalSince1970: 10_000)
        let model = TrainingModel(ledger: LocalLedger(directory: directory), fixture: true, fixtureDate: date)
        await model.load()
        let discarded = await model.discard()
        XCTAssertTrue(discarded)
        let routine = try XCTUnwrap(model.state.routines.first)
        let started = await model.start(routine)
        XCTAssertTrue(started)
        let workout = try XCTUnwrap(model.state.active)
        let movement = try XCTUnwrap(workout.movements.first)
        let set = try XCTUnwrap(movement.sets.first)
        let completed = await model.complete(movementID: movement.id, setID: set.id, weightKg: 10, reps: 5, seconds: 0)
        XCTAssertTrue(completed)
        let displayedEnd = model.currentDate
        XCTAssertLessThanOrEqual(workout.startedAt, displayedEnd)
        let saved = await model.finish(workoutID: workout.id, name: workout.name, note: "")
        XCTAssertTrue(saved)
        let savedEnd = try XCTUnwrap(model.state.workouts.last?.endedAt)
        XCTAssertGreaterThanOrEqual(savedEnd, displayedEnd)
        XCTAssertLessThanOrEqual(savedEnd, model.currentDate)
    }

    @MainActor func testCompletedSetResumesAcrossFreshModelAndFinishIsNotDuplicated() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let ledger = LocalLedger(directory: dir)
        let model = TrainingModel(ledger: ledger)
        await model.load()
        let started = await model.start(TrainingLogic.fixture().routines[0])
        XCTAssertTrue(started)
        let start = Date(timeIntervalSince1970: 10_000)
        let updated = await model.updateActive { $0.startedAt = start }
        XCTAssertTrue(updated)
        let draft = model.state.active!
        let completed = await model.complete(
            movementID: draft.movements[0].id, setID: draft.movements[0].sets[0].id, weightKg: 55, reps: 8, seconds: 0)
        XCTAssertTrue(completed)
        let reopened = TrainingModel(ledger: LocalLedger(directory: dir))
        await reopened.load()
        XCTAssertEqual(reopened.state.active?.completedSets, 1)
        let displayedEnd = start.addingTimeInterval(119)
        let live = try XCTUnwrap(reopened.state.active)
        let shown = TrainingFinishSummary(workout: live, history: [], unit: .kilograms, now: displayedEnd)
        XCTAssertEqual(shown.minutes, 1)
        let saved = await reopened.finish(name: "Actual work", note: "", endedAt: displayedEnd, saveRoutine: true)
        let receipt = try XCTUnwrap(reopened.state.workouts.first)
        XCTAssertEqual(receipt.endedAt, displayedEnd)
        XCTAssertEqual(TrainingLogic.sessionMinutes(receipt, now: start.addingTimeInterval(121)), shown.minutes)
        XCTAssertTrue(saved)
        let retry = await reopened.finish(name: "Actual work", note: "")
        XCTAssertFalse(retry)
        XCTAssertEqual(reopened.state.workouts.count, 1)
        XCTAssertNil(reopened.state.active)
        XCTAssertEqual(reopened.state.routines.count, 1)
        XCTAssertTrue(reopened.hasSavedRoutine(for: draft.id))
        let receiptSave = await reopened.saveRoutine(fromWorkoutID: draft.id)
        XCTAssertTrue(receiptSave)
        XCTAssertEqual(reopened.state.routines.count, 1)
    }
    func testFinishAndReceiptAgreeOnWholeMinutesHalfPercentAndZeroBaseline() throws {
        let exercise = try XCTUnwrap(TrainingCatalog.exercise("barbell-bench-press"))
        let start = Date(timeIntervalSince1970: 10_000)
        func workout(_ date: Date, load: Double) -> TrainingWorkout {
            TrainingWorkout(name: "A", routineID: "A", startedAt: date,
                            endedAt: date.addingTimeInterval(38 * 60 + 40),
                            movements: [TrainingMovement(exercise: exercise, sets: [TrainingSet(weightKg: load, reps: 1, completed: true)])])
        }
        let current = workout(start, load: 199)
        let now = start.addingTimeInterval(38 * 60 + 40)
        var live = current
        live.endedAt = nil
        let routine = TrainingRoutine(id: "A", name: "A")
        for load in [200.0, 0.0] {
            let past = [workout(start.addingTimeInterval(-86400), load: load)]
            let finish = TrainingFinishSummary(workout: live, history: past, unit: .kilograms, now: now)
            let receipt = TrainingLogic.sessionSummary(current, history: past, unit: .kilograms, now: now)
            XCTAssertEqual(finish.minutes, 38)
            XCTAssertEqual(receipt.minutes, finish.minutes)
            XCTAssertEqual(TrainingLogic.sessionMinutes(current, now: now), receipt.minutes)
            XCTAssertEqual(TrainingLogic.sessionMinutes(live, now: now), receipt.minutes)
            XCTAssertEqual(TrainingLogic.sessionSummary(live, history: past, unit: .kilograms, now: now).minutes, receipt.minutes)
            XCTAssertEqual(TrainingLogic.routineMinutes(routine, workouts: past + [current]), receipt.minutes)
            let seed = TrainingLogic.editMinutes(current, now: now)
            XCTAssertEqual(seed, receipt.minutes)
            XCTAssertEqual(TrainingLogic.editedEnd(original: current, start: start, minutes: seed, now: now), current.endedAt)
            XCTAssertEqual(TrainingLogic.editedEnd(original: current, start: start, minutes: seed + 1, now: now),
                           start.addingTimeInterval(39 * 60))
            // A moved start with the minutes unchanged keeps the exact duration, seconds included.
            let moved = start.addingTimeInterval(-15 * 60)
            XCTAssertEqual(TrainingLogic.editedEnd(original: current, start: moved, minutes: seed, now: now),
                           moved.addingTimeInterval(try XCTUnwrap(current.endedAt).timeIntervalSince(current.startedAt)))
            // With no saved session to keep, the end is the start plus the minutes.
            XCTAssertEqual(TrainingLogic.editedEnd(original: nil, start: start, minutes: seed, now: now),
                           start.addingTimeInterval(Double(seed) * 60))
            XCTAssertEqual(finish.baseline, load > 0 ? load : nil)
            XCTAssertEqual(receipt.baseline, finish.baseline)
            XCTAssertEqual(finish.delta, load > 0 ? .same : nil)
            XCTAssertEqual(receipt.change, load > 0 ? 0 : nil)
        }
    }

    @MainActor func testUndoMiddleRoutineRestoresNextRoutine() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let model = TrainingModel(ledger: LocalLedger(directory: dir))
        await model.load()
        for name in ["A", "B", "C"] {
            _ = await model.saveRoutine(TrainingRoutine(name: name, movements: TrainingLogic.fixture().routines[0].movements))
        }
        let routines = model.state.routines
        XCTAssertEqual(routines.map(\.name), ["A", "B", "C"])
        let history = [TrainingWorkout(name: "A", routineID: routines[0].id)]
        func next() -> String? { TrainingLogic.nextRoutine(model.state.routines, workouts: history)?.id }
        let before = next()
        XCTAssertEqual(before, routines[1].id)
        _ = await model.deleteRoutine(routines[1].id)
        XCTAssertEqual(next(), routines[2].id)
        _ = await model.restoreDeletedRoutine(routines[1], at: 1)
        XCTAssertEqual(model.state.routines.map(\.id), routines.map(\.id))
        XCTAssertEqual(next(), before)
    }

    @MainActor func testSeveralRoutinesAndWorkoutsDeleteInOneSaveWithTombstones() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let model = TrainingModel(ledger: LocalLedger(directory: dir))
        await model.load()
        for name in ["A", "B", "C"] { _ = await model.saveRoutine(TrainingRoutine(name: name, movements: TrainingLogic.fixture().routines[0].movements)) }
        let doomed = Set(model.state.routines.filter { $0.name != "B" }.map(\.id))
        let routine = try XCTUnwrap(model.state.routines.first { doomed.contains($0.id) })
        let deleted = await model.deleteRoutines(doomed)
        XCTAssertTrue(deleted)
        XCTAssertEqual(model.state.routines.map(\.name), ["B"])
        XCTAssertTrue(doomed.allSatisfy { model.state.deletedIDs[$0] != nil }, "tombstones keep imports from reviving them")
        let reopened = TrainingModel(ledger: LocalLedger(directory: dir))
        await reopened.load()
        XCTAssertEqual(reopened.state.routines.map(\.name), ["B"])
        let restoredRoutine = await reopened.restoreDeletedRoutine(routine, at: 0)
        XCTAssertTrue(restoredRoutine)
        await reopened.load()
        XCTAssertNil(reopened.state.deletedIDs[routine.id])
        XCTAssertEqual(reopened.state.routines.map(\.name), ["A", "B"])
        let secondUndo = await reopened.restoreDeletedRoutine(routine, at: 0)
        XCTAssertTrue(secondUndo)
        XCTAssertEqual(reopened.state.routines.filter { $0.id == routine.id }.count, 1)
        let workout = try XCTUnwrap(TrainingLogic.fixture().workouts.first)
        _ = await reopened.change { $0.workouts.append(workout) }
        let deletedWorkout = await reopened.deleteWorkout(workout.id)
        XCTAssertTrue(deletedWorkout)
        let tombstone = try XCTUnwrap(reopened.state.deletedIDs[workout.id])
        let restored = await reopened.restoreDeletedWorkout(workout)
        XCTAssertTrue(restored)
        XCTAssertNil(reopened.state.deletedIDs[workout.id])
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(reopened.state.workouts.first).updatedAt, tombstone,
                                    "the restored copy is newer than its tombstone, so imports keep it")
        let again = await reopened.restoreDeletedWorkout(workout)
        XCTAssertTrue(again, "a second Undo is a no-op, not a duplicate")
        XCTAssertEqual(reopened.state.workouts.count, 1)
        await reopened.load()
        XCTAssertNil(reopened.state.deletedIDs[workout.id])
        XCTAssertEqual(reopened.state.workouts.map(\.id), [workout.id])
        let none = await reopened.deleteWorkouts([])
        XCTAssertTrue(none)
    }
    @MainActor func testFailedSaveRetainsPreviousState() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let model = TrainingModel(ledger: LocalLedger(directory: dir))
        await model.load()
        _ = await model.start()
        let original = model.state
        let failed = await model.updateActive { $0.name = "" }
        XCTAssertFalse(failed)
        XCTAssertEqual(model.state, original)
        XCTAssertEqual(model.errorKey, "training.saveFailed")
    }
    @MainActor func testDiskWriteFailureKeepsCompletedStateUnchanged() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let model = TrainingModel(ledger: LocalLedger(directory: dir)); await model.load()
        _ = await model.start(TrainingLogic.fixture().routines[0])
        let original = model.state
        let file = dir.appendingPathComponent("ledger.json")
        try FileManager.default.moveItem(at: file, to: dir.appendingPathComponent("preserved.json"))
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        let movement = original.active!.movements[0]
        let succeeded = await model.complete(movementID: movement.id, setID: movement.sets[0].id, weightKg: 50, reps: 8, seconds: 0)
        XCTAssertFalse(succeeded)
        XCTAssertEqual(model.state, original)
        XCTAssertEqual(model.errorKey, "training.saveFailed")
    }
    @MainActor func testOpenSessionAndRoutineSaveAreRepeatSafeAcrossReopening() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let model = TrainingModel(ledger: LocalLedger(directory: dir))
        await model.load()
        let started = await model.start()
        XCTAssertTrue(started)
        let workoutID = model.state.active!.id
        let repeatedStart = await model.start()
        XCTAssertFalse(repeatedStart)
        XCTAssertEqual(model.state.active?.id, workoutID)
        let movement = TrainingMovement(exercise: TrainingCatalog.exercise("push-up")!)
        let added = await model.updateActive { $0.movements = [movement] }
        XCTAssertTrue(added)
        let completed = await model.complete(
            movementID: movement.id, setID: movement.sets[0].id, weightKg: 0, reps: 10, seconds: 0)
        XCTAssertTrue(completed)
        let finished = await model.finish(name: "Open session", note: "")
        XCTAssertTrue(finished)
        let repeatedFinish = await model.finish(name: "Open session", note: "")
        XCTAssertFalse(repeatedFinish)
        let saved = await model.saveRoutine(fromWorkoutID: workoutID)
        XCTAssertTrue(saved)
        let routine = model.state.routines.first!
        let repeatedSave = await model.saveRoutine(fromWorkoutID: workoutID)
        XCTAssertTrue(repeatedSave)
        XCTAssertEqual(model.state.routines, [routine])
        let reopened = TrainingModel(ledger: LocalLedger(directory: dir))
        await reopened.load()
        XCTAssertTrue(reopened.hasSavedRoutine(for: workoutID))
        let savedAgain = await reopened.saveRoutine(fromWorkoutID: workoutID)
        XCTAssertTrue(savedAgain)
        XCTAssertEqual(reopened.state.workouts.count, 1)
        XCTAssertEqual(reopened.state.routines.count, 1)
        XCTAssertEqual(reopened.state.routines[0].id, routine.id)
        XCTAssertEqual(reopened.state.routines[0].movements, routine.movements)
        XCTAssertEqual(reopened.state.routines[0].updatedAt.timeIntervalSince1970, routine.updatedAt.timeIntervalSince1970, accuracy: 0.001)
        XCTAssertFalse(routine.movements[0].sets[0].completed)
        XCTAssertEqual(routine.movements[0].sets[0].reps, 10)
    }

    @MainActor func testRoutineSaveFailureCanRetryWithoutClaimingSuccess() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let model = TrainingModel(ledger: LocalLedger(directory: dir), fixture: true)
        await model.load()
        let workoutID = model.state.workouts[0].id
        let original = model.state
        let file = dir.appendingPathComponent("ledger.json")
        let preserved = dir.appendingPathComponent("preserved.json")
        try FileManager.default.moveItem(at: file, to: preserved)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        let failed = await model.saveRoutine(fromWorkoutID: workoutID)
        XCTAssertFalse(failed)
        XCTAssertEqual(model.errorKey, "training.saveFailed")
        XCTAssertFalse(model.hasSavedRoutine(for: workoutID))
        XCTAssertEqual(model.state, original)
        try FileManager.default.removeItem(at: file)
        try FileManager.default.moveItem(at: preserved, to: file)
        let retried = await model.saveRoutine(fromWorkoutID: workoutID)
        XCTAssertTrue(retried)
        XCTAssertTrue(model.hasSavedRoutine(for: workoutID))
        XCTAssertNil(model.errorKey)
    }

    @MainActor func testFinishRetryBelongsToOriginalSessionWhileAnotherIsActive() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let model = TrainingModel(ledger: LocalLedger(directory: dir), fixture: true)
        await model.load()
        let workoutID = model.state.active!.id
        let saved = await model.finish(workoutID: workoutID, name: "Open session", note: "Original", saveRoutine: true)
        XCTAssertTrue(saved)
        let original = model.state.workouts.first { $0.id == workoutID }!
        let started = await model.start()
        XCTAssertTrue(started)
        let newSession = model.state.active!
        let retried = await model.finish(workoutID: workoutID, name: "Changed", note: "Retry", saveRoutine: true)
        XCTAssertTrue(retried)
        XCTAssertEqual(model.state.active, newSession)
        XCTAssertEqual(model.state.workouts.filter { $0.id == workoutID }, [original])
        XCTAssertEqual(model.state.workouts.count, 2) // one pre-existing fixture plus this session
        XCTAssertEqual(model.state.routines.count, 2)
        let staleID = await model.finish(workoutID: "missing-session", name: "Open session", note: "")
        XCTAssertFalse(staleID)
        XCTAssertEqual(model.state.active, newSession)
    }

}
