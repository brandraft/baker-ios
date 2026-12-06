import BakerLedger
import Foundation

/// Changes to a running workout that touch today only: adding a set, skipping sets or an exercise, and
/// undoing a skip. The routine changes only when Finish's Update is chosen (`TrainingRoutineChanges`).
public enum TrainingSessionEdit {
    /// What a skip did, kept by its toast so Undo can put the workout's movements back exactly.
    public struct Skip: Equatable, Sendable {
        public fileprivate(set) var restingMovementID: String?
        public let before: [TrainingMovement]
        public let after: [TrainingMovement]
        /// The set the page showed before the skip, restored with the movements.
        public let selectedBefore: String?
        /// Where focus goes after the skip; nil when nothing is left to log.
        public let next: String?
        /// The exercise that left today, if the skip removed one.
        public let removedMovement: String?
        public let skippedSets: Int
        public let exerciseName: String
        /// The skipped set's position, from 1, when one set was skipped and its exercise stayed.
        public let setNumber: Int?
        /// True when Remove exercise took the exercise out, logged sets included, rather than a skip.
        public fileprivate(set) var removedWhole = false
        /// True when Replace exercise swapped the exercise for another, with Undo restoring the original.
        public fileprivate(set) var replaced = false
    }

    // MARK: Add

    /// Adds a set copying the exercise's last one. `focusesNew` is true when every other set of that
    /// exercise was done, so the "+" and the rest page's Another set move focus to it.
    public static func addingSet(to movementID: String, in workout: TrainingWorkout)
        -> (workout: TrainingWorkout, setID: String, focusesNew: Bool)? {
        guard let mi = workout.movements.firstIndex(where: { $0.id == movementID }) else { return nil }
        var w = workout
        let allDone = w.movements[mi].sets.allSatisfy(\.completed)
        w.movements[mi] = TrainingComparison.addingSet(to: w.movements[mi])
        guard let id = w.movements[mi].sets.last?.id else { return nil }
        return (w, id, allDone)
    }

    // MARK: Skip

    /// Skips one pending set. A movement keeps at least one set, so skipping an exercise's last set takes
    /// the exercise out of today.
    public static func skippingSet(_ setID: String, in workout: TrainingWorkout, selected: String?, at date: Date = Date()) -> (workout: TrainingWorkout, skip: Skip)? {
        guard let mi = workout.movements.firstIndex(where: { $0.sets.contains { $0.id == setID } }),
              let si = workout.movements[mi].sets.firstIndex(where: { $0.id == setID }),
              !workout.movements[mi].sets[si].completed else { return nil }
        let movement = workout.movements[mi]
        var w = workout
        let removesMovement = movement.sets.count == 1
        if removesMovement { w.movements.remove(at: mi) } else { w.movements[mi].sets.remove(at: si) }
        var result = finish(w, from: workout, anchor: setID, skipped: [setID], selected: selected,
                      removedMovement: removesMovement ? movement.id : nil, name: TrainingCatalog.displayName(movement.exercise),
                      setNumber: removesMovement ? nil : si + 1)
        if movement.sets[si].kind == .drop, si > 0, movement.sets[si - 1].completed,
           workout.restEndsAt == nil,
           TrainingLogic.nextSet(after: movement.sets[si - 1].id, in: workout) == setID,
           let end = TrainingLogic.restEnd(after: si - 1, movementIndex: mi, in: result.workout, at: date) {
            result.workout.restEndsAt = end
            result.skip.restingMovementID = movement.id
        }
        return result
    }

    /// Skips every pending set of an exercise. With nothing logged, the exercise leaves today.
    public static func skippingRemaining(of movementID: String, in workout: TrainingWorkout, selected: String?) -> (workout: TrainingWorkout, skip: Skip)? {
        guard let mi = workout.movements.firstIndex(where: { $0.id == movementID }) else { return nil }
        let movement = workout.movements[mi]
        let pending = movement.sets.filter { !$0.completed }
        guard let anchor = pending.first?.id else { return nil }
        var w = workout
        let removesMovement = pending.count == movement.sets.count
        if removesMovement { w.movements.remove(at: mi) } else { w.movements[mi].sets.removeAll { !$0.completed } }
        return finish(w, from: workout, anchor: anchor, skipped: Set(pending.map(\.id)), selected: selected,
                      removedMovement: removesMovement ? movement.id : nil, name: TrainingCatalog.displayName(movement.exercise),
                      setNumber: nil)
    }

