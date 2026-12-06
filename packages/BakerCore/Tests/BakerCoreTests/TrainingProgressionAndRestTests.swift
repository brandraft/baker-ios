import BakerLedger
import XCTest

@testable import BakerCore

/// P4: a new movement's first numbers, typing into a set field, toasts, dates, copy,
/// and the rest-end notification's decisions.
final class TrainingProgressionAndRestTests: XCTestCase {
    private let curl = TrainingCatalog.exercise("ez-bar-preacher-curl")!
    private let date = Date(timeIntervalSince1970: 1_800_000_000)

    private func session(_ exercise: TrainingExercise, sets: [TrainingSet], daysAgo: Double, id: String = UUID().uuidString) -> TrainingWorkout {
        let start = date.addingTimeInterval(-daysAgo * 86400)
        return TrainingWorkout(id: id, name: "Arms", startedAt: start, endedAt: start.addingTimeInterval(3000),
                               movements: [TrainingMovement(exercise: exercise, sets: sets)])
    }

    // MARK: Seeds (P1-5)

    func testANewBarbellMovementStartsAtTheBarNotZero() {
        let set = TrainingSeed.set(for: curl, workouts: [], unit: .kilograms, bar: 20)
        XCTAssertEqual(set.weightKg, 20)
        XCTAssertEqual(set.reps, 8)
        XCTAssertFalse(set.completed)
        // The supplied seed is in the display unit and stored in kilograms.
        XCTAssertEqual(TrainingSeed.set(for: curl, workouts: [], unit: .kilograms, bar: 15).weightKg, 15)
        let pounds = TrainingSeed.set(for: curl, workouts: [], unit: .pounds, bar: 45)
        XCTAssertEqual(TrainingWeightUnit.pounds.displayed(pounds.weightKg), 45, accuracy: 0.0001)
    }

    func testANewMovementStartsFromItsLastLoggedLoad() {
        let older = session(curl, sets: [TrainingSet(weightKg: 25, reps: 10, completed: true)], daysAgo: 7)
        let newer = session(curl, sets: [TrainingSet(kind: .warmup, weightKg: 20, reps: 12, completed: true),
                                         TrainingSet(weightKg: 30, reps: 9, completed: true)], daysAgo: 2)
        let set = TrainingSeed.set(for: curl, workouts: [older, newer], unit: .kilograms, bar: 20)
        XCTAssertEqual(set.weightKg, 30, "the newest session's first work set, not its warm-up")
        XCTAssertEqual(set.reps, 9)
        let movement = TrainingSeed.movement(curl, workouts: [newer], unit: .kilograms, bar: 20)
        XCTAssertEqual(movement.sets.count, 1)
        XCTAssertEqual(movement.sets[0].weightKg, 30)
    }

    func testSeedsForOtherKitStartAtTheirScaleAndBodyweightCarriesNoLoad() {
        let dumbbell = TrainingCatalog.exercises.first { $0.equipment == "Dumbbell" && $0.mode == .weighted }!
        XCTAssertEqual(TrainingSeed.set(for: dumbbell, workouts: [], unit: .kilograms, bar: 20).weightKg,
                       TrainingLogic.loadScale(equipment: "Dumbbell", unit: .kilograms).range.lowerBound)
        let plank = TrainingCatalog.exercise("plank")!
        let hold = TrainingSeed.set(for: plank, workouts: [], unit: .kilograms, bar: 20)
        XCTAssertEqual(hold.weightKg, 0)
        XCTAssertEqual(hold.seconds, 45)
    }

    func testTheEditorSeedsANewBarbellMovementWithoutHistory() {
        let movement = TrainingLogic.editorMovement(curl, workouts: [], unit: .kilograms, bar: 20)
        XCTAssertEqual(movement.sets.map(\.weightKg), [20, 20, 20])
        // History still wins, position by position.
        let last = session(curl, sets: [TrainingSet(weightKg: 32.5, reps: 8, completed: true)], daysAgo: 1)
        XCTAssertEqual(TrainingLogic.editorMovement(curl, workouts: [last], count: 2).sets.map(\.weightKg), [32.5, 32.5])
    }

