import XCTest
@testable import BakerCore

final class AppEnvironmentBootstrapTests: XCTestCase {
    @MainActor
    func testRetryWelcomeClearsStaleBootstrapFailure() {
        let environment = BakerAppEnvironment(rootDestination: .welcome, bootstrapPhase: .failed(.profileLoadFailed), lastBootstrapFailure: .profileLoadFailed)
        environment.showWelcome()
        XCTAssertNil(environment.lastBootstrapFailure)
        XCTAssertEqual(environment.bootstrapPhase, .ready)
        XCTAssertEqual(environment.rootDestination, .welcome)
    }

    @MainActor
    func testBootstrapRoutesMissingProfileToWelcomeAndLoadsSettings() async {
        let settings = AppSettings(theme: .dark)
        let environment = BakerAppEnvironment()
        let settingsStore = InMemoryAppSettingsStore(settings: settings)
        let profileLoader = MockProfileLoader(bootstrapProfile: nil)
        environment.onboardingDraft = OnboardingDraft(gender: .male, heightCm: 180)

        await environment.bootstrap(settingsStore: settingsStore, profileLoader: profileLoader)

        XCTAssertEqual(environment.rootDestination, .welcome)
        XCTAssertEqual(environment.bootstrapPhase, .ready)
        XCTAssertNil(environment.lastBootstrapFailure)
        XCTAssertEqual(environment.settings, settings)
        XCTAssertNil(environment.profile)
        XCTAssertEqual(environment.onboardingDraft, OnboardingDraft())
    }

    @MainActor
    func testBootstrapRoutesSkippedDiaryToTodayWithoutAProfile() async {
        let environment = BakerAppEnvironment()

        await environment.bootstrap(
            settingsStore: InMemoryAppSettingsStore(),
            profileLoader: MockProfileLoader(bootstrapProfile: nil, skipped: true)
        )

        XCTAssertEqual(environment.rootDestination, .app(AppRoute(branch: .today)))
        XCTAssertEqual(environment.bootstrapPhase, .ready)
        XCTAssertNil(environment.profile)
        XCTAssertNil(environment.referenceSetupReturn)
    }

    @MainActor
    func testReferenceSetupFromTheAppReturnsWhereItStarted() async {
        let environment = BakerAppEnvironment()
        await environment.bootstrap(
            settingsStore: InMemoryAppSettingsStore(),
            profileLoader: MockProfileLoader(bootstrapProfile: nil, skipped: true)
        )
        environment.rootDestination = .app(AppRoute(branch: .profile))

        environment.beginReferenceSetup()
        XCTAssertEqual(environment.rootDestination, .onboarding(.gender))
        XCTAssertEqual(environment.referenceSetupReturn, AppRoute(branch: .profile))

        environment.cancelReferenceSetup()
        XCTAssertEqual(environment.rootDestination, .app(AppRoute(branch: .profile)))
        XCTAssertNil(environment.referenceSetupReturn)
        XCTAssertNil(environment.profile, "leaving setup saves nothing")

        // Profile pushed over Today: the root route says Today, so the caller names the branch.
        environment.rootDestination = .app(AppRoute(branch: .today))
        environment.beginReferenceSetup(from: .profile)
        environment.cancelReferenceSetup()
        XCTAssertEqual(environment.rootDestination, .app(AppRoute(branch: .profile)))
    }

    @MainActor
    func testBootstrapRoutesIncompleteProfileToOnboarding() async {
        let profile = Self.profile(onboardingComplete: false)
        let environment = BakerAppEnvironment()

        await environment.bootstrap(
            settingsStore: InMemoryAppSettingsStore(),
            profileLoader: MockProfileLoader(bootstrapProfile: profile)
        )

        XCTAssertEqual(environment.rootDestination, .onboarding(.gender))
        XCTAssertEqual(environment.bootstrapPhase, .ready)
        XCTAssertEqual(environment.profile, profile)
    }

    @MainActor
    func testBootstrapRoutesCompleteProfileToDashboard() async {
        let profile = Self.profile(onboardingComplete: true)
        let environment = BakerAppEnvironment()

        await environment.bootstrap(
            settingsStore: InMemoryAppSettingsStore(),
            profileLoader: MockProfileLoader(bootstrapProfile: profile)
        )

        XCTAssertEqual(environment.rootDestination, .app(AppRoute(branch: .today)))
        XCTAssertEqual(environment.bootstrapPhase, .ready)
        XCTAssertEqual(environment.profile, profile)
    }

