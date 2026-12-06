import Foundation
import XCTest
import BakerLedger
import BakerNutrition
@testable import BakerCore

/// The chosen weekly pace (schema 8): onboarding stores it, Edit keeps it, the profile
/// shows it, and the target recomputed after an edit is the one onboarding would compute.
final class WeeklyPaceTests: XCTestCase {
    private var directory: URL!
    private let year = NutritionCalendar.currentGregorianYear()

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("baker-weekly-pace-tests/\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func draft(_ gender: Gender, age: Int, height: Double, weight: Double, _ activity: ActivityLevel, _ goal: Goal, pace: Double? = nil) -> OnboardingDraft {
        var draft = OnboardingDraft(gender: gender, birthYear: year - age, heightCm: height, weightKg: weight, activityLevel: activity, goal: goal)
        if let pace { draft.setPace(pace) }
        return draft
    }

    private func losing(pace: Double?, customised: Bool = false) -> Profile {
        var profile = Profile(id: "local", name: "Sam", gender: .male, birthYear: 1995, heightCm: 175, weightKg: 80,
                              activityLevel: .moderate, goal: .lose, calorieGoal: 0, proteinGoal: 0, carbsGoal: 0, fatGoal: 0,
                              onboardingComplete: true, theme: .light, weeklyWeightChangeKg: pace)
        let goals = NutritionGoalCalculator.calculate(input: CalorieInput(profile: profile))
        profile.calorieGoal = customised ? 2400 : goals.calorieGoal
        profile.proteinGoal = goals.proteinGoal; profile.carbsGoal = goals.carbsGoal; profile.fatGoal = goals.fatGoal
        profile.calorieTargetCustomised = customised
        profile.suggestedCalorieGoal = goals.calorieGoal
        return profile
    }

    // MARK: The field and its range

    func testStoredRangesAreThePaceScalesWithASignAndLieInTheCalculatorsRange() throws {
        for goal in [Goal.lose, .gain] {
            let scale = try XCTUnwrap(OnboardingPresentation.paceRange(for: goal))
            let stored = try XCTUnwrap(EnergyGoalTerms.weeklyChangeRange(goal: goal.rawValue))
            let sign = goal == .lose ? -1.0 : 1.0
            XCTAssertEqual(Set([stored.lowerBound, stored.upperBound]), Set([sign * scale.lowerBound, sign * scale.upperBound]))
            XCTAssertTrue(NutritionGoalCalculator.acceptedWeeklyChangeKg.contains(stored.lowerBound))
            XCTAssertTrue(NutritionGoalCalculator.acceptedWeeklyChangeKg.contains(stored.upperBound))
        }
        XCTAssertNil(EnergyGoalTerms.weeklyChangeRange(goal: Goal.maintain.rawValue))
        XCTAssertNil(OnboardingPresentation.paceRange(for: .maintain))
    }

    func testOnlyANonDefaultPaceInsideItsGoalsRangeIsStored() {
        XCTAssertEqual(GoalValidationPolicy.storedWeeklyChangeKg(-0.75, for: .lose), -0.75)
        XCTAssertEqual(GoalValidationPolicy.storedWeeklyChangeKg(-1, for: .lose), -1)
        XCTAssertEqual(GoalValidationPolicy.storedWeeklyChangeKg(-0.1, for: .lose), -0.1)
        XCTAssertEqual(GoalValidationPolicy.storedWeeklyChangeKg(0.45, for: .gain), 0.45)
        // The default is stored as nil, so each pace has one spelling.
        XCTAssertNil(GoalValidationPolicy.storedWeeklyChangeKg(-0.5, for: .lose))
        XCTAssertNil(GoalValidationPolicy.storedWeeklyChangeKg(0.3, for: .gain))
        XCTAssertNil(GoalValidationPolicy.storedWeeklyChangeKg(-0.5000000001, for: .lose))
        for (change, goal) in [(-1.01, Goal.lose), (0.75, .lose), (0.0, .lose), (-0.3, .gain), (0.51, .gain), (0.05, .gain),
                               (-0.5, .maintain), (0.3, .maintain), (.nan, .lose), (-.infinity, .lose)] {
            XCTAssertNil(GoalValidationPolicy.storedWeeklyChangeKg(change, for: goal), "\(change) for \(goal)")
        }
        XCTAssertNil(GoalValidationPolicy.storedWeeklyChangeKg(nil, for: .lose))
    }

