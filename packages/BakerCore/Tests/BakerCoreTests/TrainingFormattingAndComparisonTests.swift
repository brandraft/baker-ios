import XCTest
import BakerLedger
import BakerNutrition
@testable import BakerCore

final class TrainingFormattingAndComparisonTests: XCTestCase {
    // MARK: - S8 Training B

    func testUpdateCaptionMatchesByIDSoADropOrReorderDoesNotShiftTheRest() throws {
        let bench = try XCTUnwrap(TrainingCatalog.exercise("barbell-bench-press"))
        let row = try XCTUnwrap(TrainingCatalog.exercise("seated-cable-row"))
        let fly = try XCTUnwrap(TrainingCatalog.exercise("cable-chest-fly"))
        func m(_ e: TrainingExercise, _ n: Int) -> TrainingMovement { TrainingMovement(exercise: e, sets: (0..<n).map { _ in .init(weightKg: 40, reps: 8) }) }
        let before = TrainingRoutine(name: "Upper", movements: [m(bench, 3), m(row, 3), m(fly, 3)])
        // Regenerated ids (a saved workout) are no change.
        XCTAssertEqual(TrainingRoutineChanges(routine: before, after: TrainingLogic.routine(from: TrainingLogic.start(routine: before, at: Date()))).caption(),
                       "Today’s sets become the targets")
        // Dropping the first exercise names only that drop: row and fly keep their sets, though their positions moved.
        let dropped = TrainingRoutine(name: "Upper", movements: [m(row, 3), m(fly, 3)])
        XCTAssertEqual(TrainingRoutineChanges(routine: before, after: dropped).caption(), "Bench press dropped")
        // A reorder names no sets.
        let reordered = TrainingRoutine(name: "Upper", movements: [m(row, 3), m(bench, 3), m(fly, 3)])
        XCTAssertEqual(TrainingRoutineChanges(routine: before, after: reordered).caption(), "Order or settings changed")
        // Drop, reorder and a changed set count together: two named, then "and N more".
        let both = TrainingRoutine(name: "Upper", movements: [m(fly, 2), m(row, 4)])
        XCTAssertEqual(TrainingRoutineChanges(routine: before, after: both).caption(),
                       "Bench press dropped · +1 set \(TrainingCatalog.displayName(row)) and\u{00A0}2\u{00A0}more")
    }

    func testHistoryWeeksRunMondayToSundayFilterAndOrderAcrossYearBoundary() throws {
        var calendar = TrainingLogic.historyCalendar(Calendar(identifier: .gregorian))
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        func day(_ y: Int, _ m: Int, _ d: Int) throws -> Date { try XCTUnwrap(calendar.date(from: DateComponents(year: y, month: m, day: d, hour: 18))) }
        let sunday = try day(2026, 11, 29), monday = try day(2026, 11, 23), saturday = try day(2026, 11, 21)
        let newYear = try day(2027, 1, 1), lastYear = try day(2026, 12, 29)
        let workouts = [TrainingWorkout(name: "Upper A", startedAt: monday), TrainingWorkout(name: "Lower", startedAt: sunday),
                        TrainingWorkout(name: "Upper B", startedAt: saturday), TrainingWorkout(name: "Upper A", startedAt: newYear),
                        TrainingWorkout(name: "upper c", startedAt: lastYear)]
        let all = TrainingLogic.historyWeeks(workouts, calendar: calendar)
        XCTAssertEqual(all.map { $0.workouts.map(\.startedAt) }, [[newYear, lastYear], [sunday, monday], [saturday]],
                       "Sunday closes the week Monday opened; 29 Dec and 1 Jan share a week")
        XCTAssertEqual(all[1].id, calendar.startOfDay(for: monday))
        XCTAssertEqual(calendar.component(.day, from: all[1].end), 29)
        let upper = TrainingLogic.historyWeeks(workouts, query: "  UPPER ", calendar: calendar)
        XCTAssertEqual(upper.map { $0.workouts.map(\.name) }, [["Upper A", "upper c"], ["Upper A"], ["Upper B"]])
        XCTAssertTrue(TrainingLogic.historyWeeks(workouts, query: "squat", calendar: calendar).isEmpty)
    }

