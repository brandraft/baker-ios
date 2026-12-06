import Foundation
import BakerLedger

/// Independent unit inventories: switching display units does not turn a 20 kg bar into a 45 lb bar.
public struct TrainingPlateInventory: Codable, Equatable, Sendable {
    public var bar: Double
    public var plates: [Double]
    public init(bar: Double, plates: [Double]) { self.bar = bar; self.plates = plates }
    public static func defaults(for unit: TrainingWeightUnit) -> Self {
        unit == .kilograms ? .init(bar: 20, plates: [25, 20, 15, 10, 5, 2.5, 1.25])
            : .init(bar: 45, plates: [45, 35, 25, 10, 5, 2.5])
    }
    public var valid: Bool {
        bar.isFinite && (0...1000).contains(bar) && plates.count <= 32
            && plates.allSatisfy { $0.isFinite && $0 >= 0.01 && $0 <= 1000 && abs($0 * 100 - ($0 * 100).rounded()) < 0.00001 }
            && Set(plates).count == plates.count
    }
}

public struct TrainingPlateSettings: Codable, Equatable, Sendable {
    public var kilograms = TrainingPlateInventory.defaults(for: .kilograms)
    public var pounds = TrainingPlateInventory.defaults(for: .pounds)
    public init() {}
    public subscript(unit: TrainingWeightUnit) -> TrainingPlateInventory {
        get { unit == .kilograms ? kilograms : pounds }
        set { if unit == .kilograms { kilograms = newValue } else { pounds = newValue } }
    }
    public var valid: Bool { kilograms.valid && pounds.valid }
}

/// Read-only breakdown of the selected set in the current display unit.
public struct TrainingLoadBreakdown: Equatable, Sendable {
    public let total: String
    /// The total without its unit, for the hero number.
    public let amount: String
    public let perSide: String
    public let bar: String
    /// The bar's weight with its unit, for the Bar row.
    public let barWeight: String

    public init(total weight: Double, unit: TrainingWeightUnit) {
        let rack = TrainingPlateInventory.defaults(for: unit)
        let strings = BakerLocalization()
        amount = TrainingFormat.number(weight)
        total = amount + " " + unit.symbol
        barWeight = TrainingFormat.number(rack.bar) + " " + unit.symbol
        bar = strings.text("training.loadBar", values: ["weight": TrainingFormat.number(rack.bar), "unit": unit.symbol])
        guard weight.isFinite, weight <= unit.displayed(10000), let smallest = rack.plates.min() else {
            perSide = strings.text("training.loadInexact")
            return
        }
        if weight + 1e-8 < rack.bar {
            perSide = strings.text("training.loadBelowBar", values: ["weight": TrainingFormat.number(rack.bar), "unit": unit.symbol])
            return
        }

        let step = 2 * smallest
        let steps = (weight - rack.bar) / step
        guard abs(steps - steps.rounded()) < 1e-8 else {
            // Each standard rack can make every increment. Like the original calculator, stay at or below the request.
            let closest = rack.bar + floor(steps) * step
            perSide = strings.text("training.loadClosest", values: ["weight": TrainingFormat.number(closest), "unit": unit.symbol])
            return
        }
        let side = Self.loading(target: Int(steps.rounded()), smallest: smallest, rack: rack, unit: unit)
        perSide = side.isEmpty ? strings.text("training.loadBarOnly") : strings.text("training.loadPerSide", values: [
            "weights": side.map(TrainingFormat.number).joined(separator: " + "), "unit": unit.symbol
        ])
    }

    private static func loading(target: Int, smallest: Double, rack: TrainingPlateInventory, unit: TrainingWeightUnit) -> [Double] {
        guard target > 0 else { return [] }

        // Among equally short loads, prefer a 20 kg plate (80 kg uses 20 + 10 per side).
        let sizes = unit == .kilograms ? [20] + rack.plates.filter { $0 != 20 } : rack.plates
        let steps = sizes.map { Int(($0 / smallest).rounded()) }
        var counts = Array(repeating: target + 1, count: target + 1)
        var choice = Array(repeating: 0, count: target + 1)
        counts[0] = 0
        for amount in 1...target {
            for (index, step) in steps.enumerated() where step <= amount {
                let count = counts[amount - step] + 1
                if count < counts[amount] {
                    counts[amount] = count
                    choice[amount] = index
                }
            }
        }
        var remaining = target
        var side: [Double] = []
        while remaining > 0 {
            let index = choice[remaining]
            side.append(sizes[index])
            remaining -= steps[index]
        }
        return side.sorted(by: >)
    }
}

