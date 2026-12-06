import Foundation
import XCTest
@testable import BakerLedger

final class MacroFactorBudgetTests: XCTestCase {
    private func cpuTime() throws -> Duration {
        var time = timespec()
        guard clock_gettime(CLOCK_PROCESS_CPUTIME_ID, &time) == 0 else { throw POSIXError(.EINVAL) }
        return .seconds(time.tv_sec) + .nanoseconds(time.tv_nsec)
    }

    private struct Timing {
        let cpu: Duration
        let wall: Duration
    }

    private func timed<T>(_ operation: () async throws -> T) async throws -> (T, Timing) {
        let start = ContinuousClock.now
        let cpu = try cpuTime()
        let result = try await operation()
        let time = Timing(cpu: try cpuTime() - cpu, wall: start.duration(to: .now))
        return (result, time)
    }

    private func saveDuringFill(_ meal: LedgerMeal, in store: isolated LedgerStore) throws {
        // Check at the point the save actually gets the actor, with no suspension before commit.
        XCTAssertTrue(store.hasPendingMealEncodings)
        try store.save(meal)
    }

    private func inputs() throws -> (seed: MacroFactorPlan, incoming: Data) {
        let fixture = try XCTUnwrap(Bundle.module.url(forResource: "food-log", withExtension: "csv", subdirectory: "Fixtures/MacroFactor"))
        let text = try String(contentsOf: fixture, encoding: .utf8)
        let header = String(try XCTUnwrap(text.split(separator: "\n").first)) + "\n"
        let nutrients = (1...51).map { String(Double($0) * 0.137) }.joined(separator: ",")
        var initial = header, incoming = header
        let utc = TimeZone(secondsFromGMT: 0)!
        for day in 0..<1096 {
            let date = LedgerDay.string(for: Date(timeIntervalSince1970: Double(18_000 + day) * 86400), timeZone: utc)
            for index in 0..<14 {
                let slot = day == 381 && index >= 10 ? "21:00" : ["08:00","12:00","18:00"][index % 3]
                let row = "\(date),\(slot),Food \(index),piece,1.375,53.71,127.25,2.73,18.27,5.33,\(nutrients)\n"
                let n = day * 14 + index
                if n < 5344 { initial += row }
                else { incoming += row }
            }
        }
        let seed = MacroFactorPlan(try MacroFactorFoodLog.parse(Data(initial.utf8)), document: .empty, zone: utc)
        return (seed, Data(incoming.utf8))
    }

    private func restoreHistoricalTotals(in store: isolated LedgerStore, seed: MacroFactorPlan) throws {
        // Every synthetic row has the same source nutrient amounts. The earlier importer
        // stored all their digits. Keep the original 26.9 MB workload for saves and opens.
        let original = try XCTUnwrap(seed.parsed.rows.first?.nutrients)
        var document = store.snapshot()
        for meal in document.meals.indices {
            for item in document.meals[meal].items.indices {
                document.meals[meal].items[item].nutrients = original
            }
        }
        try store.commit(document)
    }

    private func trainingHistory() -> TrainingState {
        let start = Date(timeIntervalSince1970: 1_560_000_000)
        let names = ["Squat", "Bench press", "Row", "Overhead press", "Deadlift", "Curl"]
        let exercises = names.enumerated().map { index, name in
            TrainingExercise(id: "exercise-\(index)", name: name, category: "Strength", equipment: "Barbell",
                             mode: .weighted, updatedAt: start)
        }
        let workouts = (0..<470).map { index in
            let day = start.addingTimeInterval(Double(index) * 7 / 3 * 86400)
            let movements = exercises.enumerated().map { position, exercise in
                TrainingMovement(exercise: exercise, sets: (0..<4).map { set in
                    TrainingSet(weightKg: Double(20 + position * 5 + set), reps: 8, completed: true)
                })
            }
            let end = day.addingTimeInterval(3600)
            return TrainingWorkout(name: "Strength", startedAt: day, endedAt: end, updatedAt: end, movements: movements)
        }
        let active = TrainingWorkout(name: "Strength", movements: [TrainingMovement(exercise: exercises[0])])
        return TrainingState(exercises: exercises, workouts: workouts, active: active)
    }

