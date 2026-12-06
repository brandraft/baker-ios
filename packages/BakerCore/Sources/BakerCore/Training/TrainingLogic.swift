import BakerLedger
import Foundation

public enum TrainingError: Error, Equatable {
    case activeWorkoutExists, noActiveWorkout, emptyWorkout, invalidSet, missingMovement
}
public struct TrainingRestClock: Equatable {
    public let remaining: Int
    public let duration: Int
    public var elapsed: Int { duration - remaining }

    public init(end: Date, now: Date, duration: TimeInterval) {
        remaining = max(0, Int(ceil(end.timeIntervalSince(now))))
        self.duration = max(remaining, Int(ceil(duration)))
    }

    public static func adjustedEnd(_ end: Date, by seconds: Int, now: Date) -> Date {
        max(now.addingTimeInterval(1), end.addingTimeInterval(Double(seconds)))
    }

    /// +15 moves the end later; the total grows only when the time left would pass it,
    /// so the crescent never runs backwards.
    public static func extended(_ end: Date, total: Int, by seconds: Int, now: Date) -> (end: Date, total: Int) {
        let next = end.addingTimeInterval(Double(seconds))
        return (next, max(total, Int(ceil(next.timeIntervalSince(now)))))
    }

    /// The total a running rest is measured against when the logger has no record of it
    /// (after a relaunch): the rest of the movement whose set was logged last, never less than what is left.
    public static func fallbackTotal(for workout: TrainingWorkout, now: Date) -> Int {
        let remaining = workout.restEndsAt.map { max(0, Int(ceil($0.timeIntervalSince(now)))) } ?? 0
        let flat = workout.movements.flatMap { m in m.sets.map { (rest: m.restSeconds, set: $0) } }
        let pending = TrainingLogic.focus(workout).flatMap { f in flat.firstIndex { $0.set.id == f.setID } } ?? flat.count
        let logged = flat[..<pending].last(where: { $0.set.completed }) ?? flat.last(where: { $0.set.completed })
        return max(logged?.rest ?? 0, remaining)
    }
}

/// How a change against last time reads: crust when it climbs, neutral when it drops, never red.
public enum TrainingDelta: Equatable, Sendable {
    case up(Int), down(Int), same

    /// Whole percent, rounded half up like the prototype's `Math.round`.
    public init?(now: Double, before: Double) {
        guard before > 0, now.isFinite, before.isFinite else { return nil }
        let percent = Int(floor((now - before) / before * 100 + 0.5))
        self = percent > 0 ? .up(percent) : percent < 0 ? .down(-percent) : .same
    }

    /// A row on Against last time: a change under half a percent either way is "same".
    public init(fraction: Double) {
        if fraction > 0.004 { self = .up(Int(floor(fraction * 100 + 0.5))) }
        else if fraction < -0.004 { self = .down(Int(floor(-fraction * 100 + 0.5))) }
        else { self = .same }
    }

    public var improved: Bool { if case .up = self { return true }; return false }

    /// "↑" is drawn as a glyph beside the number; the text carries the rest.
    public var text: String {
        switch self {
        case .up(let p): return "\(p)%"
        case .down(let p): return "−\(p)%"
        case .same: return BakerLocalization().text("training.same")
        }
    }
    /// The climb list writes the sign out: "+12%".
    public var signedText: String { if case .up(let p) = self { return "+\(p)%" }; return text }
}

/// Copy for the live workout, kept here so the app and the tests read the same strings.
public enum TrainingFormat {
    private static let english = Locale(identifier: "en_US")
    public static func number(_ value: Double) -> String {
        value.formatted(.number.grouping(.never).precision(.fractionLength(0...2)).locale(english))
    }
    public static func grouped(_ value: Double) -> String {
        value.rounded().formatted(.number.precision(.fractionLength(0)).locale(english))
    }
    public static func totalMinutesClock(_ seconds: Int) -> String {
        let t = max(0, seconds)
        return String(format: "%d:%02d", t / 60, t % 60)
    }

    public static func comparisonSet(_ set: TrainingSet, mode: TrainingMode, unit: TrainingWeightUnit) -> String {
        switch mode {
        case .timed: return number(Double(set.seconds)) + " " + BakerLocalization().text("training.seconds")
        case .bodyweight: return number(Double(set.reps)) + " " + BakerLocalization().text("training.reps")
        case .weighted, .assisted: return number(unit.displayed(set.weightKg)) + " " + unit.symbol + " × " + String(set.reps)
        }
    }

    public static func compactSet(_ set: TrainingSet, mode: TrainingMode, unit: TrainingWeightUnit) -> String {
        mode == .timed ? totalMinutesClock(set.seconds) : load(set, mode: mode, unit: unit)
    }

    /// m:ss, or h:mm:ss past an hour.
    public static func clock(_ seconds: Int) -> String {
        let t = max(0, seconds)
        return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t % 3600 / 60, t % 60)
            : String(format: "%d:%02d", t / 60, t % 60)
    }
    public static func seconds(_ value: Int) -> String {
        BakerLocalization().text("training.secondsShort", values: ["value": value])
    }
    /// A set as the logger writes it: "22 × 9", "9 reps", "45 s". The unit is said once, elsewhere.
    public static func load(_ set: TrainingSet, mode: TrainingMode, unit: TrainingWeightUnit) -> String {
        load(weight: number(unit.displayed(set.weightKg)), reps: String(set.reps), seconds: String(set.seconds), mode: mode)
    }
    public static func load(weight: String, reps: String, seconds: String, mode: TrainingMode) -> String {
        switch mode {
        case .timed: return BakerLocalization().text("training.secondsShort", values: ["value": seconds])
        case .bodyweight: return BakerLocalization().text("training.repsCount", values: ["value": reps])
        case .weighted, .assisted: return weight + " × " + reps
        }
    }
    /// The next exercise card: "3 × 10 · 55 kg", "3 × 45 s".
    public static func next(sets count: Int, set: TrainingSet, mode: TrainingMode, unit: TrainingWeightUnit) -> String {
        let reps = mode == .timed ? seconds(set.seconds) : String(set.reps)
        let load = (mode == .weighted || mode == .assisted) && set.weightKg > 0
            ? " · " + number(unit.displayed(set.weightKg)) + " " + unit.symbol : ""
        return "\(count) × " + reps + load
    }
    public static func spokenUnit(_ unit: TrainingWeightUnit) -> String {
        BakerLocalization().text(unit == .kilograms ? "training.kilograms" : "training.pounds")
    }
}