    func testAProfilesPaceFallsBackToItsGoalsDefault() {
        XCTAssertEqual(GoalValidationPolicy.weeklyWeightChangeKg(for: losing(pace: -0.75)), -0.75)
        XCTAssertEqual(GoalValidationPolicy.weeklyWeightChangeKg(for: losing(pace: nil)), -0.5)
        var invalid = losing(pace: nil); invalid.weeklyWeightChangeKg = 0.4
        XCTAssertEqual(GoalValidationPolicy.weeklyWeightChangeKg(for: invalid), -0.5, "a gain pace means nothing for lose")
        var keep = losing(pace: nil); keep.goal = .maintain
        XCTAssertEqual(GoalValidationPolicy.weeklyWeightChangeKg(for: keep), 0)
        XCTAssertEqual(CalorieInput(profile: losing(pace: -0.75)).weeklyChangeOverride, -0.75)
        XCTAssertNil(CalorieInput(profile: losing(pace: nil)).weeklyChangeOverride)
        XCTAssertNil(CalorieInput(profile: invalid).weeklyChangeOverride)
    }

    func testTheProfileAndEditShowTheStoredPaceInTheExistingWords() {
        let l10n = BakerLocalization(), formatter = NutritionFormatter()
        func shown(_ profile: Profile) -> String {
            l10n.text("s10.pace", values: ["pace": formatter.number(abs(GoalValidationPolicy.weeklyWeightChangeKg(for: profile)))])
        }
        XCTAssertEqual(shown(losing(pace: -0.75)), "0.75 kg a week")
        XCTAssertEqual(shown(losing(pace: nil)), "0.5 kg a week")
        let edit = ProfileEditDraft(profile: losing(pace: -0.75), formatter: formatter)
        XCTAssertEqual(edit.pace, 0.75)
        XCTAssertEqual(l10n.text("s10.pace", values: ["pace": formatter.number(edit.pace!)]), "0.75 kg a week")
    }

    func testLedgerMappingCarriesThePaceBothWaysAndStoresTheDefaultAsNil() throws {
        let stored = try LocalLedgerMapping.ledgerProfile(losing(pace: -0.75), updatedAt: Date())
        XCTAssertEqual(stored.weeklyWeightChangeKg, -0.75)
        XCTAssertEqual(try LocalLedgerMapping.profile(stored, preferences: [:]).weeklyWeightChangeKg, -0.75)
        XCTAssertNil(try LocalLedgerMapping.ledgerProfile(losing(pace: -0.5), updatedAt: Date()).weeklyWeightChangeKg)
        var wrongGoal = losing(pace: nil); wrongGoal.weeklyWeightChangeKg = 0.4
        XCTAssertNil(try LocalLedgerMapping.ledgerProfile(wrongGoal, updatedAt: Date()).weeklyWeightChangeKg)
        var legacy = stored; legacy.weeklyWeightChangeKg = nil
        XCTAssertNil(try LocalLedgerMapping.profile(legacy, preferences: [:]).weeklyWeightChangeKg)
    }

    func testProfileServiceSavesReopensAndBacksUpThePace() async throws {
        let ledger = LocalLedger(directory: directory)
        let service = LocalLedgerProfileService(ledger: ledger)
        let saved = try await service.saveProfile(losing(pace: -0.75))
        XCTAssertEqual(saved.weeklyWeightChangeKg, -0.75)
        let reopened = try await LocalLedgerProfileService(ledger: LocalLedger(directory: directory)).fetchProfile()
        XCTAssertEqual(reopened.weeklyWeightChangeKg, -0.75)
        XCTAssertEqual(reopened.calorieGoal, saved.calorieGoal)

        let backups = LocalLedgerBackupService(ledger: ledger, exportDirectory: directory.appendingPathComponent("exports"))
        let url = try await backups.exportBackup()
        let other = LocalLedger(directory: directory.appendingPathComponent("other", isDirectory: true))
        _ = try await LocalLedgerBackupService(ledger: other).importBackup(from: url)
        let restored = try await LocalLedgerProfileService(ledger: other).fetchProfile()
        XCTAssertEqual(restored.weeklyWeightChangeKg, -0.75)
        XCTAssertEqual(restored.calorieGoal, saved.calorieGoal)
    }