public enum TrainingComparison {
    /// The fixed bar weight applies to straight barbells. EZ bars vary in weight.
    public static func showsBarLoading(for exercise: TrainingExercise) -> Bool {
        // Older sessions persist the general equipment family. Consult the catalog for the specific bar.
        let kit = TrainingCatalog.exercise(exercise.id)?.equipment ?? exercise.equipment
        return exercise.mode == .weighted && exercise.equipment == "Barbell" && kit == "Barbell"
    }
    public static func repetitionIncrement(for mode: TrainingMode) -> Int { mode == .timed ? 5 : 1 }

    /// Never compare unrelated routines, a future session, or this session against itself.
    public static func previous(to workout: TrainingWorkout, in history: [TrainingWorkout]) -> TrainingWorkout? {
        guard let routine = workout.routineID else { return nil }
        return history.filter { $0.id != workout.id && $0.routineID == routine && $0.endedAt != nil && $0.startedAt < workout.startedAt && $0.endedAt! <= workout.startedAt }
            .max { $0.startedAt < $1.startedAt }
    }
    public static func sets(for movement: TrainingMovement, in previous: TrainingWorkout?, workout: TrainingWorkout? = nil) -> [TrainingSet] {
        func matches(_ m: TrainingMovement) -> Bool { m.exercise.id == movement.exercise.id && m.exercise.mode == movement.exercise.mode }
        let occurrence = workout?.movements.prefix { $0.id != movement.id }.filter(matches).count ?? 0
        let candidates = previous?.movements.filter(matches) ?? []
        return candidates.indices.contains(occurrence) ? candidates[occurrence].sets.filter(\.completed) : []
    }
    public static func suggestion(for index: Int, movement: TrainingMovement, previous: [TrainingSet]) -> TrainingSet {
        if previous.indices.contains(index) { return previous[index] }
        let row = movement.sets[index]
        guard index > 0 else { return row }
        let prescribed: Bool
        switch movement.exercise.mode {
        case .weighted, .assisted: prescribed = row.weightKg > 0 || row.reps > 0
        case .bodyweight: prescribed = row.reps > 0
        case .timed: prescribed = row.seconds > 0
        }
        return prescribed ? row : movement.sets[index - 1]
    }
    public static func addingSet(to movement: TrainingMovement) -> TrainingMovement {
        var next = movement
        var set = movement.sets.last ?? TrainingSet()
        set.id = UUID().uuidString; set.completed = false; set.timerStartedAt = nil; set.timerElapsedSeconds = nil
        next.sets.append(set)
        return next
    }
    public struct Difference: Equatable, Sendable {
        public var value: Double
        public var key: String
        public var improved: Bool
    }
    public static func difference(_ today: TrainingSet, _ last: TrainingSet?, mode: TrainingMode, unit: TrainingWeightUnit) -> Difference {
        guard let last else { return .init(value: 0, key: "extra", improved: false) }
        if mode == .timed { let d = Double(today.seconds - last.seconds); return .init(value: d, key: d == 0 ? "same" : "secondsDifference", improved: d > 0) }
        let weight = unit.displayed(today.weightKg - last.weightKg)
        if mode != .bodyweight && abs(weight) > 0.0001 {
            return .init(value: weight, key: "weightDifference", improved: mode == .assisted ? weight < 0 : weight > 0)
        }
        let reps = Double(today.reps - last.reps)
        return .init(value: reps, key: reps == 0 ? "same" : "repsDifference", improved: reps > 0)
    }
    public static func totals(movement: TrainingMovement, last: [TrainingSet], unit: TrainingWeightUnit) -> (total: Double, difference: Double) {
        var total = 0.0, baseline = 0.0
        for (index, set) in movement.sets.enumerated() where set.completed {
            func value(_ s: TrainingSet) -> Double {
                switch movement.exercise.mode {
                case .timed: return Double(s.seconds)
                case .bodyweight: return Double(s.reps)
                case .weighted, .assisted: return unit.displayed(s.weightKg) * Double(s.reps)
                }
            }
            total += value(set)
            if last.indices.contains(index) { baseline += value(last[index]) }
        }
        return (total, total - baseline)
    }
    public static func best(in movement: TrainingMovement) -> TrainingSet? {
        movement.sets.filter(\.completed).max { a, b in
            switch movement.exercise.mode {
            case .timed: return a.seconds < b.seconds
            case .bodyweight: return a.reps < b.reps
            case .assisted: return a.weightKg == b.weightKg ? a.reps < b.reps : a.weightKg > b.weightKg
            case .weighted: return a.weightKg == b.weightKg ? a.reps < b.reps : a.weightKg < b.weightKg
            }
        }
    }
    public static func climb(_ workout: TrainingWorkout, history: [TrainingWorkout]) -> [TrainingMovement] {
        let previous = previous(to: workout, in: history)
        return workout.movements.filter { best(in: $0) != nil }.enumerated().sorted { a, b in
            func score(_ m: TrainingMovement) -> Double {
                let last = sets(for: m, in: previous, workout: workout)
                guard !last.isEmpty else { return -Double.greatestFiniteMagnitude }
                let t = totals(movement: m, last: last, unit: .kilograms)
                let baseline = t.total - t.difference
                let delta = m.exercise.mode == .assisted ? -t.difference : t.difference
                return baseline > 0 ? delta / baseline : delta
            }
            let sa = score(a.element), sb = score(b.element)
            return sa == sb ? a.offset < b.offset : sa < sb
        }.map(\.element)
    }
}