/// The values the finish screen shows, computed once from the session and its history.
public struct TrainingFinishSummary: Equatable, Sendable {
    public struct Record: Equatable, Sendable {
        public let movementID: String
        public let exerciseID: String
        public let load: String
        public let gain: String
        public let spoken: String
    }
    public let volumes: [Double]
    public let volume: Double
    public let baseline: Double?
    public let delta: TrainingDelta?
    public let minutes: Int
    public let sets: Int
    public let records: [Record]
    public let unit: TrainingWeightUnit

    public init(workout: TrainingWorkout, history: [TrainingWorkout], unit: TrainingWeightUnit, now: Date) {
        self.unit = unit
        let volumes = TrainingLogic.liftedVolume(workout, unit: unit)
        let volume = volumes.reduce(0, +)
        let baseline = TrainingComparison.previous(to: workout, in: history)
            .map { TrainingLogic.liftedVolume($0, unit: unit).reduce(0, +) }.flatMap { $0 > 0 ? $0 : nil }
        self.volumes = volumes
        self.volume = volume
        self.baseline = baseline
        delta = baseline.flatMap { TrainingDelta(now: volume, before: $0) }
        minutes = TrainingLogic.sessionMinutes(workout, now: now)
        sets = workout.completedSets
        records = TrainingLogic.weightRecords(workout, history: history).map { r in
            let load = TrainingFormat.number(unit.displayed(r.set.weightKg))
            return Record(movementID: r.movement.id, exerciseID: r.movement.exercise.id,
                          load: load + " × " + String(r.set.reps),
                          gain: TrainingFormat.number(unit.displayed(r.gain)) + " " + unit.symbol,
                          spoken: BakerLocalization().text("training.recordSpoken", values: [
                              "name": r.movement.exercise.name, "value": load,
                              "unit": TrainingFormat.spokenUnit(unit), "reps": r.set.reps]))
        }
    }

    /// "6,605 kilograms lifted, up 2 percent on last time".
    public var spoken: String {
        let values: [String: CustomStringConvertible] = ["value": TrainingFormat.grouped(volume), "unit": TrainingFormat.spokenUnit(unit)]
        switch delta {
        case .up(let p)?: return BakerLocalization().text("training.liftedUp", values: values.merging(["percent": p]) { a, _ in a })
        case .down(let p)?: return BakerLocalization().text("training.liftedDown", values: values.merging(["percent": p]) { a, _ in a })
        case .same?: return BakerLocalization().text("training.liftedSame", values: values)
        case nil: return BakerLocalization().text("training.lifted", values: values)
        }
    }
}

public enum TrainingLogic {
    public static func sessionMinutes(_ workout: TrainingWorkout, now: Date) -> Int {
        max(0, Int((workout.endedAt ?? now).timeIntervalSince(workout.startedAt) / 60))
    }

    public static func start(routine: TrainingRoutine?, name: String = TrainingLogic.defaultName, at date: Date = Date())
        -> TrainingWorkout
    {
        TrainingWorkout(
            name: routine?.name ?? name, note: routine?.note ?? "", routineID: routine?.id, startedAt: date,
            updatedAt: date,
            movements: (routine?.movements ?? []).map { m in
                var m = m
                m.id = UUID().uuidString
                m.sets = m.sets.map {
                    var s = $0
                    s.id = UUID().uuidString
                    s.completed = false
                    s.timerStartedAt = nil
                    s.timerElapsedSeconds = nil
                    return s
                }
                return m
            })
    }
    public static func completing(
        _ workout: TrainingWorkout, movementID: String, setID: String, weightKg: Double, reps: Int, seconds: Int,
        draftedSetIDs: Set<String> = [], carriedFrom: [String: String] = [:], at date: Date = Date()
    ) throws -> TrainingWorkout {
        var w = workout
        guard let mi = w.movements.firstIndex(where: { $0.id == movementID }),
            let si = w.movements[mi].sets.firstIndex(where: { $0.id == setID })
        else { throw TrainingError.missingMovement }
        let mode = w.movements[mi].exercise.mode
        guard weightKg.isFinite, (0...10000).contains(weightKg), (0...10000).contains(reps),
            (0...86400).contains(seconds), mode == .timed ? seconds > 0 : reps > 0
        else { throw TrainingError.invalidSet }
        let correcting = w.movements[mi].sets[si].completed
        let following = matchingFollowers(after: si, in: w.movements[mi]) { row in
            !correcting || (carriedFrom[row.id] == setID && !draftedSetIDs.contains(row.id))
        }
        w.movements[mi].sets[si].weightKg = mode == .bodyweight || mode == .timed ? 0 : weightKg
        w.movements[mi].sets[si].reps = mode == .timed ? 0 : reps
        w.movements[mi].sets[si].seconds = mode == .timed ? seconds : 0
        w.movements[mi].sets[si].timerStartedAt = nil
        w.movements[mi].sets[si].timerElapsedSeconds = nil
        w.movements[mi].sets[si].completed = true
        let logged = w.movements[mi].sets[si]
        applyPrescription(logged, to: following, in: &w.movements[mi])
        w.restEndsAt = restEnd(after: si, movementIndex: mi, in: w, at: date)
        w.updatedAt = date
        return w
    }
    /// Capture once when editing begins so an intermediate digit cannot pull a different row into the edit.
    public static func matchingFollowers(after index: Int, in movement: TrainingMovement, where eligible: (TrainingSet) -> Bool = { _ in true }) -> Set<String> {
        guard movement.sets.indices.contains(index) else { return [] }
        let plan = movement.sets[index]
        return Set(movement.sets.dropFirst(index + 1).prefix {
            !$0.completed && eligible($0) && $0.kind == plan.kind && samePrescription($0, plan, mode: movement.exercise.mode)
        }.map(\.id))
    }