    func testLiveHistoryAcrossCairoDaylightSavingChange() throws {
        var calendar = TrainingLogic.historyCalendar(Calendar(identifier: .gregorian))
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Africa/Cairo"))
        let monday = try XCTUnwrap(calendar.date(from: DateComponents(year: 2025, month: 4, day: 21)))
        let sunday = try XCTUnwrap(calendar.date(from: DateComponents(year: 2025, month: 4, day: 27)))
        let live = TrainingWorkout(name: "Live", startedAt: sunday)
        let saved = TrainingWorkout(name: "Saved", startedAt: monday)
        let weeks = TrainingLogic.historyWeeks([saved], live: live, calendar: calendar)
        XCTAssertEqual(weeks.count, 1)
        let week = try XCTUnwrap(weeks.first)
        XCTAssertEqual(week.end, sunday)
        XCTAssertEqual(week.live, live)
        XCTAssertEqual(week.workouts, [saved])
        XCTAssertEqual(TrainingLogic.historyWeeks([saved], live: live, query: "live", calendar: calendar).first?.workouts, [])
        XCTAssertNil(TrainingLogic.historyWeeks([saved], live: live, query: "saved", calendar: calendar).first?.live)
    }

    func testTrendAxisUsesPlateStepsAndPadsTheRange() {
        let bench = TrainingTrendAxis(values: [52.5, 55, 55, 57.5, 57.5, 60, 60, 60, 60, 62.5])
        XCTAssertEqual(bench.step, 5)
        XCTAssertEqual(bench.low, 50)
        XCTAssertEqual(bench.high, 65)
        XCTAssertEqual(bench.gridValues, [50, 55, 60, 65])
        XCTAssertEqual(bench.position(65), 0)
        XCTAssertEqual(bench.position(50), 1)
        // Equal values still get a band around them; never below zero.
        let flat = TrainingTrendAxis(values: [8, 8])
        XCTAssertEqual([flat.low, flat.high, flat.step], [7, 9, 1])
        XCTAssertEqual(TrainingTrendAxis(values: [0, 1]).low, 0)
        XCTAssertEqual(TrainingTrendAxis.index(at: 0.49, count: 10), 4)
        XCTAssertEqual(TrainingTrendAxis.index(at: -2, count: 10), 0)
        XCTAssertEqual(TrainingTrendAxis.index(at: 3, count: 10), 9)
        XCTAssertEqual(TrainingTrendAxis.index(at: 0.7, count: 1), 0)
    }

    func testExerciseSessionsUseTopSetsUserUnitsAndFlagRecords() throws {
        let bench = try XCTUnwrap(TrainingCatalog.exercise("barbell-bench-press"))
        var history = TrainingLogic.exerciseHistoryProof(at: Date(timeIntervalSince1970: 1_800_000_000))
        history[0].movements[0].sets.append(TrainingSet(kind: .warmup, weightKg: 200, reps: 1, completed: true))
        let sessions = TrainingLogic.exerciseSessions(for: bench, workouts: history.reversed(), unit: .kilograms)
        XCTAssertEqual(sessions.map(\.date), history.map(\.startedAt), "oldest first")
        XCTAssertEqual(sessions.map(\.value), [52.5, 55, 55, 57.5, 57.5, 60, 60, 60, 60, 62.5], "warm-ups never count")
        XCTAssertEqual(sessions.map(\.record), [false, true, false, true, false, true, false, false, false, true])
        XCTAssertEqual(sessions.last?.counts, [8, 8, 8, 7])
        let pounds = TrainingLogic.exerciseSessions(for: bench, workouts: history, unit: .pounds)
        XCTAssertEqual(try XCTUnwrap(pounds.last).value, TrainingWeightUnit.pounds.displayed(62.5), accuracy: 1e-9)
        // Timed holds report seconds; assistance improves downward.
        let plank = try XCTUnwrap(TrainingCatalog.exercise("plank"))
        let hold = TrainingWorkout(name: "Core", startedAt: Date(timeIntervalSince1970: 0), endedAt: Date(timeIntervalSince1970: 60),
                                   movements: [TrainingMovement(exercise: plank, sets: [TrainingSet(reps: 0, seconds: 45, completed: true),
                                                                                       TrainingSet(reps: 0, seconds: 60, completed: true)])])
        XCTAssertEqual(TrainingLogic.exerciseSessions(for: plank, workouts: [hold], unit: .kilograms).first?.counts, [45, 60])
        XCTAssertEqual(TrainingLogic.exerciseSessions(for: plank, workouts: [hold], unit: .kilograms).first?.value, 60)
        let assisted = TrainingExercise(id: "dip", name: "Dip", category: "Chest", equipment: "Machine", mode: .assisted)
        let dips = [30.0, 20].enumerated().map { i, load in
            TrainingWorkout(name: "D", startedAt: Date(timeIntervalSince1970: Double(i) * 1000), endedAt: Date(timeIntervalSince1970: Double(i) * 1000 + 10),
                            movements: [TrainingMovement(exercise: assisted, sets: [TrainingSet(weightKg: load, reps: 8, completed: true)])])
        }
        XCTAssertEqual(TrainingLogic.exerciseSessions(for: assisted, workouts: dips, unit: .kilograms).map(\.record), [false, true])
        XCTAssertTrue(TrainingLogic.exerciseSessions(for: assisted, workouts: [], unit: .kilograms).isEmpty)
    }