    // MARK: Typing (P1-6)

    func testFocusClearsAZeroOrAnUntypedValueAndHoldsItAsThePrompt() {
        var zero = TrainingFieldEntry.focused("0", typed: false)
        XCTAssertEqual(zero, TrainingFieldEntry(text: "", held: "0"))
        zero.text = "60"
        XCTAssertEqual(zero.ended, "60", "typing 60 into a zero gives 60, not 600")
        let untouched = TrainingFieldEntry.focused("62.5", typed: false)
        XCTAssertEqual(untouched.text, "")
        XCTAssertEqual(untouched.shown, "62.5", "the scale keeps reading the old value until a digit lands")
        XCTAssertEqual(untouched.ended, "62.5", "leaving the field empty puts the value back")
    }

    func testATypedValueStaysForEditingButATypedZeroIsStillReplaced() {
        XCTAssertEqual(TrainingFieldEntry.focused("65", typed: true), TrainingFieldEntry(text: "65"))
        XCTAssertEqual(TrainingFieldEntry.focused("0", typed: true).text, "")
        XCTAssertEqual(TrainingFieldEntry.focused("0,0", typed: true).text, "")
        XCTAssertEqual(TrainingFieldEntry.focused("", typed: true), TrainingFieldEntry(text: "", held: ""))
    }

    // MARK: Toasts (P2-2)

    func testToastsLiveAsLongAsTodays() {
        XCTAssertEqual(BakerMotion.toastDuration(voiceOver: false), 2.6)
        XCTAssertEqual(BakerMotion.toastDuration(voiceOver: true), 10)
    }

    func testTrainingWritesDaysLikeTheRestOfTheApp() {
        let utc = TimeZone(secondsFromGMT: 0)!
        let monday = Date(timeIntervalSince1970: 1_796_061_900) // Monday 30 November 2026, 18:05 UTC
        XCTAssertEqual(TrainingFormat.day(monday, timeZone: utc), "Monday 30 November")
        XCTAssertEqual(TrainingFormat.dayTime(monday, timeZone: utc), "Monday 30 November, 18:05")
        XCTAssertEqual(TrainingFormat.shortDay(monday, timeZone: utc), "Mon 30 Nov")
    }

    // MARK: Copy (P2-10)

    func testCountsAreSingularForOne() {
        XCTAssertEqual(TrainingFormat.sets(1), "1 set")
        XCTAssertEqual(TrainingFormat.sets(3), "3 sets")
        XCTAssertEqual(TrainingFormat.movements(1), "1 movement")
        XCTAssertEqual(TrainingFormat.movements(5), "5 movements")
        XCTAssertEqual(TrainingFormat.equipmentSets("Barbell", count: 1), "Barbell · 1 set")
        XCTAssertEqual(TrainingFormat.equipmentSets("Cable / Machine", count: 3), "Cable · Machine · 3 sets")
    }

    func testFinishOffersRoutineChoicesThatFitTheWorkout() {
        XCTAssertEqual(TrainingFinishChoice.choices(routineID: nil), [.justThis, .saveNew])
        XCTAssertEqual(TrainingFinishChoice.choices(routineID: "upper-a"), [.keep, .saveNew, .update])
        for choice in TrainingFinishChoice.allCases {
            XCTAssertNotEqual(BakerLocalization().text(choice.key), choice.key)
        }
    }