    /// A correction can revisit only pending rows a completion of this set filled. After Undo,
    /// matching followers keep their origin even if re-completion leaves their values unchanged.
    public static func recordCarry(from setID: String, before: TrainingMovement, after: TrainingMovement,
                                   in origins: inout [String: String]) {
        let candidates = before.sets.firstIndex(where: { $0.id == setID }).map {
            matchingFollowers(after: $0, in: before)
        } ?? []
        origins = origins.filter { $0.key != setID && ($0.value != setID || candidates.contains($0.key)) }
        for old in before.sets where candidates.contains(old.id) {
            if let row = after.sets.first(where: { $0.id == old.id }), !row.completed,
               !samePrescription(old, row, mode: after.exercise.mode) {
                origins[row.id] = setID
            }
        }
    }

    public static func applyPrescription(_ values: TrainingSet, to ids: Set<String>, in movement: inout TrainingMovement) {
        for index in movement.sets.indices where ids.contains(movement.sets[index].id) {
            movement.sets[index].weightKg = values.weightKg
            movement.sets[index].reps = values.reps
            movement.sets[index].seconds = values.seconds
        }
    }

    private static func samePrescription(_ lhs: TrainingSet, _ rhs: TrainingSet, mode: TrainingMode) -> Bool {
        switch mode {
        case .weighted, .assisted: return lhs.weightKg == rhs.weightKg && lhs.reps == rhs.reps
        case .bodyweight: return lhs.reps == rhs.reps
        case .timed: return lhs.seconds == rhs.seconds
        }
    }

    static func restEnd(after si: Int, movementIndex mi: Int, in w: TrainingWorkout, at date: Date) -> Date? {
        let group = w.movements[mi].supersetID
        let roundComplete =
            group == nil
            || w.movements.filter { $0.supersetID == group }.allSatisfy { $0.sets.count <= si || $0.sets[si].completed }
        let nextID = nextSet(after: w.movements[mi].sets[si].id, in: w)
        let nextIsDrop = w.movements[mi].sets.contains { $0.id == nextID && $0.kind == .drop }
        return
            roundComplete && w.movements[mi].restSeconds > 0 && nextID != nil && !nextIsDrop
            ? date.addingTimeInterval(Double(w.movements[mi].restSeconds)) : nil
    }

    public static func finished(_ workout: TrainingWorkout, at date: Date = Date()) throws -> TrainingWorkout {
        guard workout.completedSets > 0 else { throw TrainingError.emptyWorkout }
        guard date >= workout.startedAt else { throw TrainingError.invalidSet }
        var w = workout
        w.endedAt = date
        w.updatedAt = date
        w.restEndsAt = nil
        w.movements = w.movements.compactMap { m in
            var m = m
            m.sets = m.sets.filter(\.completed)
            return m.sets.isEmpty ? nil : m
        }
        return w
    }
    public static func previousSet(
        for exerciseID: String, index: Int, workouts: [TrainingWorkout], mode: TrainingMode? = nil
    ) -> TrainingSet? {
        for w in workouts.sorted(by: { $0.startedAt > $1.startedAt }) {
            if let m = w.movements.first(where: {
                $0.exercise.id == exerciseID && (mode == nil || $0.exercise.mode == mode)
            }), !m.sets.isEmpty {
                return m.sets[min(index, m.sets.count - 1)]
            }
        }
        return nil
    }
    public static func nextSet(after setID: String, in workout: TrainingWorkout) -> String? {
        guard let movement = workout.movements.first(where: { $0.sets.contains(where: { $0.id == setID }) }),
              movement.supersetID == nil else { return focus(workout)?.setID }
        let sets = workout.movements.flatMap(\.sets)
        guard let start = sets.firstIndex(where: { $0.id == setID }) else { return focus(workout)?.setID }
        for offset in 1...sets.count {
            let next = sets[(start + offset) % sets.count]
            if !next.completed { return next.id }
        }
        return nil
    }

    public static func scale(exercise: TrainingExercise, weight: Bool, unit: TrainingWeightUnit)
        -> (range: ClosedRange<Double>, step: Double, major: Int) {
        guard weight else {
            return exercise.mode == .timed ? (0...180, 5, 6) : (0...30, 1, 5)
        }
        return loadScale(equipment: exercise.equipment, unit: unit)
    }

    /// The load scale for a piece of kit; the plate calculator uses the barbell's (20…200 kg).
    /// A barbell loads plates in pairs, so it moves by two of the smallest plates (2.5 kg); dumbbells keep
    /// the 2 kg racks; cables, machines and custom movements move by the smallest plate, 1.25 kg (2.5 lb).
    /// Smith and plate-loaded machines also load in pairs and take two steps for one pair: the equipment
    /// name can't tell them from a stack.
    public static func loadScale(equipment: String, unit: TrainingWeightUnit)
        -> (range: ClosedRange<Double>, step: Double, major: Int) {
        let pounds = unit == .pounds
        switch equipment {
        case "Barbell", "EZ bar": return (pounds ? 45...445 : 20...200, pounds ? 5 : 2.5, 4)
        case "Dumbbell": return (0...(pounds ? 130 : 60), pounds ? 5 : 2, 5)
        case "Cable": return (0...(pounds ? 330 : 150), pounds ? 2.5 : 1.25, 4)
        default: return (0...(pounds ? 660 : 300), pounds ? 2.5 : 1.25, 4)
        }
    }

    /// One load step per piece of kit: the same step the scale snaps to.
    public static func increment(exercise: TrainingExercise, unit: TrainingWeightUnit) -> Double {
        scale(exercise: exercise, weight: true, unit: unit).step
    }

    /// The load nudge in the display unit: one step heavier, or for assisted work one step less
    /// assistance, since less assistance is progress.
    public static func loadNudge(exercise: TrainingExercise, unit: TrainingWeightUnit) -> Double {
        let step = increment(exercise: exercise, unit: unit)
        return exercise.mode == .assisted ? -step : step
    }

    /// A displayed load after one nudge, never below 0; nil when an assisted set has no assistance left
    /// to take off, so the nudge hides.
    public static func nudged(_ displayed: Double, exercise: TrainingExercise, unit: TrainingWeightUnit) -> Double? {
        let next = displayed + loadNudge(exercise: exercise, unit: unit)
        if exercise.mode == .assisted && displayed <= 0.0001 { return nil }
        return max(0, next)
    }

