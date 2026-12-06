import BakerLedger
import XCTest
@testable import BakerCore

final class TrainingNavigationTests: XCTestCase {
    @MainActor func testTodayDockAlwaysOpensTheHub() {
        let router = BakerRouter()
        router.openTraining(card: nil, isToday: true)
        XCTAssertEqual(router.path, [.training(.hub)])
        XCTAssertFalse(router.seatedTrainingHub)
        router.popToRoot()
        let now = Date()
        var workout = TrainingWorkout(name: "Upper A", startedAt: now, movements: [])
        router.openTraining(card: TodayLiftCard(workout: workout, now: now), isToday: true)
        XCTAssertEqual(router.path, [.training(.hub)])
        router.popToRoot()
        workout.endedAt = now
        router.openTraining(card: TodayLiftCard(workout: workout, now: now), isToday: true)
        XCTAssertEqual(router.path, [.training(.hub)])
    }

    @MainActor func testPastDayDockSeatsItsWorkoutAboveHub() {
        let now = Date()
        var workout = TrainingWorkout(name: "Upper A", startedAt: now, movements: [])
        let router = BakerRouter(path: [.day("2026-10-14")])
        router.openTraining(card: TodayLiftCard(workout: workout, now: now), isToday: false)
        XCTAssertEqual(router.path, [.day("2026-10-14"), .training(.hub), .training(.active)])
        XCTAssertTrue(router.seatedTrainingHub)
        router.path = [.day("2026-10-14")]
        workout.endedAt = now
        router.openTraining(card: TodayLiftCard(workout: workout, now: now), isToday: false)
        XCTAssertEqual(router.path, [.day("2026-10-14"), .training(.hub), .training(.saved(workout.id))])
        router.path = [.day("2026-10-14")]
        router.openTraining(card: nil, isToday: false)
        XCTAssertEqual(router.path, [.day("2026-10-14"), .training(.hub)])
    }

    @MainActor func testTrayStartAndAllSetsHomeKeepTheOriginatingDay() {
        let router = BakerRouter(path: [.day("2026-10-14")])
        router.openTraining(fromToday: .active)
        XCTAssertEqual(router.path, [.day("2026-10-14"), .training(.hub), .training(.active)])
        router.returnToTrainingHub()
        XCTAssertEqual(router.path, [.day("2026-10-14"), .training(.hub)])
        router.push(.training(.routine("a")))
        router.push(.training(.active))
        router.returnToTrainingHub()
        XCTAssertEqual(router.path, [.day("2026-10-14"), .training(.hub)])
    }

    @MainActor func testSeatedHubStaysReadyDuringBackAndResetsAfterLeavingTraining() {
        let router = BakerRouter()
        router.openTraining(fromToday: .active)
        XCTAssertTrue(router.seatedTrainingHub)
        router.path.removeLast()
        XCTAssertTrue(router.seatedTrainingHub)
        router.path.removeLast()
        XCTAssertFalse(router.seatedTrainingHub)
        router.openTraining(card: nil, isToday: true)
        XCTAssertFalse(router.seatedTrainingHub)
    }

    @MainActor func testDeletingDisplayedRoutinePreservesEarlierPages() {
        let router = BakerRouter(path: [.day("2026-10-14"), .training(.hub), .training(.routine("a")), .training(.active)])
        router.removeMissingRoutine(from: ["a"])
        XCTAssertEqual(router.path.last, .training(.active))
        router.removeMissingRoutine(from: [])
        XCTAssertEqual(router.path, [.day("2026-10-14"), .training(.hub)])
    }
}
