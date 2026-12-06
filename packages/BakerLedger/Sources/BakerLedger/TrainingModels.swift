import Foundation

public enum TrainingMode: String, Codable, CaseIterable, Sendable {
    case weighted, bodyweight, assisted, timed
}
public enum TrainingWeightUnit: String, Codable, CaseIterable, Sendable {
    case kilograms, pounds
    public var symbol: String { self == .kilograms ? "kg" : "lb" }
    public func displayed(_ kilograms: Double) -> Double { self == .kilograms ? kilograms : kilograms * 2.2046226218 }
    public func kilograms(_ displayed: Double) -> Double { self == .kilograms ? displayed : displayed / 2.2046226218 }
}
public enum TrainingSetKind: String, Codable, CaseIterable, Sendable {
    case work, warmup, drop, failure
}
public struct TrainingExercise: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var category: String
    public var equipment: String
    public var mode: TrainingMode
    public var updatedAt: Date
    public init(
        id: String, name: String, category: String, equipment: String, mode: TrainingMode, updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.category = category
        self.equipment = equipment
        self.mode = mode
        self.updatedAt = updatedAt
    }
}
public struct TrainingSet: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var kind: TrainingSetKind
    /// Kilograms, including the bar for barbells; assistance kilograms for assisted exercises.
    public var weightKg: Double
    public var reps: Int
    public var seconds: Int
    public var timerStartedAt: Date?
    public var timerElapsedSeconds: Int?
    public var completed: Bool
    public init(
        id: String = UUID().uuidString, kind: TrainingSetKind = .work, weightKg: Double = 0, reps: Int = 8,
        seconds: Int = 45, completed: Bool = false
    ) {
        timerStartedAt = nil
        timerElapsedSeconds = nil
        self.id = id
        self.kind = kind
        self.weightKg = weightKg
        self.reps = reps
        self.seconds = seconds
        self.completed = completed
    }
}
public struct TrainingMovement: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var exercise: TrainingExercise
    public var sets: [TrainingSet]
    public var restSeconds: Int
    public var supersetID: String?
    public init(
        id: String = UUID().uuidString, exercise: TrainingExercise, sets: [TrainingSet] = [TrainingSet()],
        restSeconds: Int = 90, supersetID: String? = nil
    ) {
        self.id = id
        self.exercise = exercise
        self.sets = sets
        self.restSeconds = restSeconds
        self.supersetID = supersetID
    }
}
public struct TrainingRoutine: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var note: String
    public var movements: [TrainingMovement]
    public var updatedAt: Date
    public init(
        id: String = UUID().uuidString, name: String, note: String = "", movements: [TrainingMovement] = [],
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.note = note
        self.movements = movements
        self.updatedAt = updatedAt
    }
}
public struct TrainingWorkout: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var note: String
    public var routineID: String?
    public var startedAt: Date
    public var endedAt: Date?
    public var updatedAt: Date
    public var movements: [TrainingMovement]
    public var restEndsAt: Date?
    public init(
        id: String = UUID().uuidString, name: String, note: String = "", routineID: String? = nil,
        startedAt: Date = Date(), endedAt: Date? = nil, updatedAt: Date = Date(), movements: [TrainingMovement] = [],
        restEndsAt: Date? = nil
    ) {
        self.id = id
        self.name = name
        self.note = note
        self.routineID = routineID
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.updatedAt = updatedAt
        self.movements = movements
        self.restEndsAt = restEndsAt
    }
    public var completedSets: Int { movements.reduce(0) { $0 + $1.sets.filter(\.completed).count } }
    public var duration: TimeInterval { max(0, (endedAt ?? Date()).timeIntervalSince(startedAt)) }
}
public struct TrainingState: Codable, Equatable, Sendable {
    public var weightUnit: TrainingWeightUnit?
    public var exercises: [TrainingExercise]
    public var routines: [TrainingRoutine]
    public var workouts: [TrainingWorkout]
    public var active: TrainingWorkout?
    public var deletedIDs: [String: Date]
    public init(
        exercises: [TrainingExercise] = [], routines: [TrainingRoutine] = [], workouts: [TrainingWorkout] = [],
        active: TrainingWorkout? = nil, deletedIDs: [String: Date] = [:]
    ) {
        weightUnit = nil
        self.exercises = exercises
        self.routines = routines
        self.workouts = workouts
        self.active = active
        self.deletedIDs = deletedIDs
    }
}
public enum TrainingStorageError: Error, Equatable { case invalidTraining }