    /// Whether a rest that just ended is felt: only while the app is active and when the watcher wakes on time.
    /// A late wake means the app was suspended through the end, and the system alert already cued it.
    public static func restEndCue(end: Date, now: Date, active: Bool, tolerance: TimeInterval = 1) -> Bool {
        active && now.timeIntervalSince(end) < tolerance
    }

    public static func liftedVolume(_ workout: TrainingWorkout, unit: TrainingWeightUnit) -> [Double] {
        workout.movements.compactMap { movement in
            guard movement.exercise.mode == .weighted else { return nil }
            return movement.sets.filter(\.completed).reduce(0) {
                $0 + unit.displayed($1.weightKg) * Double($1.reps)
            }
        }
    }

    public static func focus(_ w: TrainingWorkout, selectedSet: String? = nil) -> (movementID: String, setID: String)? {
        if let selectedSet, let movement = w.movements.first(where: { $0.sets.contains(where: { $0.id == selectedSet }) }) {
            return (movement.id, selectedSet)
        }
        var visited = Set<String>()
        for m in w.movements {
            if let group = m.supersetID {
                guard visited.insert(group).inserted else { continue }
                let members = w.movements.filter { $0.supersetID == group }
                for round in 0..<(members.map { $0.sets.count }.max() ?? 0) {
                    for member in members where member.sets.count > round && !member.sets[round].completed {
                        return (member.id, member.sets[round].id)
                    }
                }
            } else if let set = m.sets.first(where: { !$0.completed }) {
                return (m.id, set.id)
            }
        }
        return nil
    }
    public static func routine(from w: TrainingWorkout, name: String? = nil) -> TrainingRoutine {
        TrainingRoutine(
            name: name ?? (w.routineID == nil && isPlaceholder(w.name) ? suggestedRoutineName(w) : w.name), note: w.note,
            movements: w.movements.map { m in
                var m = m
                m.id = UUID().uuidString
                m.sets = m.sets.map {
                    var s = $0
                    s.id = UUID().uuidString
                    s.completed = false
                    s.timerStartedAt = nil
                    s.timerElapsedSeconds = nil
                    return s
                }
                return m
            })
    }
    /// Exact set position in the latest completed session containing this movement/mode.
    /// Editing a saved session excludes that session and later sessions.
    public static func editorHistory(for exercise: TrainingExercise, workouts: [TrainingWorkout],
                                     excluding id: String? = nil, before date: Date? = nil) -> [TrainingSet] {
        for workout in workouts.filter({ $0.id != id && $0.endedAt != nil && (date == nil || $0.endedAt! <= date!) })
            .sorted(by: { $0.startedAt > $1.startedAt }) {
            if let movement = workout.movements.first(where: { $0.exercise.id == exercise.id && $0.exercise.mode == exercise.mode }),
               movement.sets.contains(where: \.completed) {
                return movement.sets.filter(\.completed)
            }
        }
        return []
    }
    public static func editorImprovement(_ set: TrainingSet, over last: TrainingSet, mode: TrainingMode, unit: TrainingWeightUnit) -> Double? {
        let delta: Double
        switch mode {
        case .weighted: delta = unit.displayed(set.weightKg - last.weightKg)
        case .assisted: delta = unit.displayed(last.weightKg - set.weightKg)
        case .bodyweight: delta = Double(set.reps - last.reps)
        case .timed: delta = Double(set.seconds - last.seconds)
        }
        return delta > 0.0001 ? delta : nil
    }
    public static func editorSet(previous: TrainingSet?, history: [TrainingSet]) -> TrainingSet {
        var set = previous ?? history.first ?? TrainingSet()
        set.id = UUID().uuidString
        set.completed = false
        set.timerStartedAt = nil
        set.timerElapsedSeconds = nil
        return set
    }
    /// A movement added in an editor: last session's sets position by position; with no history, every set
    /// starts from the seed (the empty bar for a barbell), never from 0 kg on a scale that starts at 20.
    public static func editorMovement(_ exercise: TrainingExercise, workouts: [TrainingWorkout], count: Int = 3,
                                      excluding id: String? = nil, before date: Date? = nil,
                                      unit: TrainingWeightUnit = .kilograms, bar: Double? = nil) -> TrainingMovement {
        let history = editorHistory(for: exercise, workouts: workouts, excluding: id, before: date)
        let barValue = bar ?? TrainingPlateInventory.defaults(for: unit).bar
        let seed = history.isEmpty ? TrainingSeed.set(for: exercise, workouts: [], unit: unit, bar: barValue) : nil
        return TrainingMovement(exercise: exercise, sets: (0..<count).map { index in
            var set = editorSet(previous: history.indices.contains(index) ? history[index] : history.last ?? seed, history: history)
            set.weightKg = TrainingSeed.atLeastTheBar(set.weightKg, exercise: exercise, unit: unit, bar: barValue)
            return set
        })
    }
    public static func suggestedRoutineName(_ workout: TrainingWorkout) -> String {
        let muscleGroups = Set(TrainingCatalog.exercises.map(\.category))
        let groups = Dictionary(grouping: workout.movements, by: { $0.exercise.category })
            .filter { muscleGroups.contains($0.key) }
        let ranked = groups.sorted { $0.value.count > $1.value.count }
        if let first = ranked.first, ranked.count == 1 || first.value.count > ranked[1].value.count {
            return first.key
        }
        guard let first = workout.movements.first else { return BakerLocalization().text("training.newRoutine") }
        return first.exercise.name + (workout.movements.count > 1 ? " + \(workout.movements.count - 1)" : "")
    }
    public static func weightRecords(_ workout: TrainingWorkout, history: [TrainingWorkout]) -> [(movement: TrainingMovement, set: TrainingSet, gain: Double)] {
        let earlier = history.filter { $0.id != workout.id && ($0.endedAt ?? .distantFuture) <= workout.startedAt }
        return workout.movements.compactMap { movement in
            guard movement.exercise.mode == .weighted,
                  let previous = maximumWeight(for: movement.exercise.id, workouts: earlier),
                  let best = movement.sets.filter({ $0.completed && $0.kind != .warmup }).max(by: {
                      ($0.weightKg, $0.reps) < ($1.weightKg, $1.reps)
                  }), best.weightKg > previous else { return nil }
            return (movement, best, best.weightKg - previous)
        }
    }

