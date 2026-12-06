import Foundation
import XCTest
import BakerLedger
import BakerNutrition
@testable import BakerCore

/// FE-Entry: D1 (Skip to Ready as a pure logger), D8 (Pace Floor) and Welcome's moving mark.
final class EntryStateTests: XCTestCase {
    private var directory: URL!
    private let now = BakerTimestamp.date(from: "2026-12-03T09:30:00.000Z")!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("baker-entry-tests/\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func profile() -> Profile {
        Profile(id: "ignored", name: "Sara", gender: .female, birthYear: 1994, heightCm: 163, weightKg: 61,
                activityLevel: .moderate, goal: .maintain, calorieGoal: 1900, proteinGoal: 110, carbsGoal: 210,
                fatGoal: 63, onboardingComplete: true, theme: .dark)
    }

    // MARK: D1

    @MainActor
    func testSkipSavesNoProfileAndRelaunchStaysOnToday() async throws {
        let ledger = LocalLedger(directory: directory)
        let service = LocalLedgerProfileService(ledger: ledger, now: { [now] in now })
        let environment = BakerAppEnvironment()
        environment.completeBootstrap(profile: nil)
        XCTAssertEqual(environment.rootDestination, .welcome)
        environment.setOnboardingWeightKg(74.5)

        try await environment.skipOnboarding(profileService: service)

        XCTAssertEqual(environment.rootDestination, .app(AppRoute(branch: .today)))
        XCTAssertNil(environment.profile)
        XCTAssertEqual(environment.onboardingDraft, OnboardingDraft(), "Skip discards the prefilled draft")
        let stored = try await ledger.open()
        let storedProfile = await stored.profile()
        XCTAssertNil(storedProfile, "no zeroed profile, so no 0 kg weigh-in")
        let skippedPreference = await stored.preference(OnboardingSkip.preferenceKey)
        XCTAssertEqual(skippedPreference, OnboardingSkip.skipped)

        // Relaunch: a fresh environment over the same diary routes to Today, never back to setup.
        let relaunched = BakerAppEnvironment()
        await relaunched.bootstrap(settingsStore: MemorySettings(), profileLoader: LocalLedgerProfileService(ledger: LocalLedger(directory: directory)))
        XCTAssertEqual(relaunched.rootDestination, .app(AppRoute(branch: .today)))
        XCTAssertNil(relaunched.profile)
        XCTAssertFalse(relaunched.profile.hasReferenceTarget)

        // A fresh diary still opens Welcome.
        let fresh = BakerAppEnvironment()
        await fresh.bootstrap(settingsStore: MemorySettings(),
                              profileLoader: LocalLedgerProfileService(ledger: LocalLedger(directory: directory.appendingPathComponent("fresh"))))
        XCTAssertEqual(fresh.rootDestination, .welcome)
    }

    @MainActor
    func testSkipWithoutAServiceOutsideDevRoutesFails() async {
        let environment = BakerAppEnvironment(rootDestination: .welcome)
        do {
            try await environment.skipOnboarding()
            XCTFail("skipping needs the diary")
        } catch {
            XCTAssertEqual(error as? OnboardingCompletionError, .missingProfileService)
        }
        XCTAssertEqual(environment.rootDestination, .welcome)
    }

    func testSkippedPreferenceRoundTripsThroughABackup() async throws {
        let ledger = LocalLedger(directory: directory)
        try await LocalLedgerProfileService(ledger: ledger).markOnboardingSkipped()
        let backups = LocalLedgerBackupService(ledger: ledger, exportDirectory: directory.appendingPathComponent("exports"), now: { [now] in now })
        let url = try await backups.exportBackup()

        let otherDevice = LocalLedger(directory: directory.appendingPathComponent("other-device", isDirectory: true))
        _ = try await LocalLedgerBackupService(ledger: otherDevice).importBackup(from: url)
        let restored = LocalLedgerProfileService(ledger: otherDevice)
        let skipped = try await restored.onboardingSkipped()
        XCTAssertTrue(skipped)
        let restoredProfile = try await restored.storedProfile()
        XCTAssertNil(restoredProfile)
    }

