import BakerLedger
import Foundation

/// The rules behind the workout canvas, the one scrolling page a live workout is logged on: its tally,
/// superset links, drag reordering and the workout clock's edits. Kept here so they can be tested without UI.
public enum TrainingCanvas {
    /// The strip under the title: logged sets, all sets, and the logged weighted volume in the user's unit.
    public struct Tally: Equatable, Sendable {
        public let done: Int
        public let total: Int
        public let volume: Double
    }

    public static func tally(_ workout: TrainingWorkout, unit: TrainingWeightUnit) -> Tally {
        Tally(done: workout.completedSets, total: workout.movements.reduce(0) { $0 + $1.sets.count },
              volume: TrainingLogic.volume(workout, unit: unit))
    }

    /// The hub's Past workouts: the latest finished sessions, newest first.
    public static func recent(_ workouts: [TrainingWorkout], limit: Int = 3) -> [TrainingWorkout] {
        Array(workouts.filter { $0.endedAt != nil }.sorted { $0.startedAt > $1.startedAt }.prefix(limit))
    }

    // MARK: Supersets

    /// Links an exercise with the one above it. An exercise already in a superset brings its partners along.
    public static func linkingWithPrevious(_ movementID: String, in movements: [TrainingMovement]) -> [TrainingMovement]? {
        guard let index = movements.firstIndex(where: { $0.id == movementID }), index > 0 else { return nil }
        var list = movements
        let own = list[index].supersetID
        let group = list[index - 1].supersetID ?? own ?? UUID().uuidString
        list[index - 1].supersetID = group
        list[index].supersetID = group
        if let own {
            var next = index + 1
            while next < list.count, list[next].supersetID == own { list[next].supersetID = group; next += 1 }
        }
        return normalizedSupersets(list)
    }

    /// Takes an exercise out of its superset. A partner left alone is a plain exercise again, and a group
    /// cut in two keeps both halves that still pair up.
    public static func unlinking(_ movementID: String, in movements: [TrainingMovement]) -> [TrainingMovement]? {
        guard let index = movements.firstIndex(where: { $0.id == movementID }), movements[index].supersetID != nil else { return nil }
        var list = movements
        list[index].supersetID = nil
        return normalizedSupersets(list)
    }

    /// The reorder list's toggle: breaks the link between an exercise and the one above it. The exercises
    /// below it in the same superset stay linked to it.
    public static func unlinkingFromPrevious(_ movementID: String, in movements: [TrainingMovement]) -> [TrainingMovement]? {
        guard let index = movements.firstIndex(where: { $0.id == movementID }), index > 0,
              let group = movements[index].supersetID, movements[index - 1].supersetID == group else { return nil }
        var list = movements
        let fresh = UUID().uuidString
        var next = index
        while next < list.count, list[next].supersetID == group { list[next].supersetID = fresh; next += 1 }
        return normalizedSupersets(list)
    }

    /// A superset is a run of neighbouring exercises with one group id. After a move or an unlink, a group
    /// split into two runs gives the later run its own id, and a run of one exercise is unlinked.
    public static func normalizedSupersets(_ movements: [TrainingMovement]) -> [TrainingMovement] {
        var list = movements
        var seen = Set<String>()
        var index = 0
        while index < list.count {
            guard let group = list[index].supersetID else { index += 1; continue }
            var end = index
            while end + 1 < list.count, list[end + 1].supersetID == group { end += 1 }
            if end == index {
                list[index].supersetID = nil
            } else if !seen.insert(group).inserted {
                let fresh = UUID().uuidString
                for i in index...end { list[i].supersetID = fresh }
            }
            index = end + 1
        }
        return list
    }

    /// The list's drag move: the rows at `source` land before the row at `destination` in the old order,
    /// as `List.onMove` reports it. Supersets are normalized afterwards.
    public static func moving(_ movements: [TrainingMovement], from source: IndexSet, to destination: Int) -> [TrainingMovement] {
        let moved = source.filter(movements.indices.contains).map { movements[$0] }
        guard !moved.isEmpty else { return movements }
        var rest = movements
        for index in source.sorted(by: >) where rest.indices.contains(index) { rest.remove(at: index) }
        let insertion = min(max(0, destination - source.filter { $0 < destination }.count), rest.count)
        rest.insert(contentsOf: moved, at: insertion)
        return normalizedSupersets(rest)
    }

    // MARK: Workout clock

    /// The longest workout the clock can be set to: one day.
    public static let maximumMinutes = 24 * 60

    /// Whole minutes between the start and `end`, never negative.
    public static func elapsedMinutes(from start: Date, to end: Date) -> Int {
        max(0, Int(end.timeIntervalSince(start) / 60))
    }

    /// The start that gives `minutes` of workout ending at `end`. The sets keep their values; only the
    /// start moves, and the clock runs from 1 minute to one day.
    public static func start(forMinutes minutes: Int, endingAt end: Date) -> Date {
        end.addingTimeInterval(-Double(min(max(1, minutes), maximumMinutes)) * 60)
    }

    /// Finish's duration edit: the end moves first and never passes `latest` (now); past it, the start reaches
    /// back instead, so every length from 1 minute to a day can be set.
    public static func span(start: Date, minutes: Int, latest: Date) -> (start: Date, end: Date) {
        let length = Double(min(max(1, minutes), maximumMinutes)) * 60
        let end = min(latest, start.addingTimeInterval(length))
        return (end.addingTimeInterval(-length), end)
    }

    /// A start picked by the user: never after `end` (now, for a live workout), never more than a day before it.
    public static func clampedStart(_ start: Date, endingAt end: Date) -> Date {
        min(max(start, end.addingTimeInterval(-Double(maximumMinutes) * 60)), end)
    }
}