    public static func maximumWeight(for id: String, workouts: [TrainingWorkout]) -> Double? {
        guard TrainingCatalog.exercise(id)?.mode != .assisted else { return nil }
        return workouts.flatMap(\.movements).filter { $0.exercise.id == id && $0.exercise.mode == .weighted }.flatMap(
            \.sets
        ).filter { $0.completed && $0.kind != .warmup }.map(\.weightKg).max()
    }
    #if DEBUG
    public static func workoutProof(at date: Date, finished: Bool, resting: Bool) -> TrainingState {
        let rows: [(String, Double, Double, [Int], [Int], Int, Int)] = [
            ("barbell-bench-press", 62.5, 60, [8, 8, 8, 7], [8, 8, 8, 8], 4, 150),
            ("barbell-bent-over-row", 70, 70, [8, 8, 8, 8], [8, 8, 8, 7], 3, 120),
            ("incline-dumbbell-press", 24, 22, [9, 8, 8], [10, 10, 9], resting ? 3 : 2, 120),
            ("lat-pulldown", 55, 55, [10, 10, 9], [10, 9, 9], 0, 90),
            ("dumbbell-lateral-raise", 8, 8, [15, 14], [14, 12], 0, 60)
        ]
        var state = fixture(at: date)
        guard var active = state.active else { return state }
        func movements(previous: Bool) -> [TrainingMovement] {
            rows.compactMap { id, load, oldLoad, reps, oldReps, done, rest in
                guard let exercise = TrainingCatalog.exercise(id) else { return nil }
                return TrainingMovement(exercise: exercise, sets: (previous ? oldReps : reps).enumerated().map { index, count in
                    TrainingSet(weightKg: previous ? oldLoad : load, reps: count, completed: previous || finished || index < done)
                }, restSeconds: rest)
            }
        }
        active.startedAt = date.addingTimeInterval(finished ? -3480 : -2292)
        active.movements = movements(previous: false)
        active.note = ""
        if resting { active.restEndsAt = Date().addingTimeInterval(84) }
        let yesterday = date.addingTimeInterval(-86400)
        state.workouts = [TrainingWorkout(name: active.name, routineID: active.routineID,
            startedAt: yesterday, endedAt: yesterday.addingTimeInterval(3360), movements: movements(previous: true))]
        state.active = active
        return state
    }

    /// The prototype's sample for Today, a past day and the calendar: Upper A in progress
    /// at `date`, and finished sessions two, four, six and eight days earlier.
    public static func todayFixture(at date: Date) -> TrainingState {
        func workout(_ name: String, exercises: [String], sets: [Int], done: Int, minutes: Int, end: Date, finished: Bool) -> TrainingWorkout {
            var index = 0
            let movements = zip(exercises, sets).compactMap { id, count -> TrainingMovement? in
                guard let exercise = TrainingCatalog.exercise(id) else { return nil }
                return TrainingMovement(exercise: exercise, sets: (0..<count).map { _ in
                    defer { index += 1 }
                    return TrainingSet(completed: index < done)
                })
            }
            return TrainingWorkout(name: name, startedAt: end.addingTimeInterval(-Double(minutes * 60)), endedAt: finished ? end : nil, movements: movements)
        }
        let lowerB = ["conventional-deadlift", "barbell-hip-thrust", "walking-dumbbell-lunge"]
        let upperA = ["barbell-bench-press", "barbell-bent-over-row", "incline-dumbbell-press", "lat-pulldown", "dumbbell-lateral-raise"]
        let active = workout("Upper A", exercises: upperA, sets: [4,4,3,3,2], done: 9, minutes: 38, end: date, finished: false)
        // The calendar sample trains on the 27th, 25th, 23rd and 21st, two days apart.
        let past = [2, 4, 6, 8].map { daysAgo in
            daysAgo.isMultiple(of: 4)
                ? workout("Upper A", exercises: upperA, sets: [4,4,3,3,2], done: 16, minutes: 47, end: date.addingTimeInterval(-Double(daysAgo) * 86400), finished: true)
                : workout("Lower B", exercises: lowerB, sets: [6,6,6], done: 18, minutes: 52, end: date.addingTimeInterval(-Double(daysAgo) * 86400), finished: true)
        }
        return TrainingState(workouts: past, active: active)
    }

    #endif

    public static func fixture(at date: Date = Date()) -> TrainingState {
        let names = [
            "barbell-bench-press", "seated-cable-row", "dumbbell-shoulder-press", "dumbbell-lateral-raise", "plank",
        ]
        let routine = TrainingRoutine(
            name: "Upper A", note: "Controlled reps. Leave a little in reserve.",
            movements: names.compactMap { id in
                TrainingCatalog.exercise(id).map {
                    TrainingMovement(
                        exercise: $0,
                        sets: (0..<3).map { _ in TrainingSet(weightKg: id == "barbell-bench-press" ? 60 : 16) },
                        restSeconds: id == "barbell-bench-press" ? 120 : 90)
                }
            })
        var active = start(routine: routine, at: date.addingTimeInterval(-728))
        active.movements[0].sets[0].completed = true
        active.movements[0].sets[0].weightKg = 62.5
        var past = active
        past.id = UUID().uuidString
        past.startedAt = date.addingTimeInterval(-7 * 86400 - 2800)
        past.endedAt = past.startedAt.addingTimeInterval(2800)
        past.movements = past.movements.map { m in
            var m = m
            m.sets = m.sets.map { s in
                var s = s
                s.completed = true
                if m.exercise.id == "barbell-bench-press" { s.weightKg = 60 }
                return s
            }
            return m
        }
        return TrainingState(routines: [routine], workouts: [past], active: active)
    }
}

/// Today's lift card for the selected day's workout: its name, "N min · done/sets", one pill per set, and whether
/// the card continues the workout (play) or opens the finished session (check).
public struct TodayLiftCard: Equatable, Sendable {
    public let workoutID: String
    public let name: String
    public let minutes: Int
    public let done: Int
    public let sets: Int
    public let pills: [Bool]
    public let isFinished: Bool