    func testRestoreAfterSkipAdoptsTheBackupProfile() async throws {
        // The backup from the old phone carries a finished profile.
        let oldPhone = LocalLedger(directory: directory.appendingPathComponent("old-phone", isDirectory: true))
        _ = try await LocalLedgerProfileService(ledger: oldPhone, now: { [now] in now }).saveProfile(profile())
        let url = try await LocalLedgerBackupService(ledger: oldPhone, exportDirectory: directory.appendingPathComponent("exports"), now: { [now] in now })
            .exportBackup()

        // The new phone skipped setup, then restores through Settings › Backups.
        let newPhone = LocalLedger(directory: directory.appendingPathComponent("new-phone", isDirectory: true))
        let service = LocalLedgerProfileService(ledger: newPhone)
        try await service.markOnboardingSkipped()
        let summary = try await LocalLedgerBackupService(ledger: newPhone).importBackup(from: url)

        XCTAssertTrue(summary.profileUpdated)
        let adopted = try await service.fetchProfile()
        XCTAssertEqual(adopted.name, "Sara")
        XCTAssertEqual(adopted.calorieGoal, 1900)
        XCTAssertTrue(Optional(adopted).hasReferenceTarget)
    }

    func testEveryReaderSeesNoTargetWithoutAProfileOrGoal() {
        let none: Profile? = nil
        XCTAssertFalse(none.hasReferenceTarget, "skipped: no profile")
        var goalless = profile()
        goalless.calorieGoal = 0
        XCTAssertFalse(goalless.hasReferenceTarget, "no goal")
        var unfinished = profile()
        unfinished.onboardingComplete = false
        XCTAssertFalse(unfinished.hasReferenceTarget, "setup not finished")
        XCTAssertFalse(Profile.withoutReference.hasReferenceTarget, "a skipped diary's days compose with no target")
        XCTAssertTrue(profile().hasReferenceTarget)
        XCTAssertTrue(Optional(profile()).hasReferenceTarget)
    }

    /// D1 reader: the dashboard summary treats a profile with no reference target as no goal,
    /// even when a stale goal is still on it, so nothing reads as remaining or over.
    func testDashboardSummaryHasNoGoalWithoutAReferenceTarget() {
        let log = DailyLog(id: "d", userId: "u", date: "2026-12-01", totals: NutritionTotals(calories: 2400, protein: 0, carbs: 0, fat: 0), scanCount: 0)
        var unfinished = profile()
        unfinished.onboardingComplete = false
        for reader in [Profile.withoutReference, unfinished] {
            let summary = DashboardSummary(profile: reader, todayLog: log, meals: [])
            XCTAssertEqual(summary.calorieGoal, 0)
            XCTAssertEqual(summary.remainingCalories, 0)
            XCTAssertEqual(summary.calorieProgress, 0)
        }
        XCTAssertEqual(DashboardSummary(profile: profile(), todayLog: log, meals: []).calorieGoal, 1900)
    }

    /// A skipped diary's in-memory profile never reaches the ledger, with or without a weigh-in
    /// on it (r2 must-fix 1): the save throws and stores nothing.
    func testSavingTheSkippedDiarysProfileThrowsAndStoresNothing() async throws {
        let ledger = LocalLedger(directory: directory)
        let service = LocalLedgerProfileService(ledger: ledger, now: { [now] in now })
        try await service.markOnboardingSkipped()
        // The weigh-in sheet's own path: it writes the entry only, so `weightKg` stays 0.
        let weighed = WeighInPreview.saving(74.5, on: "2026-12-03", to: .withoutReference, at: now)
        XCTAssertEqual(weighed.weightKg, 0)

        for candidate in [Profile.withoutReference, weighed] {
            do {
                _ = try await service.saveProfile(candidate)
                XCTFail("a profile without a reference must not save")
            } catch LocalLedgerError.invalidProfile {
            }
        }

        let stored = try await ledger.open()
        let storedProfile = await stored.profile()
        XCTAssertNil(storedProfile, "no half profile, no lone weigh-in")
        let skipped = try await service.onboardingSkipped()
        XCTAssertTrue(skipped, "the diary stays skipped")
    }