    func testThreeYearDiaryBudgets() async throws {
        let (seed, input) = try inputs()
        let utc = TimeZone(secondsFromGMT: 0)!
        let history = trainingHistory()
        var samples = [String: [Timing]]()
        for run in 1...5 {
            let directory = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: directory) }
            let url = directory.appendingPathComponent("ledger.json")
            let store = try LedgerStore(directory: directory)
            try await store.saveTraining(history)
            try await store.importMacroFactor(seed)
            let (rows, batch) = try await timed {
                let parsed = try MacroFactorFoodLog.parse(input)
                let plan = MacroFactorPlan(parsed, document: await store.snapshot(), zone: utc)
                try await store.importMacroFactor(plan)
                return parsed.rows.count
            }
            XCTAssertEqual(rows, 10_000)
            let document = await store.snapshot()
            XCTAssertEqual(document.training.workouts.count, 470)
            XCTAssertEqual(document.training.workouts.reduce(0) { $0 + $1.completedSets }, 11_280)
            let trainingBytes = try LedgerCoding.encoder().encode(document.training).count
            let items = document.meals.reduce(0) { $0 + $1.items.count }
            XCTAssertEqual(items, 15_344)
            try await restoreHistoricalTotals(in: store, seed: seed)
            let size = try XCTUnwrap(LedgerFileStamp.at(url)).size
            XCTAssertGreaterThanOrEqual(size, 26_900_000)
            print("MF run=\(run) items=\(items) bytes=\(size) trainingBytes=\(trainingBytes)")

            // Both fresh stores open the identical pre-save diary.
            let copy = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: copy) }
            try FileManager.default.linkItem(at: url, to: copy.appendingPathComponent("ledger.json"))
            let earlyCopy = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: earlyCopy) }
            try FileManager.default.linkItem(at: url, to: earlyCopy.appendingPathComponent("ledger.json"))

            let meal = sampleMeal(id: "bench-\(run)", day: "2035-01-01")
            let (_, save) = try await timed { try await store.save(meal) }
            var training = history
            training.active?.movements[0].sets[0].completed = true
            let (_, setSave) = try await timed { try await store.saveTraining(training) }

            let (reopened, cold) = try await timed { try LedgerStore(directory: copy) }
            let deadline = ContinuousClock.now + .seconds(60)
            while await reopened.hasPendingMealEncodings {
                guard ContinuousClock.now < deadline else { return XCTFail("Cache fill did not finish after open") }
                try await Task.sleep(for: .milliseconds(10))
            }
            let (_, filled) = try await timed { try await reopened.save(meal) }

            let partial = try LedgerStore(directory: earlyCopy, scheduleCacheFill: false)
            // Hold the worker at its first yield to time the same partial cache in every trial.
            let more = await partial.warmNextMealBatch()
            XCTAssertTrue(more)
            let (_, filling) = try await timed { try await self.saveDuringFill(meal, in: partial) }
            for (stage, time) in [("import", batch), ("meal", save), ("training", setSave),
                                  ("first-filled", filled), ("first-filling", filling), ("open", cold)] {
                samples[stage, default: []].append(time)
                print("MF sample \(run) \(stage) cpu=\(time.cpu) wall=\(time.wall)")
            }
        }

        #if !DEBUG
        print("MF optimized CPU budget assertions enabled")
        #endif
        for stage in ["import", "meal", "training", "first-filled", "first-filling", "open"] {
            let times = try XCTUnwrap(samples[stage])
            XCTAssertEqual(times.count, 5)
            let cpu = times.map(\.cpu).sorted()[2]
            let wall = times.map(\.wall).sorted()[2]
            print("MF median \(stage) cpu=\(cpu) wall=\(wall)")
            #if !DEBUG
            switch stage {
            case "import": XCTAssertLessThan(cpu, .seconds(2))
            case "open": XCTAssertLessThanOrEqual(cpu, .seconds(2))
            case "first-filling": break
            default: XCTAssertLessThanOrEqual(cpu, .milliseconds(150), stage)
            }
            #endif
        }
    }
}