    public init(workout: TrainingWorkout, now: Date) {
        workoutID = workout.id
        name = TrainingLogic.title(workout)
        // The one minutes rule, as History, the receipt and Finish use it.
        minutes = TrainingLogic.sessionMinutes(workout, now: now)
        pills = workout.movements.flatMap(\.sets).map(\.completed)
        done = workout.completedSets
        sets = pills.count
        isFinished = workout.endedAt != nil
    }

    /// The spoken label: "Upper A, 9 of 16 sets, continue" or "…, finished".
    public var spokenKey: String { isFinished ? "s3.finishedLift" : "s3.continueLift" }
}
// MARK: - Browsing, routines, history and the receipt

/// Saved sessions grouped into Monday-to-Sunday weeks, newest first.
public struct TrainingHistoryWeek: Identifiable, Equatable {
    public let id: Date
    public let workouts: [TrainingWorkout]
    public let end: Date
    public let live: TrainingWorkout?
}

/// The top-set trend on an exercise page: plate-step grid, value range and point positions.
public struct TrainingTrendAxis: Equatable, Sendable {
    public let low: Double
    public let high: Double
    public let step: Double
    public var gridValues: [Double] {
        stride(from: low, through: high + 1e-6, by: step).map { $0 }
    }
    public init(values: [Double]) {
        let minimum = values.min() ?? 0, maximum = values.max() ?? 0
        let raw = (maximum - minimum) / 3
        let step = [1, 2, 2.5, 5, 10, 20, 25, 50].first { $0 >= (raw == 0 ? 1 : raw) } ?? 50
        var low = (minimum / step).rounded(.down) * step, high = (maximum / step).rounded(.up) * step
        if low == minimum { low -= step }
        if high == maximum { high += step }
        self.low = max(0, low)
        self.high = high
        self.step = step
    }
    /// 0 at the top, 1 at the bottom of the plot.
    public func position(_ value: Double) -> Double { high > low ? (high - value) / (high - low) : 0.5 }
    /// The session under a finger at `fraction` (0…1) across the points.
    public static func index(at fraction: Double, count: Int) -> Int {
        guard count > 1 else { return 0 }
        return min(count - 1, max(0, Int((fraction * Double(count - 1)).rounded())))
    }
}

/// One saved session of one exercise: its top value, the set list and whether it set a record.
public struct TrainingExerciseSession: Identifiable, Equatable {
    public let id: String
    public let date: Date
    public let value: Double
    /// Reps, or seconds for timed holds.
    public let counts: [Int]
    public let record: Bool
}

/// The receipt's numbers: volume against last time and the stats row.
public struct TrainingSessionSummary: Equatable {
    public let volume: Double
    public let slices: [Double]
    public let baseline: Double?
    public let minutes: Int
    public let sets: Int
    public let recordSetByMovement: [String: String]
    public var records: Int { recordSetByMovement.count }
    /// Rounded percent change against last time, nil without a previous session.
    public var change: Int? {
        guard let baseline, let delta = TrainingDelta(now: volume, before: baseline) else { return nil }
        switch delta {
        case .same: return 0
        case .up(let value): return value
        case .down(let value): return -value
        }
    }
}

public extension TrainingLogic {
    static func editMinutes(_ workout: TrainingWorkout, now: Date) -> Int {
        max(1, sessionMinutes(workout, now: now))
    }

    static func editedEnd(original: TrainingWorkout?, start: Date, minutes: Int, now: Date) -> Date {
        if let original, let end = original.endedAt, minutes == editMinutes(original, now: now) {
            return start == original.startedAt ? end : start.addingTimeInterval(end.timeIntervalSince(original.startedAt))
        }
        return start.addingTimeInterval(Double(minutes) * 60)
    }

    /// Calendar weeks for history: Monday to Sunday, as the redesign groups them.
    static func historyCalendar(_ base: Calendar = .current) -> Calendar {
        var calendar = base
        calendar.firstWeekday = 2
        calendar.minimumDaysInFirstWeek = 4
        return calendar
    }