    /// r3 must-fix: Log weight's Save on a skipped diary opens setup with the typed weight, read
    /// from the newest entry, not from `weightKg` (0) or the draft's default.
    @MainActor
    func testAWeighInOnASkippedDiaryCarriesItsWeightIntoSetup() {
        var weighed = WeighInPreview.saving(71.0, on: "2026-12-02", to: .withoutReference, at: now)
        weighed = WeighInPreview.saving(68.4, on: "2026-12-01", to: weighed, at: now.addingTimeInterval(60))
        XCTAssertNil(Profile.withoutReference.newestWeighInKg)
        XCTAssertEqual(WeighInPreview.prefill(on: "2026-12-03", profile: .withoutReference), OnboardingDraft.defaultWeightKg,
                       "the sheet opens on a weight, not 0 kg")
        XCTAssertEqual(weighed.newestWeighInKg, 68.4, "the newest written, not the latest day")

        let environment = BakerAppEnvironment(rootDestination: .app(AppRoute(branch: .today)))
        environment.beginReferenceSetup(from: .profile)
        if let kg = weighed.newestWeighInKg { environment.setOnboardingWeightKg(kg) }
        XCTAssertEqual(environment.onboardingDraft.weightKg, 68.4)
        XCTAssertNotEqual(environment.onboardingDraft.weightKg, OnboardingDraft.defaultWeightKg)
    }

    /// The `BodyFromApp` proof route opens About you as setup from Profile; other routes don't.
    @MainActor
    func testTheSetupFromAppRouteMarksWhereBackReturns() {
        let environment = BakerAppEnvironment()
        environment.apply(devRoute: DevRouteRequest(screenName: "BodyFromApp", appearance: .light, dataState: .populated))
        XCTAssertEqual(environment.rootDestination, .onboarding(.gender))
        XCTAssertEqual(environment.referenceSetupReturn, AppRoute(branch: .profile))
        environment.apply(devRoute: DevRouteRequest(screenName: "Body", appearance: .light, dataState: .populated))
        XCTAssertNil(environment.referenceSetupReturn)
    }

    @MainActor
    func testReferenceSetupFromTheAppStartsBlankOnAboutYou() {
        let environment = BakerAppEnvironment(rootDestination: .app(AppRoute(branch: .profile)))
        environment.setOnboardingWeightKg(80)
        environment.beginReferenceSetup()
        XCTAssertEqual(environment.rootDestination, .onboarding(.gender))
        XCTAssertEqual(environment.onboardingDraft, OnboardingDraft())
    }

    // MARK: D8

    /// 45 kg, 150 cm, 20, sedentary: maintenance 1,352, so the default −500 is held at 1,200.
    private func heldInput() -> CalorieInput {
        CalorieInput(gender: .female, birthYear: 2006, heightCm: 150, weightKg: 45, activityLevel: .sedentary, goal: .lose)
    }

    /// The `GoalValidationNoPace` route's body: maintenance 1,157 sits below the floor, so Floor
    /// offers only Change pace.
    func testNoPaceClearsTheFloorWhenMaintenanceSitsBelowIt() throws {
        let input = CalorieInput(gender: .female, birthYear: 2006, heightCm: 140, weightKg: 35, activityLevel: .sedentary, goal: .lose)
        XCTAssertLessThan(NutritionGoalCalculator.maintenanceTDEE(input: input, currentYear: 2026), EnergyGoalTerms.minimumGoal)
        XCTAssertTrue(PaceFloor.holds(input, currentYear: 2026))
        XCTAssertNil(PaceFloor.keep(for: input, currentYear: 2026))
        let route = DevRouteParser.rootDestination(for: DevRouteRequest(screenName: "GoalValidationNoPace", appearance: .light, dataState: .populated))
        XCTAssertEqual(route, .onboarding(.goalValidation))
    }