    func testNextRoutineFollowsTheMostRecentlyTrainedOne() throws {
        let state = TrainingLogic.browseProof(at: Date(timeIntervalSince1970: 1_800_000_000))
        XCTAssertEqual(state.routines.map(\.name), ["Upper A", "Lower A", "Upper B", "Lower B"])
        // Lower B was trained last, so the cycle comes back to Upper A.
        XCTAssertEqual(TrainingLogic.nextRoutine(state.routines, workouts: state.workouts)?.name, "Upper A")
        let mondayOnly = state.workouts.filter { $0.name == "Lower A" }
        XCTAssertEqual(TrainingLogic.nextRoutine(state.routines, workouts: mondayOnly)?.name, "Upper B")
        XCTAssertEqual(TrainingLogic.nextRoutine(state.routines, workouts: [])?.name, "Upper A")
        XCTAssertNil(TrainingLogic.nextRoutine([], workouts: state.workouts))
        let upper = state.routines[0]
        XCTAssertEqual(TrainingLogic.routineMinutes(upper, workouts: state.workouts), 56)
        XCTAssertNil(TrainingLogic.routineMinutes(TrainingRoutine(name: "New"), workouts: state.workouts))
        XCTAssertEqual(TrainingLogic.lastSession(of: upper, in: state.workouts)?.id, "proof-session-3")
    }

    func testSessionSummaryComparesAgainstTheRoutinesPreviousSession() throws {
        let state = TrainingLogic.browseProof(at: Date(timeIntervalSince1970: 1_800_000_000))
        let lowerB = try XCTUnwrap(state.workouts.first { $0.id == "proof-session-0" })
        let summary = TrainingLogic.sessionSummary(lowerB, history: state.workouts, unit: .kilograms, now: lowerB.startedAt)
        // Deadlift 1,500 + hip thrust 2,400 + lunge 576 + leg extension 1,575; bodyweight and timed moves add no load.
        XCTAssertEqual(summary.volume, 1500 + 2400 + 576 + 1575)
        XCTAssertEqual(summary.slices.count, 4)
        XCTAssertEqual(summary.baseline, 1425 + 2400 + 544 + 1485)
        XCTAssertEqual(summary.change, Int(((summary.volume - summary.baseline!) / summary.baseline! * 100).rounded()))
        XCTAssertEqual(summary.minutes, 52)
        XCTAssertEqual(summary.sets, 18)
        XCTAssertEqual(summary.records, 1, "the deadlift beat 95 kg")
        let first = try XCTUnwrap(state.workouts.first { $0.id == "proof-session-6" })
        XCTAssertNil(TrainingLogic.sessionSummary(first, history: state.workouts, unit: .kilograms, now: first.startedAt).change)
    }