    static func historyWeeks(_ workouts: [TrainingWorkout], live: TrainingWorkout? = nil, query: String = "", calendar: Calendar = historyCalendar())
        -> [TrainingHistoryWeek] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        func matches(_ workout: TrainingWorkout) -> Bool { term.isEmpty || title(workout).localizedCaseInsensitiveContains(term) }
        func start(_ workout: TrainingWorkout) -> Date {
            calendar.dateInterval(of: .weekOfYear, for: workout.startedAt)?.start ?? calendar.startOfDay(for: workout.startedAt)
        }
        let grouped = Dictionary(grouping: workouts.filter(matches), by: start)
        let active = live.flatMap { matches($0) ? $0 : nil }
        let liveStart = active.map(start)
        var starts = Set(grouped.keys)
        if let liveStart { starts.insert(liveStart) }
        return starts.sorted(by: >).map { day in
            TrainingHistoryWeek(id: day, workouts: (grouped[day] ?? []).sorted { $0.startedAt > $1.startedAt },
                                end: calendar.date(byAdding: .day, value: 6, to: day) ?? day,
                                live: day == liveStart ? active : nil)
        }
    }

    /// Completed weighted volume of every set in the user's unit.
    static func volume(_ workout: TrainingWorkout, unit: TrainingWeightUnit) -> Double {
        liftedVolume(workout, unit: unit).reduce(0, +)
    }

    /// The routine to suggest next: the one after the routine most recently trained, in list order.
    static func nextRoutine(_ routines: [TrainingRoutine], workouts: [TrainingWorkout]) -> TrainingRoutine? {
        guard !routines.isEmpty else { return nil }
        let latest = workouts.filter { w in routines.contains { $0.id == w.routineID } }.max { $0.startedAt < $1.startedAt }
        guard let latest, let index = routines.firstIndex(where: { $0.id == latest.routineID }) else { return routines.first }
        return routines[(index + 1) % routines.count]
    }

    /// The latest saved session of a routine.
    static func lastSession(of routine: TrainingRoutine, in workouts: [TrainingWorkout]) -> TrainingWorkout? {
        workouts.filter { $0.routineID == routine.id && $0.endedAt != nil }.max { $0.startedAt < $1.startedAt }
    }

    /// Minutes the routine took last time; nil for a routine never trained.
    static func routineMinutes(_ routine: TrainingRoutine, workouts: [TrainingWorkout]) -> Int? {
        lastSession(of: routine, in: workouts).map { sessionMinutes($0, now: $0.startedAt) }
    }

    /// Last time's top set: the heaviest, then the most reps (or longest hold).
    static func topSet(_ sets: [TrainingSet], mode: TrainingMode) -> TrainingSet? {
        var movement = TrainingMovement(exercise: TrainingExercise(id: "", name: "", category: "", equipment: "", mode: mode))
        movement.sets = sets.map { var s = $0; s.completed = true; return s }
        return TrainingComparison.best(in: movement)
    }

    /// Every saved session of one exercise, oldest first, with its top value and record flag.
    /// A record beats every earlier session's top (lower assistance counts as better).
    static func exerciseSessions(for exercise: TrainingExercise, workouts: [TrainingWorkout], unit: TrainingWeightUnit)
        -> [TrainingExerciseSession] {
        var best: Double?
        return workouts.filter { $0.endedAt != nil }.sorted { $0.startedAt < $1.startedAt }.compactMap { workout in
            let sets = workout.movements.filter { $0.exercise.id == exercise.id && $0.exercise.mode == exercise.mode }
                .flatMap(\.sets).filter { $0.completed && $0.kind != .warmup }
            guard let top = topSet(sets, mode: exercise.mode) else { return nil }
            let value: Double
            switch exercise.mode {
            case .bodyweight: value = Double(top.reps)
            case .timed: value = Double(top.seconds)
            case .weighted, .assisted: value = unit.displayed(top.weightKg)
            }
            let improves = best.map { exercise.mode == .assisted ? value < $0 - 1e-9 : value > $0 + 1e-9 } ?? false
            if best == nil || improves { best = value }
            return TrainingExerciseSession(id: workout.id, date: workout.startedAt, value: value,
                                           counts: sets.map { exercise.mode == .timed ? $0.seconds : $0.reps }, record: improves)
        }
    }

    /// The receipt's hero and stats for a saved session.
    static func sessionSummary(_ workout: TrainingWorkout, history: [TrainingWorkout], unit: TrainingWeightUnit, now: Date)
        -> TrainingSessionSummary {
        let slices = liftedVolume(workout, unit: unit)
        let previous = TrainingComparison.previous(to: workout, in: history)
        return TrainingSessionSummary(
            volume: slices.reduce(0, +), slices: slices.filter { $0 > 0 },
            baseline: previous.map { volume($0, unit: unit) }.flatMap { $0 > 0 ? $0 : nil },
            minutes: sessionMinutes(workout, now: now), sets: workout.completedSets,
            recordSetByMovement: Dictionary(weightRecords(workout, history: history).map { ($0.movement.id, $0.set.id) }, uniquingKeysWith: { first, _ in first }))
    }

    /// Rest choices for the editor's rest chip, always including the current value.
    static func restOptions(including current: Int) -> [Int] {
        Array(Set([0, 30, 45, 60, 75, 90, 105, 120, 150, 180, 210, 240, 300, current])).filter { (0...3600).contains($0) }.sorted()
    }

    /// Moves a movement from one position to another, keeping its prescription.
    static func moveMovement(_ movements: inout [TrainingMovement], from source: Int, to destination: Int) {
        guard movements.indices.contains(source), movements.indices.contains(destination), source != destination else { return }
        let movement = movements.remove(at: source)
        movements.insert(movement, at: destination)
    }
}

public extension TrainingCatalog {
    /// The muscle filters in the redesign's order; groups only custom movements use follow.
    static func muscleGroups(_ exercises: [TrainingExercise]) -> [String] {
        let order = ["Chest", "Back", "Legs", "Shoulders", "Arms", "Core"]
        let extra = Set(exercises.map(\.category)).subtracting(order).sorted()
        return order + extra
    }

    /// The short names the redesign uses on routines, sessions and the exercise page.
    /// The library keeps full names; custom movements keep theirs everywhere.
    static func displayName(_ exercise: TrainingExercise) -> String {
        shortNames[exercise.id] ?? exercise.name
    }

    private static let shortNames: [String: String] = [
        "barbell-bench-press": "Bench press", "barbell-bent-over-row": "Barbell row",
        "incline-dumbbell-press": "Incline press", "dumbbell-lateral-raise": "Lateral raise",
        "barbell-back-squat": "Back squat", "lying-leg-curl": "Leg curl", "standing-calf-raise": "Calf raise",
        "dumbbell-shoulder-press": "Shoulder press", "cable-chest-fly": "Cable fly", "seated-cable-row": "Seated row",
        "cable-triceps-pushdown": "Pushdown", "conventional-deadlift": "Deadlift", "barbell-hip-thrust": "Hip thrust",
        "walking-dumbbell-lunge": "Walking lunge", "hanging-knee-raise": "Knee raise",
    ]
}