    // MARK: Onboarding writes it

    func testOnboardingStoresTheChosenPaceAndTheDefaultAsNil() throws {
        let lose = draft(.male, age: 30, height: 180, weight: 85, .moderate, .lose, pace: 0.75)
        let losing = try XCTUnwrap(lose.completedProfile(userId: "local", theme: .system))
        XCTAssertEqual(losing.weeklyWeightChangeKg, -0.75)
        XCTAssertEqual(losing.calorieTargetCustomised, false)
        XCTAssertEqual(losing.suggestedCalorieGoal, losing.calorieGoal)
        XCTAssertEqual(losing.calorieGoal, lose.calorieGoals()?.calorieGoal)

        let gaining = try XCTUnwrap(draft(.female, age: 28, height: 165, weight: 55, .active, .gain, pace: 0.45)
            .completedProfile(userId: "local", theme: .system))
        XCTAssertEqual(gaining.weeklyWeightChangeKg, 0.45)

        // Untouched, or moved back to the default: nil, and the same target either way.
        let untouched = try XCTUnwrap(draft(.male, age: 30, height: 180, weight: 85, .moderate, .lose).completedProfile(userId: "local", theme: .system))
        let movedBack = try XCTUnwrap(draft(.male, age: 30, height: 180, weight: 85, .moderate, .lose, pace: 0.5).completedProfile(userId: "local", theme: .system))
        XCTAssertNil(untouched.weeklyWeightChangeKg)
        XCTAssertNil(movedBack.weeklyWeightChangeKg)
        XCTAssertEqual(untouched, movedBack)
        XCTAssertEqual(untouched.calorieTargetCustomised, false)

        // Keep has no pace.
        var keep = draft(.male, age: 30, height: 180, weight: 85, .moderate, .maintain)
        keep.setPace(0.8)
        XCTAssertNil(try XCTUnwrap(keep.completedProfile(userId: "local", theme: .system)).weeklyWeightChangeKg)
    }

    func testASavedProfileReturnsToTheScaleAtItsPace() {
        let draft = OnboardingDraft(profile: losing(pace: -0.75))
        XCTAssertEqual(draft.weeklyWeightChangeKg, -0.75)
        XCTAssertEqual(draft.calorieInput?.weeklyChangeOverride, -0.75)
        XCTAssertEqual(OnboardingDraft(profile: losing(pace: nil)).weeklyWeightChangeKg, -0.5)
        XCTAssertNil(OnboardingDraft(profile: losing(pace: nil)).calorieInput?.weeklyChangeOverride)
    }

    // MARK: Edit keeps it

    func testEditKeepsThePaceWhenWeightHeightOrActivityChange() throws {
        let original = losing(pace: -0.75)
        let edits: [(inout ProfileEditDraft) -> Void] = [
            { $0.weightInput = "78.4" }, { $0.heightInput = "178" }, { $0.activityLevel = .active },
            { $0.birthYearInput = "1990" }, { $0.gender = .female },
        ]
        for edit in edits {
            var draft = ProfileEditDraft(profile: original, formatter: NutritionFormatter())
            edit(&draft)
            XCTAssertEqual(draft.weeklyWeightChangeKg, -0.75)
            let saved = try XCTUnwrap(draft.updatedProfile(from: original))
            XCTAssertEqual(saved.weeklyWeightChangeKg, -0.75)
            let expected = NutritionGoalCalculator.calculate(input: CalorieInput(profile: saved))
            XCTAssertEqual(saved.calorieGoal, expected.calorieGoal)
            XCTAssertEqual(saved.proteinGoal, expected.proteinGoal)
            XCTAssertEqual(saved.suggestedCalorieGoal, expected.calorieGoal)
            XCTAssertEqual(saved.calorieTargetCustomised, false)
            var atDefault = saved; atDefault.weeklyWeightChangeKg = nil
            XCTAssertNotEqual(saved.calorieGoal, NutritionGoalCalculator.calculate(input: CalorieInput(profile: atDefault)).calorieGoal,
                              "the recomputed target uses the stored pace, not the default")
        }
    }