// MARK: - P4 Training depth: seeds, typing, toasts, dates, copy and the rest-end alert

/// The values a movement starts from when it joins a workout, a routine or a past session, so the number
/// shown, the scale under it and the set logged are the same number from the first frame.
public enum TrainingSeed {
    /// The last logged work set of this exercise (same logging mode), newest session first.
    public static func lastSet(for exercise: TrainingExercise, workouts: [TrainingWorkout]) -> TrainingSet? {
        let history = TrainingLogic.editorHistory(for: exercise, workouts: workouts)
        return history.first { $0.kind != .warmup } ?? history.first
    }

    /// The first set of a new movement: last time's load and reps if there is one; otherwise the empty bar
    /// for a barbell (`bar` in the user's unit, for the chosen unit) or the bottom of the load scale.
    public static func set(for exercise: TrainingExercise, workouts: [TrainingWorkout], unit: TrainingWeightUnit,
                           bar: Double) -> TrainingSet {
        var set = TrainingSet()
        if let last = lastSet(for: exercise, workouts: workouts) {
            set.weightKg = last.weightKg
            set.reps = last.reps
            set.seconds = last.seconds
        } else if exercise.mode == .weighted || exercise.mode == .assisted {
            let start = ["Barbell", "EZ bar"].contains(exercise.equipment) && exercise.mode == .weighted && bar.isFinite && bar >= 0
                ? bar : TrainingLogic.loadScale(equipment: exercise.equipment, unit: unit).range.lowerBound
            set.weightKg = unit.kilograms(start)
        }
        if exercise.mode == .bodyweight || exercise.mode == .timed { set.weightKg = 0 }
        set.weightKg = atLeastTheBar(set.weightKg, exercise: exercise, unit: unit, bar: bar)
        return set
    }

    /// Legacy "0 × 8" barbell rows predate including the bar in the load.
    public static func atLeastTheBar(_ weightKg: Double, exercise: TrainingExercise, unit: TrainingWeightUnit, bar: Double) -> Double {
        guard weightKg == 0, exercise.mode == .weighted, ["Barbell", "EZ bar"].contains(exercise.equipment), bar.isFinite, bar > 0 else { return weightKg }
        return unit.kilograms(bar)
    }

    /// A movement added to a live workout: one set, seeded.
    public static func movement(_ exercise: TrainingExercise, workouts: [TrainingWorkout], unit: TrainingWeightUnit,
                                bar: Double) -> TrainingMovement {
        TrainingMovement(exercise: exercise, sets: [set(for: exercise, workouts: workouts, unit: unit, bar: bar)])
    }
}

/// Typing into a number field replaces a value the user hasn't typed: the field empties on focus and shows
/// the old value as its prompt; leaving it empty puts the old value back.
public struct TrainingFieldEntry: Equatable, Sendable {
    public var text: String
    /// The value the field held when it took focus, shown as the prompt while the field is empty.
    public var held: String?