    @MainActor
    func testBootstrapFailureFallsBackToWelcome() async {
        let environment = BakerAppEnvironment(
            rootDestination: .app(AppRoute(branch: .today, path: [.profile, .settings])),
            profile: Self.profile(onboardingComplete: true)
        )

        await environment.bootstrap(
            settingsStore: InMemoryAppSettingsStore(),
            profileLoader: MockProfileLoader(bootstrapError: TestProfileError.failed)
        )

        XCTAssertEqual(environment.rootDestination, .welcome)
        XCTAssertEqual(environment.bootstrapPhase, .failed(.profileLoadFailed))
        XCTAssertEqual(environment.lastBootstrapFailure, .profileLoadFailed)
        XCTAssertNil(environment.profile)
        XCTAssertNil(environment.currentDevRoute)
    }

    @MainActor
    func testEnsureOnboardingBodyDefaultsUsesMeasurementPolicy() {
        let environment = BakerAppEnvironment(onboardingDraft: OnboardingDraft())

        XCTAssertNil(environment.onboardingDraft.heightCm)
        XCTAssertNil(environment.onboardingDraft.weightKg)

        environment.ensureOnboardingBodyDefaults()

        XCTAssertEqual(environment.onboardingDraft.heightCm, OnboardingDraft.defaultHeightCm)
        XCTAssertEqual(environment.onboardingDraft.weightKg, OnboardingDraft.defaultWeightKg)
        XCTAssertTrue(environment.canAdvanceOnboarding(from: .body))
    }

    @MainActor
    func testCompleteOnboardingSavesCalculatedProfileAndRoutesToDashboard() async throws {
        let baseProfile = Self.profile(onboardingComplete: false)
        let environment = BakerAppEnvironment(settings: AppSettings(theme: .dark))
        let profileService = MockProfileService()
        environment.completeBootstrap(profile: baseProfile)
        environment.selectOnboardingGender(.female)
        environment.setOnboardingBirthYear(2000)
        environment.setOnboardingHeightCm(165)
        environment.setOnboardingWeightKg(60)
        environment.selectOnboardingActivityLevel(.light)
        environment.selectOnboardingGoal(.lose)

        try await environment.completeOnboarding(
            profileService: profileService
        )

        XCTAssertEqual(environment.rootDestination, .app(AppRoute(branch: .today)))
        let savedProfile = try XCTUnwrap(environment.profile)
        XCTAssertEqual(savedProfile.id, baseProfile.id)
        XCTAssertEqual(savedProfile.gender, .female)
        XCTAssertEqual(savedProfile.birthYear, 2000)
        XCTAssertEqual(savedProfile.heightCm, 165)
        XCTAssertEqual(savedProfile.weightKg, 60)
        XCTAssertEqual(savedProfile.activityLevel, .light)
        XCTAssertEqual(savedProfile.goal, .lose)
        XCTAssertTrue(savedProfile.onboardingComplete)
        XCTAssertEqual(savedProfile.theme, .system)

        let expectedGoals = NutritionGoalCalculator.calculate(input: CalorieInput(
            gender: .female,
            birthYear: 2000,
            heightCm: 165,
            weightKg: 60,
            activityLevel: .light,
            goal: .lose
        ))
        XCTAssertEqual(savedProfile.calorieGoal, expectedGoals.calorieGoal)
        XCTAssertEqual(savedProfile.proteinGoal, expectedGoals.proteinGoal)
        XCTAssertEqual(savedProfile.carbsGoal, expectedGoals.carbsGoal)
        XCTAssertEqual(savedProfile.fatGoal, expectedGoals.fatGoal)

        let savedPayloads = await profileService.savedProfiles()
        XCTAssertEqual(savedPayloads, [savedProfile])
    }