    func testARenameKeepsThePaceAndTheTargetUntouched() throws {
        let original = losing(pace: -0.75)
        var draft = ProfileEditDraft(profile: original, formatter: NutritionFormatter())
        draft.nameInput = "Sami"
        var expected = original; expected.name = "Sami"
        XCTAssertEqual(draft.updatedProfile(from: original), expected)
    }

    func testChangingTheGoalResetsThePaceToTheNewGoalsDefault() throws {
        let original = losing(pace: -0.75)
        for goal in [Goal.gain, .maintain] {
            var draft = ProfileEditDraft(profile: original, formatter: NutritionFormatter())
            draft.goal = goal
            XCTAssertNil(draft.weeklyWeightChangeKg)
            XCTAssertEqual(draft.pace, goal == .gain ? 0.3 : nil)
            let saved = try XCTUnwrap(draft.updatedProfile(from: original))
            XCTAssertNil(saved.weeklyWeightChangeKg)
            XCTAssertEqual(saved.calorieGoal, NutritionGoalCalculator.calculate(input: CalorieInput(
                gender: saved.gender, birthYear: saved.birthYear, heightCm: saved.heightCm, weightKg: saved.weightKg,
                activityLevel: saved.activityLevel, goal: goal)).calorieGoal)
        }
        // Leaving and coming back to Lose does not bring the old pace back.
        var draft = ProfileEditDraft(profile: original, formatter: NutritionFormatter())
        draft.goal = .gain; draft.goal = .lose
        XCTAssertEqual(draft.pace, 0.5)
        XCTAssertNil(try XCTUnwrap(draft.updatedProfile(from: original)).weeklyWeightChangeKg)
    }

    func testEditWritesThePaceThroughItsScale() throws {
        let original = losing(pace: nil, customised: true)
        var draft = ProfileEditDraft(profile: original, formatter: NutritionFormatter())
        XCTAssertEqual(draft.customTarget, 2400)
        draft.setPace(0.6049)
        XCTAssertEqual(draft.weeklyWeightChangeKg, -0.6)
        XCTAssertEqual(draft.pace, 0.6)
        XCTAssertNil(draft.customTarget, "a new pace drops a custom target, as body edits do")
        XCTAssertNotEqual(draft, ProfileEditDraft(profile: original, formatter: NutritionFormatter()))
        let saved = try XCTUnwrap(draft.updatedProfile(from: original))
        XCTAssertEqual(saved.weeklyWeightChangeKg, -0.6)
        XCTAssertEqual(saved.calorieTargetCustomised, false)
        XCTAssertEqual(saved.calorieGoal, NutritionGoalCalculator.calculate(input: CalorieInput(profile: saved)).calorieGoal)

        draft.setPace(5); XCTAssertEqual(draft.weeklyWeightChangeKg, -1)
        draft.setPace(0); XCTAssertEqual(draft.weeklyWeightChangeKg, -0.1)
        draft.setPace(.nan); XCTAssertEqual(draft.weeklyWeightChangeKg, -0.1)
        draft.setPace(0.5); XCTAssertNil(draft.weeklyWeightChangeKg, "the default is stored as nil")

        var gain = ProfileEditDraft(profile: original, formatter: NutritionFormatter())
        gain.goal = .gain; gain.setPace(0.45)
        XCTAssertEqual(gain.weeklyWeightChangeKg, 0.45)
        var keep = ProfileEditDraft(profile: original, formatter: NutritionFormatter())
        keep.goal = .maintain; keep.setPace(0.8)
        XCTAssertNil(keep.weeklyWeightChangeKg)
        XCTAssertNil(keep.pace)
    }