    func testFloorKeepsTheFastestPaceWhoseOwnTargetClearsTheFloor() throws {
        let input = heldInput()
        XCTAssertTrue(PaceFloor.holds(input, currentYear: 2026))
        let keep = try XCTUnwrap(PaceFloor.keep(for: input, currentYear: 2026))
        XCTAssertEqual(keep.paceKg, 0.15, accuracy: 0.0001)
        XCTAssertEqual(keep.target, 1202)
        // The kept pace is not held, and one step faster would be.
        var kept = input
        kept.weeklyChangeOverride = -keep.paceKg
        XCTAssertFalse(PaceFloor.holds(kept, currentYear: 2026))
        XCTAssertEqual(NutritionGoalCalculator.terms(input: kept, currentYear: 2026).target, keep.target)
        var faster = input
        faster.weeklyChangeOverride = -(keep.paceKg + OnboardingPresentation.paceStepKg)
        XCTAssertTrue(PaceFloor.holds(faster, currentYear: 2026))
        // A body the floor doesn't hold never sees Floor.
        XCTAssertFalse(PaceFloor.holds(CalorieInput(gender: .male, birthYear: 1994, heightCm: 175, weightKg: 74.5,
                                                    activityLevel: .moderate, goal: .lose), currentYear: 2026))
    }

    func testNoFeasiblePaceWhenMaintenanceIsAtTheFloor() {
        // Maintenance 894, below the floor: even 0.1 kg a week breaks it, so Floor offers only Change pace.
        let input = CalorieInput(gender: .female, birthYear: 1950, heightCm: 145, weightKg: 38, activityLevel: .sedentary, goal: .lose)
        XCTAssertLessThanOrEqual(NutritionGoalCalculator.terms(input: input, currentYear: 2026).maintenance, EnergyGoalTerms.minimumGoal)
        XCTAssertTrue(PaceFloor.holds(input, currentYear: 2026))
        XCTAssertNil(PaceFloor.keep(for: input, currentYear: 2026))
        var keep = input
        keep.goal = .maintain
        XCTAssertNil(PaceFloor.keep(for: keep, currentYear: 2026), "Keep has no slower step")
    }

    @MainActor
    func testKeepStoresThePaceWithTheTargetItCalculatesAndAHeldDraftNeverSaves() async throws {
        let environment = BakerAppEnvironment(rootDestination: .onboarding(.goalValidation))
        environment.selectOnboardingGender(.female)
        environment.setOnboardingBirthYear(2006)
        environment.setOnboardingHeightCm(150)
        environment.setOnboardingWeightKg(45)
        environment.selectOnboardingActivityLevel(.sedentary)
        environment.selectOnboardingGoal(.lose)
        do {
            try await environment.completeOnboarding(allowLocalCompletion: true)
            XCTFail("a pace is never stored with a clamped target")
        } catch {
            XCTAssertEqual(error as? OnboardingCompletionError, .heldAtFloor)
        }
        XCTAssertNil(environment.profile)

        let keep = try XCTUnwrap(environment.onboardingDraft.calorieInput.flatMap { PaceFloor.keep(for: $0) })
        environment.setOnboardingPace(keep.paceKg)
        try await environment.completeOnboarding(allowLocalCompletion: true)
        let saved = try XCTUnwrap(environment.profile)
        XCTAssertEqual(try XCTUnwrap(saved.weeklyWeightChangeKg), -keep.paceKg, accuracy: 0.0001)
        XCTAssertEqual(saved.calorieGoal, keep.target)
        XCTAssertEqual(saved.calorieGoal, NutritionGoalCalculator.calculate(input: CalorieInput(profile: saved)).calorieGoal)
        XCTAssertGreaterThanOrEqual(saved.calorieGoal, EnergyGoalTerms.minimumGoal)
    }