    @MainActor
    func testCompleteOnboardingCreatesLocalProfileAfterWelcome() async throws {
        let environment = BakerAppEnvironment(settings: AppSettings(theme: .dark))
        let profileService = MockProfileService()
        environment.completeBootstrap(profile: nil)
        environment.showOnboardingRoute(.gender)
        environment.selectOnboardingGender(.female)
        environment.setOnboardingBirthYear(2000)
        environment.setOnboardingHeightCm(165)
        environment.setOnboardingWeightKg(60)
        environment.selectOnboardingActivityLevel(.light)
        environment.selectOnboardingGoal(.gain)

        try await environment.completeOnboarding(profileService: profileService)

        XCTAssertEqual(environment.rootDestination, .app(AppRoute(branch: .today)))
        let savedProfile = try XCTUnwrap(environment.profile)
        XCTAssertEqual(savedProfile.id, LocalLedger.userId)
        XCTAssertEqual(savedProfile.name, "")
        XCTAssertEqual(savedProfile.goal, .gain)
        XCTAssertTrue(savedProfile.onboardingComplete)
        let savedPayloads = await profileService.savedProfiles()
        XCTAssertEqual(savedPayloads, [savedProfile])
    }

    @MainActor
    func testCompleteOnboardingRequiresProfileServiceOutsideLocalPreview() async {
        let baseProfile = Self.profile(onboardingComplete: false)
        let environment = BakerAppEnvironment(rootDestination: .onboarding(.summary), profile: baseProfile)
        environment.onboardingDraft = OnboardingDraft(profile: baseProfile)

        do {
            try await environment.completeOnboarding()
            XCTFail("Expected missing profile service error")
        } catch let error as OnboardingCompletionError {
            XCTAssertEqual(error, .missingProfileService)
        } catch {
            XCTFail("Unexpected error \(error)")
        }

        XCTAssertEqual(environment.rootDestination, .onboarding(.summary))
        XCTAssertEqual(environment.profile, baseProfile)
    }

    @MainActor
    func testCompleteOnboardingFailurePreservesSummaryState() async {
        let baseProfile = Self.profile(onboardingComplete: false)
        let environment = BakerAppEnvironment(rootDestination: .onboarding(.summary), profile: baseProfile)
        let profileService = MockProfileService(saveError: TestProfileError.failed)

        do {
            try await environment.completeOnboarding(profileService: profileService)
            XCTFail("Expected profile save failure")
        } catch {
            XCTAssertEqual(error as? TestProfileError, .failed)
        }

        XCTAssertEqual(environment.rootDestination, .onboarding(.summary))
        XCTAssertEqual(environment.profile, baseProfile)
        let savedPayloads = await profileService.savedProfiles()
        XCTAssertEqual(savedPayloads.count, 1)
    }

    private static func profile(id: String = "user-1", onboardingComplete: Bool) -> Profile {
        Profile(
            id: id,
            name: "Sam",
            gender: .male,
            birthYear: 1990,
            heightCm: 180,
            weightKg: 82,
            activityLevel: .moderate,
            goal: .maintain,
            calorieGoal: 2200,
            proteinGoal: 140,
            carbsGoal: 240,
            fatGoal: 70,
            onboardingComplete: onboardingComplete,
            theme: .system
        )
    }
}

private enum TestProfileError: Error, Equatable {
    case failed
}

private actor MockProfileService: ProfileService {
    private var savedPayloads: [Profile] = []
    private let saveError: (any Error)?

    init(saveError: (any Error)? = nil) {
        self.saveError = saveError
    }

    func fetchProfile() async throws -> Profile {
        guard let profile = savedPayloads.last else {
            throw TestProfileError.failed
        }
        return profile
    }

    func saveProfile(_ profile: Profile) async throws -> Profile {
        savedPayloads.append(profile)
        if let saveError {
            throw saveError
        }
        return profile
    }

    func savedProfiles() -> [Profile] {
        savedPayloads
    }
}

private actor InMemoryAppSettingsStore: AppSettingsStore {
    private var settings: AppSettings

    init(settings: AppSettings = AppSettings()) {
        self.settings = settings
    }

    func load() async throws -> AppSettings {
        settings
    }

    func save(_ settings: AppSettings) async throws {
        self.settings = settings
    }
}

private actor MockProfileLoader: StoredProfileLoading {
    private let profile: Profile?
    private let error: (any Error)?
    private let skipped: Bool

    init(bootstrapProfile: Profile? = nil, bootstrapError: (any Error)? = nil, skipped: Bool = false) {
        self.profile = bootstrapProfile
        self.error = bootstrapError
        self.skipped = skipped
    }

    func onboardingSkipped() async throws -> Bool { skipped }

    func storedProfile() async throws -> Profile? {
        if let error { throw error }
        return profile
    }
}
