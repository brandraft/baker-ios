import XCTest
@testable import BakerCore

final class RoutingTests: XCTestCase {
    func testDevRouteParserProducesDirectRouterState() throws {
        let dashboard = try XCTUnwrap(DevRouteParser.parse(url: try XCTUnwrap(URL(string: "baker://dev/Dashboard?theme=dark"))))
        XCTAssertEqual(dashboard.appearance, .dark)
        XCTAssertEqual(DevRouteParser.rootDestination(for: dashboard), .app(AppRoute(branch: .today)))

        let previousDay = try XCTUnwrap(DevRouteParser.parse(url: try XCTUnwrap(URL(string: "baker://dev/Dashboard?state=selected-previous-day"))))
        XCTAssertEqual(previousDay.dataState, .selectedPreviousDay)
        XCTAssertEqual(DevRouteParser.rootDestination(for: previousDay), .app(AppRoute(branch: .today, path: [.calendar, .day("2026-10-13")])))

        let calendar = try XCTUnwrap(DevRouteParser.parse(url: try XCTUnwrap(URL(string: "baker://dev/Calendar?theme=light&state=populated"))))
        XCTAssertEqual(DevRouteParser.rootDestination(for: calendar), .app(AppRoute(branch: .calendar, path: [.calendar])))

        let legacyHistory = try XCTUnwrap(DevRouteParser.parse(url: try XCTUnwrap(URL(string: "baker://dev/History?theme=light&state=populated"))))
        XCTAssertEqual(DevRouteParser.rootDestination(for: legacyHistory), .app(AppRoute(branch: .calendar, path: [.calendar])))

        let scan = try XCTUnwrap(DevRouteParser.parse(url: try XCTUnwrap(URL(string: "baker://dev/ScanResult?state=populated"))))
        guard case .app(let scanRoute)? = DevRouteParser.rootDestination(for: scan),
              case .scanResult(let payload) = scanRoute.initialCover else {
            return XCTFail("Expected ScanResult to produce a direct BakerCover")
        }
        XCTAssertEqual(payload.imageURI, ScanDevFixtures.photoURI)

        let manual = try XCTUnwrap(DevRouteParser.parse(url: try XCTUnwrap(URL(string: "baker://dev/ManualEntry?state=populated"))))
        guard case .app(let manualRoute)? = DevRouteParser.rootDestination(for: manual),
              case .manualEntry(let manualPayload) = manualRoute.initialSheet else {
            return XCTFail("Expected ManualEntry to produce a direct BakerSheet")
        }
        XCTAssertEqual(manualPayload.prefill?.source, .manual)

        let unknown = try XCTUnwrap(URL(string: "baker://dev/Dashbord?theme=dark"))
        XCTAssertNil(DevRouteParser.parse(url: unknown))
    }

    func testMealDetailRoutesPopulateTheirTargetMealEvenWithoutState() throws {
        for (screen, expectedID) in [("MealDetail", "mock-1"), ("FoodMealDetail", "mock-2")] {
            let route = try XCTUnwrap(DevRouteParser.parse(url: try XCTUnwrap(URL(string: "baker://dev/\(screen)"))))
            XCTAssertEqual(DevRouteParser.rootDestination(for: route), .app(AppRoute(branch: .today, path: [.entryDetail(id: expectedID)])))
            let seed = SwiftUIDevFixtures.seed(for: route)
            let meal = TodaySurfaceComposer.mealForEntryDetail(expectedID, seed: seed, locallySavedMeals: [], deletedEntryIDs: [])
            XCTAssertNotNil(meal, "\(screen) must include \(expectedID) even with default empty state")
            XCTAssertFalse((seed.mealItemsByMealId[expectedID] ?? []).isEmpty)
        }
    }

    func testFoodSearchAndScanReviewDevStagesRouteDirectly() throws {
        for stage in FoodSearchStage.allCases {
            let route = try XCTUnwrap(DevRouteParser.parse(url: try XCTUnwrap(URL(string: "baker://dev/\(stage.rawValue)"))))
            XCTAssertEqual(
                DevRouteParser.rootDestination(for: route),
                .app(AppRoute(branch: .today, sheet: .manualEntry(ManualEntryPayload(foodStage: stage))))
            )
        }

        let change = try XCTUnwrap(DevRouteParser.parse(url: try XCTUnwrap(URL(string: "baker://dev/ScanChangeMatch?theme=dark"))))
        guard case .app(let route)? = DevRouteParser.rootDestination(for: change),
              case .scanResult(let payload) = route.initialCover else {
            return XCTFail("Expected ScanChangeMatch to open scanResult cover")
        }
        XCTAssertEqual(payload.devStage, .changeMatch)
    }