    /// Removes an exercise from today with every set on it, logged ones included. The toast's Undo puts it
    /// back where it was, as long as nothing else changed the movements meanwhile.
    public static func removingMovement(_ movementID: String, in workout: TrainingWorkout, selected: String?) -> (workout: TrainingWorkout, skip: Skip)? {
        guard let mi = workout.movements.firstIndex(where: { $0.id == movementID }) else { return nil }
        let movement = workout.movements[mi]
        guard let anchor = (movement.sets.first { !$0.completed } ?? movement.sets.first)?.id else { return nil }
        var w = workout
        w.movements.remove(at: mi)
        var result = finish(w, from: workout, anchor: anchor, skipped: Set(movement.sets.map(\.id)), selected: selected,
                            removedMovement: movement.id, name: TrainingCatalog.displayName(movement.exercise), setNumber: nil)
        result.skip.removedWhole = true
        return result
    }

    /// Replaces an exercise in place with a fresh seeded set. Undo puts the original movement and all of its
    /// sets (logged ones included) back as long as nothing else changed the movements meanwhile.
    public static func replacingMovement(_ movementID: String, with exercise: TrainingExercise, seed: TrainingSet, in workout: TrainingWorkout) -> (workout: TrainingWorkout, skip: Skip)? {
        guard let mi = workout.movements.firstIndex(where: { $0.id == movementID }) else { return nil }
        let original = workout.movements[mi]
        var w = workout
        w.movements[mi].exercise = exercise
        w.movements[mi].sets = [seed]
        var skip = Skip(before: workout.movements, after: w.movements, selectedBefore: nil, next: seed.id,
                        removedMovement: nil, skippedSets: original.sets.count,
                        exerciseName: TrainingCatalog.displayName(original.exercise), setNumber: nil)
        skip.replaced = true
        return (w, skip)
    }

    public enum SkipFocus: Equatable {
        case unchanged
        case move(to: String?, slides: Bool)
    }

    public static func focus(after skip: Skip, focused: String?) -> SkipFocus {
        guard let focused,
              let from = skip.before.first(where: { $0.sets.contains { $0.id == focused } }),
              !skip.after.contains(where: { $0.sets.contains { $0.id == focused } }) else { return .unchanged }
        guard let next = skip.next else { return .move(to: nil, slides: false) }
        return .move(to: next, slides: !from.sets.contains { $0.id == next })
    }

    /// The snapshot back, only while the movements are still what the skip left; a rest ending or a name
    /// change don't count, any other change to the movements does.
    public static func undoing(_ skip: Skip, in workout: TrainingWorkout) -> TrainingWorkout? {
        guard workout.movements == skip.after else { return nil }
        var w = workout
        if skip.restingMovementID != nil { w.restEndsAt = nil }
        w.movements = skip.before
        return w
    }

    private static func finish(_ edited: TrainingWorkout, from original: TrainingWorkout, anchor: String, skipped: Set<String>,
                               selected: String?, removedMovement: String?, name: String, setNumber: Int?)
        -> (workout: TrainingWorkout, skip: Skip) {
        var w = edited
        // A superset partner left on its own is a plain exercise again.
        if let group = original.movements.first(where: { $0.id == removedMovement })?.supersetID,
           w.movements.filter({ $0.supersetID == group }).count == 1,
           let lone = w.movements.firstIndex(where: { $0.supersetID == group }) {
            w.movements[lone].supersetID = nil
        }
        let next = nextPending(after: anchor, skipped: skipped, before: original, after: w)
        // Nothing left to log: no rest runs towards a set that isn't there.
        if next == nil { w.restEndsAt = nil }
        return (w, Skip(before: original.movements, after: w.movements, selectedBefore: selected, next: next,
                        removedMovement: removedMovement, skippedSets: skipped.count, exerciseName: name, setNumber: setNumber))
    }

    /// The next pending set after the skipped position, in the order logging uses: straight sets in turn,
    /// a superset round by round (a1 b1 a2 b2), wrapping round the workout. The skipped sets never count.
    static func nextPending(after anchor: String, skipped: Set<String>, before: TrainingWorkout, after: TrainingWorkout) -> String? {
        let pending = Set(after.movements.flatMap(\.sets).filter { !$0.completed }.map(\.id))
        guard !pending.isEmpty else { return nil }
        let order = loggingOrder(before)
        guard let start = order.firstIndex(of: anchor) else { return TrainingLogic.focus(after)?.setID }
        for offset in 1...order.count {
            let candidate = order[(start + offset) % order.count]
            if !skipped.contains(candidate), pending.contains(candidate) { return candidate }
        }
        return TrainingLogic.focus(after)?.setID
    }