extension TrainingState {
    public func validated() throws -> TrainingState {
        func unique(_ ids: [String]) -> Bool { ids.allSatisfy { !$0.isEmpty } && Set(ids).count == ids.count }
        func validDate(_ date: Date) -> Bool {
            date.timeIntervalSince1970.isFinite && abs(date.timeIntervalSince1970) < 1e12
        }
        func exercise(_ e: TrainingExercise) -> Bool {
            !e.id.isEmpty && validDate(e.updatedAt) && !e.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && e.name.count <= 120
        }
        func movements(_ ms: [TrainingMovement]) -> Bool {
            unique(ms.map(\.id))
                && ms.allSatisfy { m in
                    exercise(m.exercise) && (0...3600).contains(m.restSeconds) && !m.sets.isEmpty
                        && unique(m.sets.map(\.id))
                        && m.sets.allSatisfy {
                            ($0.timerStartedAt.map(validDate) ?? true)
                                && ($0.timerElapsedSeconds.map { (0...86400).contains($0) } ?? true)
                                && $0.weightKg.isFinite && (0...10000).contains($0.weightKg)
                                && (0...10000).contains($0.reps) && (0...86400).contains($0.seconds)
                                && (!$0.completed || (m.exercise.mode == .timed ? $0.seconds > 0 : $0.reps > 0))
                        }
                }
        }
        guard unique(exercises.map(\.id) + routines.map(\.id) + workouts.map(\.id)), exercises.allSatisfy(exercise),
            routines.allSatisfy({
                validDate($0.updatedAt) && !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    && $0.name.count <= 120 && !$0.movements.isEmpty && movements($0.movements)
            }),
            workouts.allSatisfy({
                validDate($0.startedAt) && validDate($0.updatedAt) && !$0.name.isEmpty && $0.endedAt != nil
                    && validDate($0.endedAt!) && $0.endedAt! >= $0.startedAt && $0.completedSets > 0
                    && $0.movements.allSatisfy({ $0.sets.allSatisfy(\.completed) }) && movements($0.movements)
            })
        else { throw TrainingStorageError.invalidTraining }
        if let active {
            guard validDate(active.startedAt), validDate(active.updatedAt), active.restEndsAt.map(validDate) ?? true,
                active.endedAt == nil, !active.name.isEmpty, !workouts.contains(where: { $0.id == active.id }),
                movements(active.movements)
            else { throw TrainingStorageError.invalidTraining }
        }
        return self
    }
    /// Latest edits win by stable ID; deletion tombstones prevent stale restores resurrecting records.
    public func merging(_ incoming: TrainingState) throws -> TrainingState {
        _ = try incoming.validated()
        var next = self
        next.weightUnit = weightUnit ?? incoming.weightUnit
        next.deletedIDs.merge(incoming.deletedIDs) { max($0, $1) }
        func merge<T: Identifiable>(_ local: [T], _ remote: [T], date: (T) -> Date) -> [T] where T.ID == String {
            var values = Dictionary(uniqueKeysWithValues: local.map { ($0.id, $0) })
            for v in remote where values[v.id].map({ date(v) > date($0) }) ?? true { values[v.id] = v }
            return values.values.sorted { $0.id < $1.id }
        }
        // Filter tombstones explicitly after merging to retain newer edits.
        next.exercises = merge(exercises, incoming.exercises, date: \.updatedAt).filter { e in
            next.deletedIDs[e.id].map { e.updatedAt > $0 } ?? true
        }
        next.routines = merge(routines, incoming.routines, date: \.updatedAt).filter { e in
            next.deletedIDs[e.id].map { e.updatedAt > $0 } ?? true
        }
        next.workouts = merge(workouts, incoming.workouts, date: \.updatedAt).filter { e in
            next.deletedIDs[e.id].map { e.updatedAt > $0 } ?? true
        }
        if let draft = next.active, let saved = next.workouts.first(where: { $0.id == draft.id }) {
            if saved.updatedAt >= draft.updatedAt {
                next.active = nil
            } else {
                next.workouts.removeAll { $0.id == draft.id }
            }
        }
        // A current device's unfinished session wins; restore only when none exists.
        if next.active == nil, let draft = incoming.active, !next.workouts.contains(where: { $0.id == draft.id }),
            next.deletedIDs[draft.id] == nil
        {
            next.active = draft
        }
        return try next.validated()
    }
}
extension LedgerStore {
    public func training() -> TrainingState { snapshot().training }
    public func saveTraining(_ training: TrainingState) throws {
        var next = snapshot()
        next.training = try training.validated()
        try commit(next)
    }
}