    @MainActor
    func testSettingsPagesRouteThroughRootPathAndBackStackPopsCleanly() {
        for legal in [SettingsPage.privacyPolicy, .terms] {
            let router = BakerRouter(path: [.profile, .settings])
            router.open(.privacy)
            router.open(legal)
            XCTAssertEqual(router.path.last, .settingsPage(legal))
            router.path.removeLast()
            XCTAssertEqual(router.path, [.profile, .settings, .settingsPage(.privacy)])
        }

        for page in [SettingsPage.licences, .privacyPolicy, .terms] {
            let router = BakerRouter(path: [.profile, .settings])
            router.open(.about)
            router.open(page)
            XCTAssertEqual(router.path, [.profile, .settings, .settingsPage(.about), .settingsPage(page)])
            router.path.removeLast()
            XCTAssertEqual(router.path.last, .settingsPage(.about))
        }

        for page in SettingsPage.allCases {
            XCTAssertTrue(DevRouteParser.isSupportedScreenName(page.rawValue), page.rawValue)
            XCTAssertEqual(
                DevRouteParser.rootDestination(for: DevRouteRequest(screenName: page.rawValue, appearance: .light, state: nil)),
                .app(AppRoute(branch: .today, path: [.profile, .settings, .settingsPage(page)]))
            )
        }
        XCTAssertEqual(
            DevRouteParser.rootDestination(for: DevRouteRequest(screenName: "SettingsDiagnostics", appearance: .light, state: nil)),
            .app(AppRoute(branch: .today, path: [.profile, .settings]))
        )
        XCTAssertEqual(
            DevRouteParser.rootDestination(for: DevRouteRequest(screenName: "MacroFactorReview", appearance: .light, state: nil)),
            .app(AppRoute(branch: .today, path: [.profile, .settings, .settingsPage(.backups)]))
        )
        XCTAssertFalse(DevRouteParser.isSupportedScreenName("YourPlates"))
        XCTAssertFalse(DevRouteParser.isSupportedScreenName("WorkoutPlates"))
    }

    func testOnlyANewEmptyMealStartsAtTheFoodSearch() {
        XCTAssertTrue(ManualEntryPayload().startsWithFoodSearch)
        XCTAssertFalse(ManualEntryPayload(editingMealId: "meal").startsWithFoodSearch)
        XCTAssertFalse(ScanDevFixtures.quickAddPrefill(dailyLogId: "d", date: "2026-06-27").startsWithFoodSearch)
    }

    @MainActor
    func testDevRouteAppliesAppearance() {
        let environment = BakerAppEnvironment()
        environment.apply(devRoute: DevRouteRequest(screenName: "Dashboard", appearance: .dark))
        XCTAssertEqual(environment.settings.theme, .dark)
        environment.apply(devRoute: DevRouteRequest(screenName: "Dashboard", appearance: .light))
        XCTAssertEqual(environment.settings.theme, .light)
    }

    func testPhotoAnalysisProviderFlagsCannotOverrideLivePreference() {
        XCTAssertEqual(PhotoAnalysisProvider.forEntry(preference: nil, appleAvailable: true), .apple)
        XCTAssertEqual(PhotoAnalysisProvider.forEntry(preference: nil, appleAvailable: false), .cloud)
        XCTAssertEqual(PhotoAnalysisProvider.forEntry(preference: .cloud, appleAvailable: true), .cloud)
        XCTAssertEqual(
            PhotoAnalysisProvider.forEntry(preference: .apple, appleAvailable: false, arguments: ["baker", "-cloudPhotoAnalysis"]),
            .apple
        )
        XCTAssertEqual(
            PhotoAnalysisProvider.forEntry(preference: .cloud, appleAvailable: true, arguments: ["baker", "-applePhotoAnalysis"]),
            .cloud
        )
        #if DEBUG || BAKER_INTERNAL_DEV_ROUTES
        let route = ["baker", "-devScreen", "FoodVagueList"]
        XCTAssertEqual(
            PhotoAnalysisProvider.forEntry(preference: .apple, appleAvailable: true, arguments: route + ["-cloudPhotoAnalysis"]),
            .cloud
        )
        XCTAssertEqual(
            PhotoAnalysisProvider.forEntry(preference: .cloud, appleAvailable: false, arguments: route + ["-applePhotoAnalysis"]),
            .apple
        )
        #endif
    }
}