    func testMovingTheScaleBackToTheStoredPaceLeavesTheProfileUnchanged() throws {
        let original = losing(pace: -0.75)
        var draft = ProfileEditDraft(profile: original, formatter: NutritionFormatter())
        draft.setPace(0.75)
        XCTAssertEqual(draft, ProfileEditDraft(profile: original, formatter: NutritionFormatter()))
        XCTAssertEqual(draft.updatedProfile(from: original), original)
    }

    func testAPreSchema8CustomisedTargetStillRecomputesAtTheDefault() throws {
        // Schema 7 kept a chosen pace only as a customised target; it has no stored pace to keep.
        let original = losing(pace: nil, customised: true)
        var draft = ProfileEditDraft(profile: original, formatter: NutritionFormatter())
        draft.weightInput = "79"
        let saved = try XCTUnwrap(draft.updatedProfile(from: original))
        XCTAssertNil(saved.weeklyWeightChangeKg)
        XCTAssertEqual(saved.calorieTargetCustomised, false)
        XCTAssertEqual(saved.calorieGoal, NutritionGoalCalculator.calculate(input: CalorieInput(profile: saved)).calorieGoal)
    }

    // MARK: The target stays honest, end to end

    /// Onboarding → saved through the diary → Edit of the weight → saved again: the target equals
    /// what onboarding computes for the edited inputs at the same pace.
    private func checkEndToEnd(_ start: OnboardingDraft, editedWeight: Double, pace: Double,
                               file: StaticString = #filePath, line: UInt = #line) async throws -> (onboarded: Profile, edited: Profile) {
        let service = LocalLedgerProfileService(ledger: LocalLedger(directory: directory.appendingPathComponent(UUID().uuidString)))
        XCTAssertFalse(PaceFloor.holds(try XCTUnwrap(start.calorieInput)), "onboarding can finish", file: file, line: line)
        let completed = try XCTUnwrap(start.completedProfile(userId: LocalLedger.userId, theme: .system))
        let onboarded = try await service.saveProfile(completed)
        XCTAssertEqual(onboarded.calorieGoal, start.calorieGoals()?.calorieGoal, file: file, line: line)
        XCTAssertEqual(onboarded.weeklyWeightChangeKg, start.goal == .lose ? -pace : pace, file: file, line: line)

        let fetched = try await service.fetchProfile()
        XCTAssertEqual(fetched, onboarded, file: file, line: line)
        var edit = ProfileEditDraft(profile: fetched, formatter: NutritionFormatter())
        XCTAssertEqual(edit.pace, pace, file: file, line: line)
        edit.weightInput = NutritionFormatter().number(editedWeight)
        let update = try XCTUnwrap(edit.updatedProfile(from: fetched))
        let edited = try await service.saveProfile(update)
        let reread = try await service.fetchProfile()
        XCTAssertEqual(reread, edited, file: file, line: line)

        var same = start
        same.setWeightKg(editedWeight)
        let expected = try XCTUnwrap(same.calorieGoals())
        XCTAssertEqual(edited.weeklyWeightChangeKg, onboarded.weeklyWeightChangeKg, "pace unchanged", file: file, line: line)
        XCTAssertEqual(edited.weightKg, editedWeight, file: file, line: line)
        XCTAssertEqual(edited.calorieGoal, expected.calorieGoal, file: file, line: line)
        XCTAssertEqual(edited.proteinGoal, expected.proteinGoal, file: file, line: line)
        XCTAssertEqual(edited.carbsGoal, expected.carbsGoal, file: file, line: line)
        XCTAssertEqual(edited.fatGoal, expected.fatGoal, file: file, line: line)
        XCTAssertEqual(edited.calorieTargetCustomised, false, file: file, line: line)
        // The profile and Edit draw the target from the same inputs.
        XCTAssertEqual(TargetBreakdown(input: CalorieInput(profile: edited), currentYear: year, customTarget: nil).target, expected.calorieGoal, file: file, line: line)
        return (onboarded, edited)
    }