    // MARK: Welcome's mark

    private func seats(_ tiles: [BakerMarkTile]) -> [BakerMarkTile.Seat: CGRect] {
        Dictionary(uniqueKeysWithValues: tiles.map { ($0.seat, $0.rect) })
    }

    private func assertCanonical(_ rects: [CGRect], file: StaticString = #filePath, line: UInt = #line) {
        let expected = BakerFramedGeometry.canonical.map(\.rect)
        XCTAssertEqual(rects.count, 3, file: file, line: line)
        for (rect, target) in zip(rects, expected) {
            XCTAssertEqual(rect.minX, target.minX, accuracy: 0.01, file: file, line: line)
            XCTAssertEqual(rect.minY, target.minY, accuracy: 0.01, file: file, line: line)
            XCTAssertEqual(rect.width, target.width, accuracy: 0.01, file: file, line: line)
            XCTAssertEqual(rect.height, target.height, accuracy: 0.01, file: file, line: line)
        }
    }

    func testEntranceSplitsOneSquareIntoTheCanonicalTiles() {
        let first = BakerWelcomeMotion.entrance(at: 0.05)
        XCTAssertEqual(first.tiles.count, 1)
        XCTAssertEqual(first.tiles[0].rect, CGRect(x: 0, y: 0, width: 100, height: 100))
        XCTAssertEqual(first.wordmark, 0)
        XCTAssertEqual(first.button, 0)
        XCTAssertEqual(BakerWelcomeMotion.entrance(at: BakerMotion.welcomeFirstCut).tiles.count, 1, "nothing cuts before 0.16 s")
        XCTAssertEqual(BakerWelcomeMotion.entrance(at: 0.30).tiles.count, 2)
        let settled = BakerWelcomeMotion.entrance(at: BakerMotion.welcomeSubdivision)
        let byseat = seats(settled.tiles)
        assertCanonical([byseat[.left], byseat[.topRight], byseat[.bottomRight]].compactMap { $0 })
        XCTAssertEqual(settled.wordmark, 1)
        XCTAssertEqual(settled.button, 1)
    }

    func testDescentEndsOnTheNextGenerationWithAConstantSeam() {
        let start = BakerWelcomeMotion.descent(at: 0)
        XCTAssertTrue(start.contains { $0.seat == .bottomRight && abs($0.rect.width - 36.4) < 0.01 && abs($0.rect.minX - 63.6) < 0.01 })
        // At the end the child fills the frame, split into the canonical seats. Its tiles carry the
        // pigments of the bottom-right, left and top-right seats, which are generation + 1's seats.
        let end = BakerWelcomeMotion.descent(at: BakerMotion.fractalDescent)
        XCTAssertEqual(end.map(\.seat), [.bottomRight, .left, .topRight])
        assertCanonical(end.map(\.rect))
        // Mid-descent the paper seam between the child's tiles stays 3.6 units.
        let mid = BakerWelcomeMotion.descent(at: BakerMotion.fractalDescent * 0.7)
        if let left = mid.first(where: { $0.seat == .bottomRight }), let right = mid.first(where: { $0.seat == .left && $0.rect.minX > left.rect.minX }) {
            XCTAssertEqual(right.rect.minX - left.rect.maxX, 3.6, accuracy: 0.01)
        } else {
            XCTFail("the child and its first cut are both drawn mid-descent")
        }
    }
}

private actor MemorySettings: AppSettingsStore {
    private var settings = AppSettings()
    func load() async throws -> AppSettings { settings }
    func save(_ settings: AppSettings) async throws { self.settings = settings }
}