    func testAnUnnamedWorkoutIsTitledByWhatItTrains() {
        var w = TrainingLogic.start(routine: nil, at: date)
        XCTAssertEqual(w.name, TrainingLogic.defaultName)
        XCTAssertEqual(TrainingLogic.title(w), "Workout")
        w.movements = [TrainingMovement(exercise: curl)]
        XCTAssertEqual(TrainingLogic.title(w), "Arms")
        XCTAssertEqual(TodayLiftCard(workout: w, now: date).name, "Arms")
        w.name = "Pull day"
        XCTAssertEqual(TrainingLogic.title(w), "Pull day")
        let routine = TrainingRoutine(name: "Upper A", movements: [TrainingMovement(exercise: curl)])
        XCTAssertEqual(TrainingLogic.title(TrainingLogic.start(routine: routine, at: date)), "Upper A")
    }

    // MARK: Rest-end alert (item 12)

    @MainActor private final class FakeCenter: TrainingRestAlertCenter {
        var status: TrainingRestAlertPermission
        var answer: Bool
        var asked = 0
        var pending: TrainingRestAlert?
        var log: [String] = []
        init(status: TrainingRestAlertPermission, answer: Bool = true) { self.status = status; self.answer = answer }
        func permission() async -> TrainingRestAlertPermission { status }
        func requestPermission() async -> Bool {
            asked += 1
            status = answer ? .allowed : .denied
            return answer
        }
        func schedule(_ alert: TrainingRestAlert) async { pending = alert; log.append("schedule") }
        func cancel() async { pending = nil; log.append("cancel") }
    }

    private func resting(_ seconds: Double?, now: Date) -> TrainingWorkout {
        let bench = TrainingCatalog.exercise("barbell-bench-press")!, row = TrainingCatalog.exercise("barbell-bent-over-row")!
        return TrainingWorkout(name: "Upper A", startedAt: now.addingTimeInterval(-600), movements: [
            TrainingMovement(exercise: bench, sets: [TrainingSet(weightKg: 60, completed: true)]),
            TrainingMovement(exercise: row, sets: [TrainingSet(weightKg: 70)]),
        ], restEndsAt: seconds.map { now.addingTimeInterval($0) })
    }

    @MainActor func testARestAsksOnceThenSchedulesWithTheNextMovement() async {
        let now = Date(), center = FakeCenter(status: .undetermined)
        let alerts = TrainingRestAlerts(center: center)
        alerts.sync(resting(nil, now: now), now: now)
        await alerts.settle()
        XCTAssertEqual(center.asked, 0, "nothing is asked before a rest starts")
        alerts.sync(resting(90, now: now), now: now)
        await alerts.settle()
        XCTAssertEqual(center.asked, 1)
        XCTAssertEqual(center.pending?.fireAt, now.addingTimeInterval(90))
        XCTAssertEqual(center.pending?.title, "Rest over")
        XCTAssertEqual(center.pending?.body, "Next: Barbell row")
        // The same rest again changes nothing; the next rest asks nothing.
        alerts.sync(resting(90, now: now), now: now)
        alerts.sync(resting(120, now: now), now: now)
        await alerts.settle()
        XCTAssertEqual(center.asked, 1)
        XCTAssertEqual(center.log, ["schedule", "schedule"])
    }

    @MainActor func testAdjustingMovesItAndSkipFinishOrForegroundEndRemoveIt() async {
        let now = Date(), center = FakeCenter(status: .allowed)
        let alerts = TrainingRestAlerts(center: center)
        alerts.sync(resting(90, now: now), now: now)
        alerts.sync(resting(105, now: now), now: now)   // +15
        alerts.sync(resting(75, now: now), now: now)    // −15 twice
        await alerts.settle()
        XCTAssertEqual(center.pending?.fireAt, now.addingTimeInterval(75))
        alerts.sync(resting(nil, now: now), now: now)   // skip, or the rest ends in the foreground
        await alerts.settle()
        XCTAssertNil(center.pending)
        alerts.sync(resting(60, now: now), now: now)
        alerts.sync(nil, now: now)                      // finish or discard
        await alerts.settle()
        XCTAssertNil(center.pending)
        XCTAssertNil(alerts.scheduled)
        XCTAssertEqual(TrainingRestAlerts.decide(active: resting(-1, now: now), scheduled: nil, now: now), .keep,
                       "a rest already over schedules nothing")
    }