#if DEBUG
public extension TrainingLogic {
    /// The redesign's training week over the fixture clock: four routines, the live Upper A at 9 of 16 sets,
    /// and saved sessions across three weeks.
    static func browseProof(at date: Date) -> TrainingState {
        var state = workoutProof(at: date, finished: false, resting: false)
        func movement(_ id: String, _ sets: Int, _ reps: Int, _ load: Double, _ rest: Int) -> TrainingMovement? {
            TrainingCatalog.exercise(id).map { exercise in
                TrainingMovement(exercise: exercise, sets: (0..<sets).map { _ in
                    TrainingSet(weightKg: load, reps: exercise.mode == .timed ? 0 : reps, seconds: exercise.mode == .timed ? reps : 0)
                }, restSeconds: rest)
            }
        }
        let plans: [(String, [(String, Int, Int, Double, Int)])] = [
            ("Upper A", [("barbell-bench-press", 4, 8, 60, 150), ("barbell-bent-over-row", 4, 8, 70, 120),
                         ("incline-dumbbell-press", 3, 10, 22, 120), ("lat-pulldown", 3, 10, 55, 90),
                         ("dumbbell-lateral-raise", 2, 15, 8, 60)]),
            ("Lower A", [("barbell-back-squat", 4, 5, 80, 180), ("romanian-deadlift", 3, 8, 70, 150),
                         ("leg-press", 3, 10, 140, 120), ("lying-leg-curl", 3, 12, 35, 90), ("standing-calf-raise", 3, 12, 60, 60)]),
            ("Upper B", [("dumbbell-shoulder-press", 3, 10, 20, 120), ("pull-up", 3, 8, 0, 120), ("cable-chest-fly", 3, 12, 12.5, 90),
                         ("seated-cable-row", 3, 10, 60, 90), ("barbell-curl", 3, 10, 30, 90), ("cable-triceps-pushdown", 3, 12, 25, 60)]),
            ("Lower B", [("conventional-deadlift", 3, 5, 100, 180), ("barbell-hip-thrust", 3, 10, 80, 120),
                         ("walking-dumbbell-lunge", 3, 12, 16, 90), ("leg-extension", 3, 12, 45, 90),
                         ("hanging-knee-raise", 3, 12, 0, 60), ("plank", 3, 60, 0, 60)]),
        ]
        let note = state.routines.first?.note ?? ""
        state.routines = plans.map { name, rows in
            TrainingRoutine(id: "proof-" + name.lowercased().replacingOccurrences(of: " ", with: "-"), name: name,
                            note: name == "Upper A" ? note : "", movements: rows.compactMap(movement))
        }
        // The pulldown opens with a warm-up and ends with a drop set, so the routine shows its set-kinds line.
        if let i = state.routines[0].movements.firstIndex(where: { $0.exercise.id == "lat-pulldown" }) {
            state.routines[0].movements[i].sets[0].kind = .warmup
            state.routines[0].movements[i].sets[2].kind = .drop
        }
        state.active?.routineID = state.routines[0].id
        // Each session: routine, days ago, minutes, then per movement the logged (load, reps) pairs.
        let sessions: [(Int, Int, Int, [[(Double, Int)]])] = [
            (3, 1, 52, [[(100, 5), (100, 5), (100, 5)], [(80, 10), (80, 10), (80, 10)], [(16, 12), (16, 12), (16, 12)],
                        [(45, 12), (45, 12), (45, 11)], [(0, 12), (0, 12), (0, 10)], [(0, 60), (0, 60), (0, 45)]]),
            (2, 2, 47, [[(20, 10), (20, 9), (20, 8)], [(0, 8), (0, 7), (0, 6)], [(12.5, 12), (12.5, 12), (12.5, 12)],
                        [(60, 10), (60, 10), (60, 10)], [(30, 10), (30, 9), (30, 8)], [(25, 12), (25, 12), (25, 12)]]),
            (1, 4, 55, [[(80, 5), (80, 5), (80, 5), (80, 5)], [(70, 8), (70, 8), (70, 8)], [(140, 10), (140, 10), (140, 10)],
                        [(35, 12), (35, 12), (35, 10)], [(60, 12), (60, 12), (60, 12)]]),
            (0, 6, 56, [[(60, 8), (60, 8), (60, 8), (60, 8)], [(70, 8), (70, 8), (70, 8), (70, 7)], [(22, 10), (22, 10), (22, 9)],
                        [(55, 10), (55, 9), (55, 9)], [(8, 14), (8, 12)]]),
            (3, 8, 50, [[(95, 5), (95, 5), (95, 5)], [(80, 10), (80, 10), (80, 10)], [(16, 12), (16, 12), (16, 10)],
                        [(45, 12), (45, 11), (45, 10)], [(0, 12), (0, 10), (0, 10)], [(0, 60), (0, 45), (0, 45)]]),
            (2, 10, 45, [[(20, 10), (20, 8), (20, 8)], [(0, 7), (0, 7), (0, 6)], [(12.5, 12), (12.5, 12), (12.5, 10)],
                         [(57.5, 10), (57.5, 10), (57.5, 10)], [(30, 9), (30, 8), (30, 8)], [(25, 12), (25, 12), (25, 10)]]),
            (1, 12, 53, [[(77.5, 5), (77.5, 5), (77.5, 5), (77.5, 5)], [(70, 8), (70, 8), (70, 7)],
                         [(135, 10), (135, 10), (135, 10)], [(35, 12), (35, 10), (35, 10)], [(60, 12), (60, 12), (60, 10)]]),
        ]
        state.workouts = sessions.enumerated().map { index, session in
            let (plan, days, minutes, logged) = session
            let routine = state.routines[plan]
            let start = date.addingTimeInterval(-Double(days) * 86400 - Double(minutes) * 60 - 3600)
            return TrainingWorkout(
                id: "proof-session-\(index)", name: routine.name, routineID: routine.id, startedAt: start,
                endedAt: start.addingTimeInterval(Double(minutes) * 60), updatedAt: start,
                movements: zip(routine.movements, logged).map { movement, pairs in
                    var m = movement
                    m.id = "proof-session-\(index)-" + movement.exercise.id
                    m.sets = pairs.map { load, count in
                        TrainingSet(weightKg: load, reps: movement.exercise.mode == .timed ? 0 : count,
                                    seconds: movement.exercise.mode == .timed ? count : 0, completed: true)
                    }
                    return m
                })
        }
        return state
    }

    /// Ten bench sessions, eight days apart, climbing in plate steps to today's top set.
    static func exerciseHistoryProof(at date: Date) -> [TrainingWorkout] {
        guard let exercise = TrainingCatalog.exercise("barbell-bench-press") else { return [] }
        let loads: [Double] = [52.5, 55, 55, 57.5, 57.5, 60, 60, 60, 60, 62.5]
        return loads.enumerated().map { index, load in
            let start = date.addingTimeInterval(-Double((9 - index) * 8) * 86400 - 3600)
            let reps = index == 9 ? [8, 8, 8, 7] : index == 8 ? [8, 8, 8, 8] : [8, 8, 7, 7 - index % 2]
            let sets = reps.map { TrainingSet(weightKg: load, reps: $0, completed: true) }
            return TrainingWorkout(id: "proof-bench-\(index)", name: "Upper A", startedAt: start,
                                   endedAt: start.addingTimeInterval(3000), updatedAt: start,
                                   movements: [TrainingMovement(exercise: exercise, sets: sets)])
        }
    }
}
#endif