    func testTopSetPrefersLoadThenRepsAndHonoursTheMode() {
        let sets = [TrainingSet(weightKg: 60, reps: 8), TrainingSet(weightKg: 62.5, reps: 6), TrainingSet(weightKg: 62.5, reps: 7)]
        XCTAssertEqual(TrainingLogic.topSet(sets, mode: .weighted)?.reps, 7)
        XCTAssertEqual(TrainingLogic.topSet(sets, mode: .assisted)?.weightKg, 60)
        XCTAssertEqual(TrainingLogic.topSet(sets, mode: .bodyweight)?.reps, 8)
        XCTAssertNil(TrainingLogic.topSet([], mode: .weighted))
    }

    func testRoutineEditingReordersByDragAndKeepsPrescriptions() throws {
        var movements = try XCTUnwrap(TrainingLogic.browseProof(at: Date()).routines.first).movements
        let initial = movements
        TrainingLogic.moveMovement(&movements, from: 0, to: 2)
        XCTAssertEqual(movements.map(\.id), [initial[1], initial[2], initial[0], initial[3], initial[4]].map(\.id))
        XCTAssertEqual(movements[2], initial[0], "sets, reps, load and rest travel with the movement")
        TrainingLogic.moveMovement(&movements, from: 2, to: 0)
        TrainingLogic.moveMovement(&movements, from: 9, to: 0)
        XCTAssertEqual(movements, initial)
    }

    func testRestOptionsIncludeTheCurrentValueInOrder() {
        XCTAssertEqual(TrainingLogic.restOptions(including: 150).filter { $0 >= 120 && $0 <= 180 }, [120, 150, 180])
        XCTAssertTrue(TrainingLogic.restOptions(including: 135).contains(135))
        XCTAssertEqual(TrainingLogic.restOptions(including: 90), TrainingLogic.restOptions(including: 90).sorted())
        XCTAssertFalse(TrainingLogic.restOptions(including: 5000).contains(5000))
    }

    func testCatalogFiltersIntersectTrimAndOrderMuscleGroups() {
        let matches = TrainingCatalog.filtered(TrainingCatalog.exercises, query: "  BENCH ", category: "Chest", equipment: "Barbell")
        XCTAssertEqual(matches.map(\.id), ["barbell-bench-press"])
        XCTAssertFalse(TrainingCatalog.filtered(TrainingCatalog.exercises, query: "legs", category: "", equipment: "").isEmpty,
                       "the query also matches the muscle")
        let names = TrainingCatalog.filtered(TrainingCatalog.exercises, query: "", category: "Core", equipment: "").map(\.name)
        XCTAssertEqual(names, names.sorted { $0.localizedStandardCompare($1) == .orderedAscending })
        XCTAssertTrue(TrainingCatalog.filtered(TrainingCatalog.exercises, query: "zzz", category: "", equipment: "").isEmpty)
        let custom = TrainingExercise(id: "custom-1", name: "Sled push", category: "Custom", equipment: "Custom", mode: .weighted)
        XCTAssertEqual(TrainingCatalog.muscleGroups(TrainingCatalog.exercises + [custom]),
                       ["Chest", "Back", "Legs", "Shoulders", "Arms", "Core", "Custom"])
        XCTAssertEqual(TrainingCatalog.displayName(TrainingCatalog.exercise("barbell-bench-press")!), "Bench press")
        XCTAssertEqual(TrainingCatalog.displayName(custom), "Sled push")
    }

    func testLoadBreakdownSplitsTheHeroAmountAndTheBarRowFromTheirUnits() {
        let kg = TrainingLoadBreakdown(total: 82.5, unit: .kilograms)
        XCTAssertEqual(kg.amount, "82.5", "the hero number carries no unit; the sheet sets it beside in italic")
        XCTAssertEqual(kg.total, kg.amount + " kg", "VoiceOver still reads the whole total")
        XCTAssertEqual(kg.barWeight, "20 kg")
        let lb = TrainingLoadBreakdown(total: 135, unit: .pounds)
        XCTAssertEqual(lb.amount, "135")
        XCTAssertEqual(lb.barWeight, "45 lb")
        // Out of range, the amount still shows what was asked; only the per-side line gives up.
        let huge = TrainingLoadBreakdown(total: 20000, unit: .kilograms)
        XCTAssertEqual(huge.amount, TrainingFormat.number(20000))
        XCTAssertEqual(huge.barWeight, "20 kg")
    }