    @MainActor func testANoIsNeverAskedAgainAndSchedulesNothing() async {
        let now = Date(), center = FakeCenter(status: .undetermined, answer: false)
        let alerts = TrainingRestAlerts(center: center)
        alerts.sync(resting(90, now: now), now: now)
        await alerts.settle()
        alerts.sync(resting(nil, now: now), now: now)
        alerts.sync(resting(60, now: now), now: now)
        await alerts.settle()
        XCTAssertEqual(center.asked, 1)
        XCTAssertNil(center.pending)
        XCTAssertFalse(center.log.contains("schedule"))
    }

    @MainActor func testARestSkippedWhileTheQuestionIsUpIsNotScheduled() async {
        let now = Date(), center = FakeCenter(status: .undetermined)
        let alerts = TrainingRestAlerts(center: center)
        alerts.sync(resting(90, now: now), now: now)
        alerts.sync(resting(nil, now: now), now: now)
        await alerts.settle()
        XCTAssertNil(center.pending)
    }

    @MainActor func testTheModelSyncsTheAlertOnEverySavedChange() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("p4-rest-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = TrainingModel(ledger: LocalLedger(directory: directory))
        let center = FakeCenter(status: .allowed)
        model.restAlerts = TrainingRestAlerts(center: center)
        await model.load()
        let routine = TrainingRoutine(name: "Upper A", movements: [
            TrainingMovement(exercise: TrainingCatalog.exercise("barbell-bench-press")!, sets: [TrainingSet(weightKg: 60), TrainingSet(weightKg: 60)],
                             restSeconds: 90)])
        let started = await model.start(routine)
        XCTAssertTrue(started)
        let w = try XCTUnwrap(model.state.active)
        let logged = await model.complete(movementID: w.movements[0].id, setID: w.movements[0].sets[0].id, weightKg: 60, reps: 8, seconds: 0)
        XCTAssertTrue(logged)
        await model.restAlerts?.settle()
        XCTAssertNotNil(center.pending)
        let discarded = await model.discard()
        XCTAssertTrue(discarded)
        await model.restAlerts?.settle()
        XCTAssertNil(center.pending)
    }

    /// FE-Logger r2: the logger's rest-end cue fires on `endRest`'s true, which only the first clear returns.
    @MainActor func testEndRestClearsOnlyTheWatchedRestAndOnce() async throws {
        let (model, directory) = freshModel()
        defer { try? FileManager.default.removeItem(at: directory) }
        await model.load()
        let routine = TrainingRoutine(name: "Upper A", movements: [
            TrainingMovement(exercise: TrainingCatalog.exercise("barbell-bench-press")!,
                             sets: [TrainingSet(weightKg: 60), TrainingSet(weightKg: 60), TrainingSet(weightKg: 60)], restSeconds: 90)])
        let started = await model.start(routine)
        XCTAssertTrue(started)
        var w = try XCTUnwrap(model.state.active)
        _ = await model.complete(movementID: w.movements[0].id, setID: w.movements[0].sets[0].id, weightKg: 60, reps: 8, seconds: 0)
        let end = try XCTUnwrap(model.state.active?.restEndsAt)
        let stale = await model.endRest(end.addingTimeInterval(-15))
        XCTAssertFalse(stale, "a rest adjusted since it was watched is not this rest")
        let first = await model.endRest(end)
        let second = await model.endRest(end)
        XCTAssertTrue(first)
        XCTAssertFalse(second, "the same rest never ends twice")
        XCTAssertNil(model.state.active?.restEndsAt)
        // Skip rest clears the rest itself; the watcher that wakes afterwards ends nothing.
        w = try XCTUnwrap(model.state.active)
        _ = await model.complete(movementID: w.movements[0].id, setID: w.movements[0].sets[1].id, weightKg: 60, reps: 8, seconds: 0)
        let next = try XCTUnwrap(model.state.active?.restEndsAt)
        let skipped = await model.updateActive { $0.restEndsAt = nil }
        XCTAssertTrue(skipped)
        let afterSkip = await model.endRest(next)
        XCTAssertFalse(afterSkip)
    }