    public init(text: String, held: String? = nil) { self.text = text; self.held = held }

    /// Focus: a zero, an empty field or a value the user hasn't typed into is held and cleared.
    public static func focused(_ text: String, typed: Bool) -> TrainingFieldEntry {
        let zero = Double(text.replacingOccurrences(of: ",", with: ".")).map { $0 == 0 } ?? text.isEmpty
        return typed && !zero ? TrainingFieldEntry(text: text) : TrainingFieldEntry(text: "", held: text)
    }

    /// What the rest of the screen reads while the field is being typed into: the held value until a digit lands.
    public var shown: String { text.isEmpty ? held ?? "" : text }

    /// Focus leaves: nothing typed restores the held value.
    public var ended: String { shown }
}

public extension TrainingFormat {
    /// Today's header pattern, the app's one way to write a day: "Monday 30 November".
    static func day(_ date: Date, timeZone: TimeZone = .current) -> String { dated(date, "EEEE d MMMM", timeZone) }
    /// A session's date and start: "Monday 30 November, 18:05".
    static func dayTime(_ date: Date, timeZone: TimeZone = .current) -> String { dated(date, "EEEE d MMMM, HH:mm", timeZone) }
    /// The short form beside a routine's movements: "Sat 21 Nov".
    static func shortDay(_ date: Date, timeZone: TimeZone = .current) -> String { dated(date, "EEE d MMM", timeZone) }
    /// Day and month only, day first: "18 Sep" (chart axes, "since 18 Sep", "Against last time").
    static func dayMonth(_ date: Date, timeZone: TimeZone = .current) -> String { dated(date, "d MMM", timeZone) }

    /// Training's one date formatter: every Training date goes through here.
    private static func dated(_ date: Date, _ pattern: String, _ timeZone: TimeZone) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = timeZone
        format.dateFormat = pattern
        return format.string(from: date)
    }

    /// "1 set" / "3 sets", "1 movement" / "5 movements", "Barbell · 1 set".
    static func sets(_ count: Int) -> String {
        BakerLocalization().text(count == 1 ? "training.p4.setOne" : "training.s8.setCount", values: ["count": count])
    }
    static func movements(_ count: Int) -> String {
        BakerLocalization().text(count == 1 ? "training.p4.movementOne" : "training.s8.movementCount", values: ["count": count])
    }
    static func equipmentSets(_ equipment: String, count: Int) -> String {
        BakerLocalization().text(count == 1 ? "training.p4.equipmentSet" : "training.s8.equipmentSets",
                                 values: ["equipment": equipment.replacingOccurrences(of: " / ", with: " · "), "count": count])
    }
}

/// What Finish offers about routines.
public enum TrainingFinishChoice: String, CaseIterable, Sendable {
    /// Started from a routine: leave it as it was.
    case keep
    /// No routine: save only this workout.
    case justThis
    case saveNew
    case update

    /// A routine's workout can keep, copy or update it; a workout without one, or whose routine was deleted
    /// meanwhile, can stay alone or become one.
    public static func choices(routineID: String?, routineExists: Bool = true) -> [TrainingFinishChoice] {
        routineID == nil || !routineExists ? [.justThis, .saveNew] : [.keep, .saveNew, .update]
    }

    public var key: String {
        switch self {
        case .keep: return "training.keepRoutine"
        case .justThis: return "training.p4.justThisWorkout"
        case .saveNew: return "training.saveAsRoutine"
        case .update: return "training.updateRoutine"
        }
    }
}

public extension TrainingLogic {
    /// The name a workout is stored with until the user names it: a storage marker, not copy, so it is
    /// never localized and never shown (see `title`). The ledger needs a non-empty name.
    static let defaultName = "Open session"

    /// Whether a stored name is the unnamed marker (or empty), compared without the user's language.
    static func isPlaceholder(_ name: String) -> Bool {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty || name == defaultName
    }

    /// The title a workout shows: its own name, or for an unnamed workout without a routine,
    /// what it trains ("Arms", "Bench press + 2"), or "Workout" before it has movements.
    static func title(_ workout: TrainingWorkout) -> String {
        let name = workout.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard workout.routineID == nil, isPlaceholder(name) else { return name }
        return workout.movements.isEmpty ? BakerLocalization().text("training.p4.workout") : suggestedRoutineName(workout)
    }
}

// MARK: Rest-end alert