    func testLoadBreakdownUsesStandardBarsAndExactPerSideWeights() {
        func check(_ weight: Double, _ unit: TrainingWeightUnit, _ side: String,
                   file: StaticString = #filePath, line: UInt = #line) {
            let breakdown = TrainingLoadBreakdown(total: weight, unit: unit)
            XCTAssertEqual(breakdown.total, TrainingFormat.number(weight) + " " + unit.symbol, file: file, line: line)
            XCTAssertEqual(breakdown.perSide, side, file: file, line: line)
            XCTAssertEqual(breakdown.bar, unit == .kilograms ? "Bar · 20 kg" : "Bar · 45 lb", file: file, line: line)
        }
        check(80, .kilograms, "20 + 10 kg per side")
        check(60, .kilograms, "20 kg per side")
        check(20, .kilograms, "Bar only")
        check(61, .kilograms, "Closest lower load: 60 kg")
        check(62, .kilograms, "Closest lower load: 60 kg")
        check(134, .pounds, "Closest lower load: 130 lb")
        check(20 - 1e-9, .kilograms, "Bar only")
        check(135, .pounds, "45 lb per side")
        check(225, .pounds, "45 + 45 lb per side")
        check(15, .kilograms, "The lightest load is the 20 kg bar.")
        check(35, .pounds, "The lightest load is the 45 lb bar.")
        check(70, .kilograms, "25 kg per side")
        check(115, .pounds, "35 lb per side")
        check(62.5, .kilograms, "20 + 1.25 kg per side")
    }