    /// FE-Logger r3: back from the background, an overdue watcher clears the rest but doesn't cue it again.
    func testRestEndCueOnlyForAnOnTimeWakeWhileActive() {
        let end = Date(timeIntervalSince1970: 1_000)
        XCTAssertTrue(TrainingLogic.restEndCue(end: end, now: end.addingTimeInterval(0.05), active: true))
        XCTAssertFalse(TrainingLogic.restEndCue(end: end, now: end.addingTimeInterval(0.05), active: false), "in the background")
        XCTAssertFalse(TrainingLogic.restEndCue(end: end, now: end.addingTimeInterval(40), active: true),
                       "a wake after suspension: the system alert already sounded")
    }

    // MARK: Round 2: the last set, stale alerts, the unnamed title, the bar floor

    @MainActor private func freshModel() -> (TrainingModel, URL) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("p4r2-\(UUID().uuidString)")
        return (TrainingModel(ledger: LocalLedger(directory: directory)), directory)
    }

    func testTheLastSetStartsNoRest() throws {
        let bench = TrainingCatalog.exercise("barbell-bench-press")!
        let w = TrainingWorkout(name: "Upper A", movements: [
            TrainingMovement(exercise: bench, sets: [TrainingSet(weightKg: 60), TrainingSet(weightKg: 60)], restSeconds: 90)])
        let m = w.movements[0]
        let first = try TrainingLogic.completing(w, movementID: m.id, setID: m.sets[0].id, weightKg: 60, reps: 8, seconds: 0)
        XCTAssertNotNil(first.restEndsAt, "a set with one after it rests")
        let last = try TrainingLogic.completing(first, movementID: m.id, setID: m.sets[1].id, weightKg: 60, reps: 8, seconds: 0)
        XCTAssertNil(last.restEndsAt, "the last set goes to Finish, not a timer")
    }

    @MainActor func testTheLastSetSchedulesAndAsksNothing() async throws {
        let (model, directory) = freshModel()
        defer { try? FileManager.default.removeItem(at: directory) }
        let center = FakeCenter(status: .undetermined)
        model.restAlerts = TrainingRestAlerts(center: center)
        await model.load()
        let routine = TrainingRoutine(name: "Upper A", movements: [
            TrainingMovement(exercise: TrainingCatalog.exercise("barbell-bench-press")!, sets: [TrainingSet(weightKg: 60)], restSeconds: 90)])
        let started = await model.start(routine)
        XCTAssertTrue(started)
        let w = try XCTUnwrap(model.state.active)
        let logged = await model.complete(movementID: w.movements[0].id, setID: w.movements[0].sets[0].id, weightKg: 60, reps: 8, seconds: 0)
        XCTAssertTrue(logged)
        await model.restAlerts?.settle()
        XCTAssertNil(model.state.active?.restEndsAt)
        XCTAssertEqual(center.asked, 0, "Finish never asks for notifications")
        XCTAssertFalse(center.log.contains("schedule"))
    }

    @MainActor func testNoNextSetCancelsThePendingAlert() async {
        let now = Date(), center = FakeCenter(status: .allowed)
        let alerts = TrainingRestAlerts(center: center)
        alerts.sync(resting(90, now: now), now: now)
        await alerts.settle()
        var done = resting(90, now: now)
        done.movements[1].sets[0].completed = true      // every set done, a rest still on the clock
        XCTAssertEqual(TrainingRestAlerts.decide(active: done, scheduled: nil, now: now), .keep)
        alerts.sync(done, now: now)
        await alerts.settle()
        XCTAssertNil(center.pending)
        XCTAssertEqual(center.log, ["schedule", "cancel"])
    }

    @MainActor func testAChangedNextMovementReschedulesWithTheNewName() async {
        let now = Date(), center = FakeCenter(status: .allowed)
        let alerts = TrainingRestAlerts(center: center)
        var w = resting(90, now: now)
        alerts.sync(w, now: now)
        await alerts.settle()
        XCTAssertEqual(center.pending?.body, "Next: Barbell row")
        w.movements[1] = TrainingMovement(exercise: TrainingCatalog.exercise("barbell-back-squat")!, sets: [TrainingSet(weightKg: 80)])
        alerts.sync(w, now: now)
        await alerts.settle()
        XCTAssertEqual(center.pending?.body, "Next: Back squat")
        XCTAssertEqual(center.pending?.fireAt, now.addingTimeInterval(90))
        XCTAssertEqual(alerts.scheduled?.body, "Next: Back squat")
        // The same rest and the same next movement change nothing.
        let before = center.log.count
        alerts.sync(w, now: now)
        await alerts.settle()
        XCTAssertEqual(center.log.count, before)
    }

    @MainActor func testTheAlertNamesTheSetTheUserSwipedAheadTo() async {
        let now = Date(), center = FakeCenter(status: .allowed)
        let alerts = TrainingRestAlerts(center: center)
        var w = resting(90, now: now)
        w.movements.append(TrainingMovement(exercise: TrainingCatalog.exercise("barbell-back-squat")!, sets: [TrainingSet(weightKg: 80)]))
        alerts.sync(w, now: now)
        alerts.sync(w, selectedSet: w.movements[2].sets[0].id, now: now)
        await alerts.settle()
        XCTAssertEqual(center.pending?.body, "Next: Back squat")
    }

    @MainActor func testARestThatEndedBeforeLaunchIsCancelledOnLoad() async throws {
        let now = Date(), center = FakeCenter(status: .allowed)
        let alerts = TrainingRestAlerts(center: center)
        // A fresh object knows nothing pending; on a load it cancels anyway, and cancelling never asks.
        alerts.sync(resting(-30, now: now), now: now, fresh: true)
        await alerts.settle()
        XCTAssertEqual(center.log, ["cancel"])
        XCTAssertEqual(center.asked, 0)
        // Through the model: a saved workout whose rest is over loads, and the alert is cancelled.
        let (model, directory) = freshModel()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try await LocalLedger(directory: directory).open()
        var state = TrainingState()
        state.active = resting(-30, now: now)
        try await store.saveTraining(state)
        let modelCenter = FakeCenter(status: .undetermined)
        model.restAlerts = TrainingRestAlerts(center: modelCenter)
        await model.load()
        await model.restAlerts?.settle()
        XCTAssertEqual(modelCenter.log.last, "cancel")
        XCTAssertEqual(modelCenter.asked, 0)
        await model.clearExpiredRest()
        XCTAssertNil(model.state.active?.restEndsAt, "an expired rest is cleared when the app comes back")
    }

    @MainActor func testAnUnnamedWorkoutIsTitledByItsFinalMovements() async throws {
        let (model, directory) = freshModel()
        defer { try? FileManager.default.removeItem(at: directory) }
        await model.load()
        let started = await model.start()
        XCTAssertTrue(started)
        let bench = TrainingCatalog.exercise("barbell-bench-press")!, row = TrainingCatalog.exercise("barbell-bent-over-row")!
        _ = await model.updateActive { $0.movements = [TrainingMovement(exercise: self.curl, sets: [TrainingSet(weightKg: 20, reps: 8, completed: true)])] }
        XCTAssertEqual(TrainingLogic.title(try XCTUnwrap(model.state.active)), "Arms")
        _ = await model.updateActive { w in
            w.movements.append(TrainingMovement(exercise: bench, sets: [TrainingSet(weightKg: 60, reps: 8, completed: true)]))
            w.movements.append(TrainingMovement(exercise: row, sets: [TrainingSet(weightKg: 70, reps: 8, completed: true)]))
            w.movements.append(TrainingMovement(exercise: bench, sets: [TrainingSet(weightKg: 60, reps: 6, completed: true)]))
        }
        // The logger keeps the name empty for an unnamed workout and passes it on at Finish.
        let finished = await model.finish(name: "", note: "", saveRoutine: true)
        XCTAssertTrue(finished)
        let saved = try XCTUnwrap(model.state.workouts.last)
        XCTAssertEqual(TrainingLogic.title(saved), "Chest")
        XCTAssertEqual(model.state.routines.last?.name, "Chest", "the routine is named from the final movements, not the first")
        XCTAssertEqual(TrainingLogic.historyWeeks(model.state.workouts, query: "chest").flatMap(\.workouts).map(\.id), [saved.id])
    }

    @MainActor func testAClearedNameIsNotSavedFromAnEarlierStore() async throws {
        let (model, directory) = freshModel()
        defer { try? FileManager.default.removeItem(at: directory) }
        await model.load()
        let started = await model.start()
        XCTAssertTrue(started)
        // "Push" was typed and stored when the user left the logger; back in, they cleared the field.
        _ = await model.updateActive {
            $0.name = "Push"
            $0.movements = [TrainingMovement(exercise: self.curl, sets: [TrainingSet(weightKg: 20, reps: 8, completed: true)])]
        }
        let finished = await model.finish(name: "  ", note: "", saveRoutine: false)
        XCTAssertTrue(finished)
        let saved = try XCTUnwrap(model.state.workouts.last)
        XCTAssertEqual(saved.name, TrainingLogic.defaultName, "the field showed the derived prompt, so the store must not keep Push")
        XCTAssertEqual(TrainingLogic.title(saved), "Arms")
    }

    func testThePlaceholderIsAFixedMarker() {
        XCTAssertEqual(TrainingLogic.defaultName, "Open session")
        XCTAssertTrue(TrainingLogic.isPlaceholder(" Open session "))
        XCTAssertTrue(TrainingLogic.isPlaceholder(""))
        XCTAssertFalse(TrainingLogic.isPlaceholder("Push"))
    }

    func testBarbellHistoryBelowTheStandardBarCarriesForward() {
        for exercise in [TrainingCatalog.exercise("barbell-bench-press")!, curl] {
            let history = [session(exercise, sets: [TrainingSet(weightKg: 15, reps: 9, completed: true)], daysAgo: 1)]
            for unit in TrainingWeightUnit.allCases {
                let bar = TrainingPlateInventory.defaults(for: unit).bar
                let live = TrainingSeed.set(for: exercise, workouts: history, unit: unit, bar: bar)
                XCTAssertEqual(live.weightKg, 15)
                XCTAssertEqual(live.reps, 9)
                let editor = TrainingLogic.editorMovement(exercise, workouts: history, unit: unit)
                XCTAssertEqual(editor.sets.map(\.weightKg), [15, 15, 15])
            }
        }
    }

    func testLegacyZeroBarbellRowsSeedTheBar() {
        // Build 53 recorded some bar-only sets as 0 × 8.
        let zero = session(curl, sets: [TrainingSet(weightKg: 0, reps: 8, completed: true)], daysAgo: 1)
        let set = TrainingSeed.set(for: curl, workouts: [zero], unit: .kilograms, bar: 20)
        XCTAssertEqual(set.weightKg, 20)
        XCTAssertEqual(set.reps, 8)
        XCTAssertEqual(TrainingLogic.editorMovement(curl, workouts: [zero], unit: .kilograms, bar: 20).sets.map(\.weightKg), [20, 20, 20])
        // Other kit keeps its history as it was.
        let dumbbell = TrainingCatalog.exercises.first { $0.equipment == "Dumbbell" && $0.mode == .weighted }!
        let light = session(dumbbell, sets: [TrainingSet(weightKg: 0, reps: 8, completed: true)], daysAgo: 1)
        XCTAssertEqual(TrainingSeed.set(for: dumbbell, workouts: [light], unit: .kilograms, bar: 20).weightKg, 0)
    }
}