    func testLoseEndToEnd() async throws {
        let start = draft(.male, age: 30, height: 180, weight: 85, .moderate, .lose, pace: 0.8)
        let (onboarded, edited) = try await checkEndToEnd(start, editedWeight: 83, pace: 0.8)
        let terms = NutritionGoalCalculator.terms(input: CalorieInput(profile: edited))
        XCTAssertEqual(terms.adjustment, -800)
        XCTAssertFalse(terms.isClamped)
        XCTAssertEqual(onboarded.calorieGoal - edited.calorieGoal, Int((2 * 10 * 1.55).rounded()), "two kilograms lighter, same pace")
    }

    func testGainEndToEnd() async throws {
        let start = draft(.female, age: 28, height: 165, weight: 55, .active, .gain, pace: 0.45)
        let (_, edited) = try await checkEndToEnd(start, editedWeight: 56.5, pace: 0.45)
        let terms = NutritionGoalCalculator.terms(input: CalorieInput(profile: edited))
        XCTAssertEqual(terms.adjustment, 450)
        XCTAssertEqual(edited.calorieGoal, terms.maintenance + 450)
    }

    func testFloorHeldEndToEnd() async throws {
        // Onboarding finishes just above the floor at the steepest pace; a lighter weight
        // in Edit holds the target at 1,200, exactly as onboarding would for that body.
        let start = draft(.female, age: 36, height: 165, weight: 73.5, .moderate, .lose, pace: 1.0)
        let startTerms = NutritionGoalCalculator.terms(input: try XCTUnwrap(start.calorieInput))
        XCTAssertFalse(startTerms.isClamped)
        let (_, edited) = try await checkEndToEnd(start, editedWeight: 72, pace: 1.0)
        XCTAssertEqual(edited.calorieGoal, 1200)
        let terms = NutritionGoalCalculator.terms(input: CalorieInput(profile: edited))
        XCTAssertTrue(terms.isClamped, "Held at 1,200")
        XCTAssertEqual(terms.adjustment, -1000)
        XCTAssertLessThan(terms.unclampedTarget, 1200)
        XCTAssertTrue(TargetBreakdown(input: CalorieInput(profile: edited), currentYear: year, customTarget: nil).showsFloorLift)
        // At the default pace the same body would not be held: the floor comes from the stored pace.
        var atDefault = edited; atDefault.weeklyWeightChangeKg = nil
        XCTAssertFalse(NutritionGoalCalculator.terms(input: CalorieInput(profile: atDefault)).isClamped)
    }

    // MARK: Fixtures

    func testPaceFixturesCarryAStoredPaceAndACalculatedTarget() {
        for name in ["ProfilePace", "ProfilePaceEdit", "GoalPace"] {
            XCTAssertTrue(DevRouteParser.isSupportedScreenName(name), name)
            let profile = SwiftUIDevFixtures.seed(for: DevRouteRequest(screenName: name, appearance: .light)).profile
            XCTAssertEqual(profile.weeklyWeightChangeKg, YouDevFixtures.storedPaceKg)
            XCTAssertEqual(profile.calorieTargetCustomised, false)
            XCTAssertEqual(profile.calorieGoal, NutritionGoalCalculator.calculate(input: CalorieInput(profile: profile), currentYear: 2026).calorieGoal)
        }
        XCTAssertEqual(DevRouteParser.rootDestination(for: DevRouteRequest(screenName: "ProfilePace", appearance: .light)), .app(AppRoute(branch: .profile)))
        XCTAssertEqual(DevRouteParser.rootDestination(for: DevRouteRequest(screenName: "ProfilePaceEdit", appearance: .light)), .app(AppRoute(branch: .profile, sheet: .editProfile)))
        XCTAssertEqual(DevRouteParser.rootDestination(for: DevRouteRequest(screenName: "GoalPace", appearance: .light)), .onboarding(.goal))
    }
}