    func testLoadingOnlyForStraightBarbellMovements() {
        let qualifying = Set(TrainingCatalog.exercises.filter(TrainingComparison.showsBarLoading).map(\.id))
        XCTAssertEqual(qualifying, ["barbell-bench-press", "barbell-back-squat", "conventional-deadlift", "romanian-deadlift", "barbell-hip-thrust", "barbell-curl", "barbell-bent-over-row"])
        XCTAssertEqual(TrainingCatalog.exercises.count, 80)
        var archived = TrainingCatalog.exercise("ez-bar-preacher-curl")!
        archived.equipment = "Barbell"
        XCTAssertFalse(TrainingComparison.showsBarLoading(for: archived))
        var future = archived
        future.id = "another-curl"
        future.equipment = "EZ bar"
        XCTAssertFalse(TrainingComparison.showsBarLoading(for: future))
        XCTAssertEqual(TrainingLogic.increment(exercise: future, unit: .kilograms), 2.5)
        for exercise in TrainingCatalog.exercises where exercise.equipment != "Barbell" {
            XCTAssertFalse(TrainingComparison.showsBarLoading(for: exercise), exercise.name)
        }
        XCTAssertFalse(qualifying.contains("smith-machine-squat"))
        XCTAssertEqual(TrainingComparison.repetitionIncrement(for: .timed), 5)
        XCTAssertEqual(TrainingComparison.repetitionIncrement(for: .weighted), 1)
    }
    func testSettingsPersistenceAndLegacyBackup() async throws {
        let storage = InMemoryStringKeyValueStore()
        let store = PersistentAppSettingsStore(storage: storage)
        var settings = AppSettings()
        settings.trainingPlates.kilograms = .init(bar: 15, plates: [10, 2.5])
        try await store.save(settings)
        let reloaded = try await PersistentAppSettingsStore(storage: storage).load()
        XCTAssertEqual(reloaded, settings)
        XCTAssertEqual(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings)), settings)
        let legacy = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"theme":"system"}"#.utf8))
        XCTAssertEqual(legacy.trainingPlates, .init())
        var invalid = settings; invalid.trainingPlates.kilograms.plates = [-1]
        do { try await store.save(invalid); XCTFail("invalid inventory saved") } catch {}
    }
    func testSameRoutineAndExactSetBaseline() {
        let state = TrainingLogic.fixture(at: Date(timeIntervalSince1970: 1000000))
        let active = state.active!
        var unrelated = state.workouts[0]; unrelated.id = "unrelated"; unrelated.routineID = "other"; unrelated.startedAt = active.startedAt.addingTimeInterval(-1)
        let previous = TrainingComparison.previous(to: active, in: state.workouts + [unrelated, active])
        XCTAssertEqual(previous?.id, state.workouts[0].id)
        var open = active; open.routineID = nil
        XCTAssertNil(TrainingComparison.previous(to: open, in: state.workouts))
        let movement = active.movements[0]
        let last = TrainingComparison.sets(for: movement, in: previous)
        XCTAssertEqual(TrainingComparison.suggestion(for: 1, movement: movement, previous: last), last[1])
        let added = TrainingComparison.addingSet(to: movement)
        XCTAssertNotEqual(added.sets.last?.id, movement.sets.last?.id)
        XCTAssertFalse(added.sets.last!.completed)
        XCTAssertEqual(added.sets.last!.weightKg, movement.sets.last!.weightKg)
        XCTAssertEqual(TrainingComparison.suggestion(for: 3, movement: added, previous: last), added.sets[3])
        XCTAssertEqual(TrainingComparison.difference(added.sets[3], nil, mode: .weighted, unit: .kilograms).key, "extra")
    }
    func testWorkSetKeepsItsPrescriptionAfterWarmupUnlessHistoryExists() {
        let warmup = TrainingSet(kind: .warmup, weightKg: 20, reps: 10, completed: true)
        let work = TrainingSet(weightKg: 60, reps: 8)
        let movement = TrainingMovement(exercise: TrainingCatalog.exercise("barbell-bench-press")!, sets: [warmup, work])
        XCTAssertEqual(TrainingComparison.suggestion(for: 1, movement: movement, previous: []), work)
        let last = TrainingSet(weightKg: 62.5, reps: 7, completed: true)
        XCTAssertEqual(TrainingComparison.suggestion(for: 1, movement: movement, previous: [warmup, last]), last)
    }

    func testOnlyAnUnprescribedRowCopiesThePrecedingRowForItsMode() {
        let preceding = TrainingSet(weightKg: 20, reps: 10, seconds: 30, completed: true)
        let secondsOnly = TrainingSet(reps: 0, seconds: 45)
        let loadOnly = TrainingSet(weightKg: 10, reps: 0, seconds: 0)
        let repsOnly = TrainingSet(reps: 6, seconds: 0)
        let cases: [(TrainingMode, TrainingSet, [TrainingSet])] = [
            (.weighted, secondsOnly, [loadOnly, repsOnly]),
            (.assisted, secondsOnly, [loadOnly, repsOnly]),
            (.bodyweight, loadOnly, [repsOnly]),
            (.timed, repsOnly, [secondsOnly]),
        ]
        for (mode, empty, prescriptions) in cases {
            var exercise = TrainingCatalog.exercises[0]
            exercise.mode = mode
            var movement = TrainingMovement(exercise: exercise, sets: [preceding, empty])
            XCTAssertEqual(TrainingComparison.suggestion(for: 1, movement: movement, previous: []), preceding)
            for prescription in prescriptions {
                movement.sets[1] = prescription
                XCTAssertEqual(TrainingComparison.suggestion(for: 1, movement: movement, previous: []), prescription)
            }
        }
    }

    func testRepeatedExercisesUseTheirOwnOccurrence() {
        let exercise = TrainingCatalog.exercise("barbell-bench-press")!
        let first = TrainingMovement(exercise: exercise, sets: [TrainingSet(weightKg: 40, completed: true)])
        let second = TrainingMovement(exercise: exercise, sets: [TrainingSet(weightKg: 70, completed: true)])
        let past = TrainingWorkout(name: "Twice", movements: [first, second])
        var next = past
        next.movements[0].id = "new-first"; next.movements[1].id = "new-second"
        XCTAssertEqual(TrainingComparison.sets(for: next.movements[1], in: past, workout: next).first?.weightKg, 70)
        var one = past; one.movements.removeLast()
        XCTAssertTrue(TrainingComparison.sets(for: next.movements[1], in: one, workout: next).isEmpty)
    }
    func testComparisonModesAndVolumeAgainstSameSets() {
        let old = TrainingSet(weightKg: 60, reps: 8, seconds: 40, completed: true)
        let up = TrainingSet(weightKg: 62.5, reps: 8, seconds: 45, completed: true)
        let difference = TrainingComparison.difference(up, old, mode: .weighted, unit: .kilograms)
        XCTAssertEqual(difference.value, 2.5); XCTAssertTrue(difference.improved)
        XCTAssertFalse(TrainingComparison.difference(up, old, mode: .assisted, unit: .kilograms).improved)
        XCTAssertEqual(TrainingComparison.difference(up, old, mode: .timed, unit: .kilograms).value, 5)
        XCTAssertEqual(TrainingComparison.difference(up, old, mode: .bodyweight, unit: .kilograms).key, "same")
        let movement = TrainingMovement(exercise: TrainingCatalog.exercise("barbell-bench-press")!, sets: [up, TrainingSet(weightKg: 70, completed: false)])
        let totals = TrainingComparison.totals(movement: movement, last: [old, old], unit: .kilograms)
        XCTAssertEqual(totals.total, 500); XCTAssertEqual(totals.difference, 20)
    }
    func testClimbRanksImprovementsAndOmitsUncompletedExercises() {
        let state = TrainingLogic.fixture(at: Date(timeIntervalSince1970: 1000000))
        var active = state.active!
        for i in active.movements.indices { active.movements[i].sets[0].completed = true }
        active.movements[1].sets[0].weightKg = 25
        active.movements[0].sets[0].weightKg = 62.5
        XCTAssertEqual(TrainingComparison.climb(active, history: state.workouts).last?.id, active.movements[1].id)
        active.movements[1].sets[0].completed = false
        XCTAssertFalse(TrainingComparison.climb(active, history: state.workouts).contains { $0.id == active.movements[1].id })
    }
    func testCompactMealTimeKeepsTheLocalSavedTime() {
        XCTAssertEqual(EntryTimestampFormatter.timeString(for: "2026-10-14T13:00:00Z", timeZone: TimeZone(secondsFromGMT: 0)!, compact: true), "13:00")
        XCTAssertEqual(EntryTimestampFormatter.timeString(for: "2026-10-14T13:00:00Z", timeZone: TimeZone(secondsFromGMT: 14400)!, compact: true), "17:00")
        XCTAssertNil(EntryTimestampFormatter.timeString(for: "invalid", compact: true))
    }
    func testColophonCountsSavedDiaryAndManifest() async throws {
        let directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("baker-work/tests/\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let ledger = LocalLedger(directory: directory)
        let state = TrainingLogic.fixture(at: Date(timeIntervalSince1970: 1000000))
        try await ledger.open().saveTraining(state)
        let colophon = try await FoodBankMealService(ledger: ledger).colophon()
        XCTAssertEqual(colophon.meals, 0)
        XCTAssertEqual(colophon.photos, 0)
        XCTAssertGreaterThan(colophon.estimatedBytes, 0)
        XCTAssertEqual(colophon.formattedSize, ByteCountFormatter.string(fromByteCount: colophon.estimatedBytes, countStyle: .file))
        XCTAssertEqual(colophon.sessions, 1, "the active workout is not a saved session")
        XCTAssertEqual(colophon.foodCount, try FoodBank.bundledManifest().foodCount)
        let names = try await FoodBank.shared().foods.map { String($0.name.split(separator: ",").first ?? "").lowercased() }
        XCTAssertTrue(colophon.foodNames.components(separatedBy: " · ").allSatisfy { names.contains($0) })
    }
    func testColophonUsesStableRealNames() {
        let names = ["Rice, cooked", "Chicken, raw", "Rice, uncooked", "Apple, raw"]
        let text = SettingsColophon.names(from: names)
        XCTAssertEqual(text, SettingsColophon.names(from: names.reversed()))
        XCTAssertFalse(text.contains("cooked")); XCTAssertTrue(text.contains("rice"))
    }
}