/// Whether the user lets the app post a notification.
public enum TrainingRestAlertPermission: Equatable, Sendable { case undetermined, allowed, denied }

/// A local notification for the end of a rest: "Rest over", and the next movement's name.
public struct TrainingRestAlert: Equatable, Sendable {
    public static let identifier = "baker.training.rest-over"
    public let fireAt: Date
    public let title: String
    public let body: String
}

/// The system's notification centre, behind a seam so the decisions can be tested.
@MainActor public protocol TrainingRestAlertCenter: AnyObject {
    func permission() async -> TrainingRestAlertPermission
    /// Asks once; true when the user allowed it.
    func requestPermission() async -> Bool
    /// Replaces any pending rest alert.
    func schedule(_ alert: TrainingRestAlert) async
    func cancel() async
}

/// Keeps one pending notification in step with the live workout's rest: scheduled when a rest starts,
/// moved when it is adjusted, removed when it is skipped, ends in the foreground, or the workout is
/// finished or discarded. Permission is asked the first time a rest starts, never at launch, and a "no"
/// is never asked again.
@MainActor public final class TrainingRestAlerts {
    public enum Decision: Equatable {
        case schedule(TrainingRestAlert)
        case cancel
        case keep
    }

    private let center: TrainingRestAlertCenter
    /// The alert pending now (fire date and copy), as this object last scheduled it.
    public private(set) var scheduled: TrainingRestAlert?
    private var queue: Task<Void, Never>?

    public init(center: TrainingRestAlertCenter) { self.center = center }

    /// What to do for `active` given the alert already pending (`scheduled`). `selectedSet` is the set the
    /// logger shows next when the user swiped ahead, so the alert names what the Rest page names.
    public static func decide(active: TrainingWorkout?, selectedSet: String? = nil, scheduled: TrainingRestAlert?, now: Date) -> Decision {
        guard let workout = active, let end = workout.restEndsAt, end > now, TrainingLogic.focus(workout) != nil
        else { return scheduled == nil ? .keep : .cancel }
        let wanted = alert(for: workout, end: end, selectedSet: selectedSet)
        if let scheduled, scheduled.title == wanted.title, scheduled.body == wanted.body,
           abs(scheduled.fireAt.timeIntervalSince(end)) < 0.001 { return .keep }
        return .schedule(wanted)
    }

    /// Lock-screen copy: nothing beyond "Rest over" and the next movement's name.
    public static func alert(for workout: TrainingWorkout, end: Date, selectedSet: String? = nil) -> TrainingRestAlert {
        let l10n = BakerLocalization()
        let next = TrainingLogic.focus(workout, selectedSet: selectedSet).flatMap { f in workout.movements.first { $0.id == f.movementID } }
        return TrainingRestAlert(
            fireAt: end, title: l10n.text("training.p4.restOver"),
            body: next.map { l10n.text("training.p4.restNext", values: ["name": TrainingCatalog.displayName($0.exercise)]) } ?? "")
    }

    /// Brings the pending notification in line with the workout. Calls run in order. `fresh` is for a load
    /// (launch, relaunch after a kill, a clock change, a backup import): this object can't know what an
    /// earlier run left pending, so with no future rest it cancels anyway. Cancelling never asks.
    public func sync(_ active: TrainingWorkout?, selectedSet: String? = nil, now: Date = Date(), fresh: Bool = false) {
        var decision = Self.decide(active: active, selectedSet: selectedSet, scheduled: scheduled, now: now)
        if fresh, decision == .keep, scheduled == nil { decision = .cancel }
        switch decision {
        case .keep: return
        case .cancel:
            scheduled = nil
            enqueue { center in await center.cancel() }
        case .schedule(let alert):
            scheduled = alert
            enqueue { [weak self] center in
                var permission = await center.permission()
                if permission == .undetermined { permission = await center.requestPermission() ? .allowed : .denied }
                // The rest may have moved or ended while the question was up.
                guard permission == .allowed, self?.scheduled == alert else { return }
                await center.schedule(alert)
            }
        }
    }

    /// Waits for the calls made so far (tests).
    public func settle() async { await queue?.value }

    private func enqueue(_ work: @escaping @MainActor (TrainingRestAlertCenter) async -> Void) {
        let previous = queue, center = center
        queue = Task { @MainActor in
            await previous?.value
            await work(center)
        }
    }
}
