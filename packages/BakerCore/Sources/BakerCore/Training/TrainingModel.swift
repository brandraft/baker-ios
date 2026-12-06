import BakerLedger
import Foundation
import Observation

/// Shared by Today and the training surface; one persistence operation at a time.
/// Published state changes only after the atomic diary write succeeds.
@MainActor @Observable
public final class TrainingModel {
    public private(set) var state = TrainingState()
    public private(set) var loaded = false
    public private(set) var busy = false
    public var errorKey: String?
    /// Keeps the rest-end notification in step with every saved change (set by the app).
    public var restAlerts: TrainingRestAlerts? {
        didSet { syncRestAlert(fresh: true) }
    }
    /// The set the logger shows next when the user swiped ahead; the rest alert names the same movement.
    public var restSelection: String? {
        didSet { if restSelection != oldValue { syncRestAlert() } }
    }
    private func syncRestAlert(fresh: Bool = false) {
        restAlerts?.sync(state.active, selectedSet: restSelection, fresh: fresh)
    }
    /// Clears a rest that ended while nothing watched it (the app in the background, a clock change), so
    /// its alert is removed too.
    public func clearExpiredRest() async {
        // The wall clock, like `completing`, `watchRest` and the alert's sync.
        guard let end = state.active?.restEndsAt, end <= Date() else { return }
        _ = await updateActive { $0.restEndsAt = nil }
    }
    /// Ends the rest that runs out at `end`, the one the logger watched. True only for the call that cleared it:
    /// a second call, a rest skipped or replaced meanwhile, or no workout gives false, so its cue fires once.
    public func endRest(_ end: Date) async -> Bool {
        await changeIfNeeded { s in
            guard var w = s.active, w.restEndsAt == end else { return false }
            w.restEndsAt = nil
            w.updatedAt = Date()
            s.active = w
            return true
        }
    }
    private let ledger: LocalLedger
    private let fixture: Bool
    private let todaySample: Bool
    private let fixtureDate: Date
    public init(ledger: LocalLedger, fixture: Bool = false, fixtureDate: Date = Date(), todaySample: Bool = false) {
        self.todaySample = todaySample
        self.ledger = ledger
        self.fixture = fixture
        self.fixtureDate = fixtureDate
    }
    /// The fixture clock advances after launch so timers remain usable in interaction checks.
    private let fixtureClockStart = Date()
    public var currentDate: Date {
        fixture ? fixtureDate.addingTimeInterval(Date().timeIntervalSince(fixtureClockStart)) : Date()
    }
    public func workout(on day: String, timeZone: TimeZone = .current) -> TrainingWorkout? {
        if let active = state.active, LedgerDay.string(for: active.startedAt, timeZone: timeZone) == day { return active }
        return state.workouts.filter { LedgerDay.string(for: $0.startedAt, timeZone: timeZone) == day }
            .max { $0.startedAt < $1.startedAt }
    }

    /// Today's lift card for `day`, or nil when no workout was started that day.
    public func liftCard(on day: String, timeZone: TimeZone = .current) -> TodayLiftCard? {
        workout(on: day, timeZone: timeZone).map { TodayLiftCard(workout: $0, now: currentDate) }
    }