    /// Every set id in the order `TrainingLogic.focus` walks them.
    static func loggingOrder(_ w: TrainingWorkout) -> [String] {
        var order: [String] = []
        var visited = Set<String>()
        for m in w.movements {
            guard let group = m.supersetID else { order += m.sets.map(\.id); continue }
            guard visited.insert(group).inserted else { continue }
            let members = w.movements.filter { $0.supersetID == group }
            for round in 0..<(members.map(\.sets.count).max() ?? 0) {
                for member in members where member.sets.count > round { order.append(member.sets[round].id) }
            }
        }
        return order
    }
}

/// What Finish's Update would change in the routine: today's saved sets, as Update writes them, against the
/// routine. Exercises match by id and occurrence, whatever their logging mode.
public struct TrainingRoutineChanges: Equatable, Sendable {
    public enum Item: Equatable, Sendable {
        case sets(name: String, delta: Int)
        case dropped(name: String)
        case added(name: String)
    }
    public let named: [Item]
    /// Order, rest, logging mode, superset grouping or set kinds changed.
    public let other: Bool
    public var isEmpty: Bool { named.isEmpty && !other }

    public init(routine: TrainingRoutine, after: TrainingRoutine) {
        func keyed(_ movements: [TrainingMovement]) -> [(key: String, movement: TrainingMovement)] {
            var seen: [String: Int] = [:]
            return movements.map { m in
                let n = seen[m.exercise.id, default: 0]
                seen[m.exercise.id] = n + 1
                return (m.exercise.id + "#\(n)", m)
            }
        }
        let old = keyed(routine.movements), new = keyed(after.movements)
        let oldKeys = Dictionary(uniqueKeysWithValues: old.map { ($0.key, $0.movement) })
        let newKeys = Dictionary(uniqueKeysWithValues: new.map { ($0.key, $0.movement) })
        var named: [Item] = []
        var other = false
        // In the routine's order: set counts and drops; then additions in today's order.
        for (key, before) in old {
            let name = TrainingCatalog.displayName(before.exercise)
            guard let now = newKeys[key] else { named.append(.dropped(name: name)); continue }
            if now.sets.count != before.sets.count { named.append(.sets(name: name, delta: now.sets.count - before.sets.count)) }
            if now.restSeconds != before.restSeconds || now.exercise.mode != before.exercise.mode
                || zip(now.sets, before.sets).contains(where: { $0.kind != $1.kind }) { other = true }
        }
        for (key, now) in new where oldKeys[key] == nil { named.append(.added(name: TrainingCatalog.displayName(now.exercise))) }
        // Order of the exercises both have.
        let common = Set(oldKeys.keys).intersection(newKeys.keys)
        if old.map(\.key).filter(common.contains) != new.map(\.key).filter(common.contains) { other = true }
        // Superset grouping, compared as which matched exercises share a group.
        func groups(_ list: [(key: String, movement: TrainingMovement)]) -> Set<Set<String>> {
            Set(Dictionary(grouping: list.filter { common.contains($0.key) && $0.movement.supersetID != nil },
                           by: { $0.movement.supersetID! }).values.map { Set($0.map(\.key)) }.filter { $0.count > 1 })
        }
        if groups(old) != groups(new) { other = true }
        self.named = named
        self.other = other
    }

    /// Finish's caption for Update: up to two named changes, then how many more.
    public func caption(_ l10n: BakerLocalization = BakerLocalization()) -> String {
        guard !isEmpty else { return l10n.text("training.t1.changesNone") }
        guard !named.isEmpty else { return l10n.text("training.t1.changesOther") }
        let shown = named.prefix(2).map { item -> String in
            switch item {
            case .sets(let name, let delta):
                let key = abs(delta) == 1 ? "training.t1.changeSet" : "training.t1.changeSets"
                return l10n.text(key, values: ["sign": delta > 0 ? "+" : "−", "count": abs(delta), "name": name])
            case .dropped(let name): return l10n.text("training.t1.changeDropped", values: ["name": name])
            case .added(let name): return l10n.text("training.t1.changeAdded", values: ["name": name])
            }
        }
        let more = named.count - shown.count + (other ? 1 : 0)
        let line = shown.joined(separator: " · ")
        return more > 0 ? l10n.text("training.t1.changesMore", values: ["changes": line, "count": more]) : line
    }
}