    public var weightUnit: TrainingWeightUnit { state.weightUnit ?? .kilograms }
    public var exercises: [TrainingExercise] { TrainingCatalog.exercises + state.exercises }
    public func load() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let store = try await ledger.open()
            if fixture && !loaded {
                #if DEBUG
                let seed = todaySample ? TrainingLogic.todayFixture(at: fixtureDate) : TrainingLogic.fixture(at: fixtureDate)
                #else
                let seed = TrainingLogic.fixture(at: fixtureDate)
                #endif
                try await store.saveTraining(seed)
            }
            state = await store.training()
            syncRestAlert(fresh: true)
            loaded = true
            errorKey = nil
        } catch { errorKey = "training.loadFailed" }
    }
    @discardableResult
    public func change(_ edit: (inout TrainingState) throws -> Void) async -> Bool {
        await changeIfNeeded { state in
            try edit(&state)
            return true
        }
    }

    private func changeIfNeeded(_ edit: (inout TrainingState) throws -> Bool) async -> Bool {
        guard loaded, !busy else { return false }
        busy = true
        defer { busy = false }
        do {
            var next = state
            guard try edit(&next) else { return false }
            let store = try await ledger.open()
            try await store.saveTraining(next)
            state = next
            syncRestAlert()
            errorKey = nil
            return true
        } catch {
            errorKey = "training.saveFailed"
            return false
        }
    }
    public func start(_ routine: TrainingRoutine? = nil) async -> Bool {
        let startDate = currentDate
        let started = await change { s in
            guard s.active == nil else { throw TrainingError.activeWorkoutExists }
            s.active = TrainingLogic.start(routine: routine, at: startDate)
            if let routine, !s.routines.contains(where: { $0.id == routine.id }) { s.active?.routineID = nil }
        }
        if started { BakerHaptic.medium.fire() }
        return started
    }
    public func updateActive(_ edit: (inout TrainingWorkout) throws -> Void) async -> Bool {
        await change { s in
            guard var w = s.active else { throw TrainingError.noActiveWorkout }
            try edit(&w)
            w.updatedAt = Date()
            s.active = w
        }
    }
    public func undoSkip(_ skip: TrainingSessionEdit.Skip) async -> Bool {
        await changeIfNeeded { state in
            guard let active = state.active, var restored = TrainingSessionEdit.undoing(skip, in: active) else { return false }
            restored.updatedAt = Date()
            state.active = restored
            return true
        }
    }
    public func complete(movementID: String, setID: String, weightKg: Double, reps: Int, seconds: Int) async -> Bool {
        await updateActive { w in
            w = try TrainingLogic.completing(
                w, movementID: movementID, setID: setID, weightKg: weightKg, reps: reps, seconds: seconds)
        }
    }
    /// Saves the live workout. `startedAt` is Finish's edited start; it never passes the end.
    public func finish(
        workoutID: String? = nil, name: String, note: String, startedAt: Date? = nil, endedAt: Date? = nil,
        saveRoutine: Bool = false, updateRoutine: Bool = false
    ) async -> Bool {
        let end = endedAt ?? currentDate
        return await change { s in
            // A delayed/retried receipt action belongs to its displayed session,
            // even if another session has started since the first write.
            if let workoutID, s.workouts.contains(where: { $0.id == workoutID }) { return }
            guard var w = s.active, workoutID == nil || w.id == workoutID else {
                throw TrainingError.noActiveWorkout
            }
            // An empty name stores the placeholder for a workout without a routine, even over a name typed
            // earlier and since cleared, so the title follows the final movements.
            let typed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            if !typed.isEmpty { w.name = typed } else if w.routineID == nil || w.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { w.name = TrainingLogic.defaultName }
            w.note = note
            if let startedAt { w.startedAt = min(startedAt, end) }
            w = try TrainingLogic.finished(w, at: end)
            s.workouts.append(w)
            s.active = nil
            if saveRoutine { s.routines.append(Self.savedRoutine(from: w)) }
            if updateRoutine, let id = w.routineID, let i = s.routines.firstIndex(where: { $0.id == id }) {
                var r = TrainingLogic.routine(from: w, name: s.routines[i].name)
                r.id = id
                s.routines[i] = r
            }
        }
    }
    public func discard() async -> Bool {
        await change { s in
            if let w = s.active { s.deletedIDs[w.id] = Date() }
            s.active = nil
        }
    }
    public func saveRoutine(_ routine: TrainingRoutine) async -> Bool {
        await change { s in
            var r = routine
            r.updatedAt = Date()
            if let i = s.routines.firstIndex(where: { $0.id == r.id }) {
                s.routines[i] = r
            } else {
                s.routines.append(r)
            }
        }
    }
    /// One template per saved workout, including retries and reopening its receipt.
    public func hasSavedRoutine(for workoutID: String) -> Bool {
        state.routines.contains { $0.id == Self.savedRoutineID(workoutID) }
    }
    public func saveRoutine(fromWorkoutID workoutID: String) async -> Bool {
        await change { s in
            guard let workout = s.workouts.first(where: { $0.id == workoutID }) else {
                throw TrainingError.noActiveWorkout
            }
            guard !s.routines.contains(where: { $0.id == Self.savedRoutineID(workoutID) }) else { return }
            s.routines.append(Self.savedRoutine(from: workout))
        }
    }
    private static func savedRoutineID(_ workoutID: String) -> String { "workout-routine-" + workoutID }
    private static func savedRoutine(from workout: TrainingWorkout) -> TrainingRoutine {
        var routine = TrainingLogic.routine(from: workout)
        routine.id = savedRoutineID(workout.id)
        return routine
    }
    public func deleteRoutine(_ id: String) async -> Bool { await deleteRoutines([id]) }
    public func deleteWorkout(_ id: String) async -> Bool { await deleteWorkouts([id]) }
    /// Deletes several routines in one save, leaving a tombstone for each so imports don't revive them.
    public func deleteRoutines(_ ids: Set<String>) async -> Bool {
        await change { s in
            let now = Date()
            s.routines.removeAll { ids.contains($0.id) }
            for id in ids { s.deletedIDs[id] = now }
        }
    }
    /// Undo for a deleted routine: drops its tombstone and puts it back, newer than the tombstone.
    public func restoreDeletedRoutine(_ routine: TrainingRoutine, at index: Int) async -> Bool {
        await change { s in
            guard s.deletedIDs.removeValue(forKey: routine.id) != nil,
                  !s.routines.contains(where: { $0.id == routine.id }) else { return }
            var restored = routine
            restored.updatedAt = Date()
            s.routines.insert(restored, at: min(max(0, index), s.routines.count))
        }
    }
    /// Undo for a deleted workout: drops its tombstone and puts it back, newer than the tombstone.
    public func restoreDeletedWorkout(_ workout: TrainingWorkout) async -> Bool {
        await change { s in
            guard s.deletedIDs.removeValue(forKey: workout.id) != nil,
                  !s.workouts.contains(where: { $0.id == workout.id }) else { return }
            var restored = workout
            restored.updatedAt = Date()
            s.workouts.append(restored)
        }
    }
    /// Deletes several saved workouts in one save, with a tombstone for each.
    public func deleteWorkouts(_ ids: Set<String>) async -> Bool {
        await change { s in
            let now = Date()
            s.workouts.removeAll { ids.contains($0.id) }
            for id in ids { s.deletedIDs[id] = now }
        }
    }
}
