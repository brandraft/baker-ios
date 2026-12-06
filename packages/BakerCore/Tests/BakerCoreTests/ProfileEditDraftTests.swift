import XCTest
@testable import BakerCore

final class ProfileEditDraftTests: XCTestCase {
    func testNameEditPreservesIdentitySettingsAndDailyTargets() throws {
        var original = profile()
        original.heightCm = 170.25
        original.weightKg = 70.25
        original.calorieTargetCustomised = true
        original.suggestedCalorieGoal = 1900
        var draft = ProfileEditDraft(profile: original, formatter: NutritionFormatter())
        draft.nameInput = "  Sam \n"
        let saved = try XCTUnwrap(draft.updatedProfile(from: original))
        var expected = original
        expected.name = "Sam"
        XCTAssertEqual(saved, expected)
    }

    func testMeasurementEditRecomputesDailyTargets() throws {
        let original = profile()
        var draft = ProfileEditDraft(profile: original, formatter: NutritionFormatter())
        draft.nameInput = " Sam "
        draft.weightInput = "72.5"
        let saved = try XCTUnwrap(draft.updatedProfile(from: original))
        XCTAssertEqual(saved.name, "Sam")
        XCTAssertEqual(saved.birthYear, original.birthYear)
        XCTAssertEqual(saved.heightCm, original.heightCm)
        XCTAssertEqual(saved.weightKg, 72.5)
        let goals = NutritionGoalCalculator.calculate(input: CalorieInput(
            gender: saved.gender, birthYear: saved.birthYear, heightCm: saved.heightCm,
            weightKg: saved.weightKg, activityLevel: saved.activityLevel, goal: saved.goal
        ))
        XCTAssertEqual(saved.calorieTargetCustomised, false)
        XCTAssertEqual(saved.suggestedCalorieGoal, goals.calorieGoal)
        XCTAssertEqual(saved.calorieGoal, goals.calorieGoal)
        XCTAssertEqual(saved.proteinGoal, goals.proteinGoal)
        XCTAssertEqual(saved.carbsGoal, goals.carbsGoal)
        XCTAssertEqual(saved.fatGoal, goals.fatGoal)
    }

    func testInvalidMeasurementsDoNotProduceSavePayload() {
        let original = profile()
        var draft = ProfileEditDraft(profile: original, formatter: NutritionFormatter())
        draft.birthYearInput = "not a year"
        XCTAssertNil(draft.updatedProfile(from: original))
        draft.birthYearInput = "1990"
        draft.heightInput = "0"
        XCTAssertNil(draft.updatedProfile(from: original))
        draft.heightInput = "170"
        draft.weightInput = ""
        XCTAssertNil(draft.updatedProfile(from: original))
    }

    func testCustomTargetAndReturnToCalculated() throws {
        let original = profile()
        var draft = ProfileEditDraft(profile: original, formatter: NutritionFormatter())
        draft.customTarget = 2250
        let custom = try XCTUnwrap(draft.updatedProfile(from: original))
        XCTAssertEqual(custom.calorieGoal, 2250)
        XCTAssertEqual(custom.calorieTargetCustomised, true)
        XCTAssertEqual(custom.proteinGoal, NutritionGoalCalculator.goals(calorieGoal: 2250).proteinGoal)
        var bodyEdit = ProfileEditDraft(profile: custom, formatter: NutritionFormatter())
        bodyEdit.activityLevel = .active
        XCTAssertNil(bodyEdit.customTarget)
        XCTAssertEqual(try XCTUnwrap(bodyEdit.updatedProfile(from: custom)).calorieTargetCustomised, false)
        var restored = ProfileEditDraft(profile: custom, formatter: NutritionFormatter())
        restored.customTarget = nil
        let calculated = try XCTUnwrap(restored.updatedProfile(from: custom))
        XCTAssertEqual(calculated.calorieTargetCustomised, false)
        XCTAssertEqual(calculated.calorieGoal, calculated.suggestedCalorieGoal)
    }

    func testTargetProvenanceDistinguishesChosenAndCalculated() {
        var original = profile()
        let l10n = BakerLocalization()
        let formatter = NutritionFormatter()
        func source(_ profile: Profile) -> String {
            NutritionWorking.provenance(profile: profile, currentYear: 2026, goalTitle: "Lose Weight", l10n: l10n, formatter: formatter)
        }
        XCTAssertEqual(source(original), l10n.text("you.targetSource"))
        original.calorieTargetCustomised = true
        original.suggestedCalorieGoal = 1800
        XCTAssertEqual(source(original), "You set 1,405. Your body and activity suggest 1,800 to lose weight.")
    }

    func testWeighInReplacesTodayAndKeepsTargets() throws {
        let start = profile()
        let first = WeighInPreview.saving(71.2, on: "2026-11-28", to: start, at: Date(timeIntervalSince1970: 100))
        let again = WeighInPreview.saving(70.9, on: "2026-11-28", to: first, at: Date(timeIntervalSince1970: 200))
        XCTAssertEqual(again.weightKg, start.weightKg)
        XCTAssertEqual(again.weightEntries?.map(\.day), ["2026-11-28"])
        XCTAssertEqual(again.weightEntries?.first?.kg, 70.9)
        XCTAssertEqual(again.calorieGoal, start.calorieGoal)
        let next = WeighInPreview.saving(70.5, on: "2026-11-29", to: again, at: Date(timeIntervalSince1970: 300))
        XCTAssertEqual(next.weightEntries?.map(\.day), ["2026-11-28", "2026-11-29"])
    }

    func testBackdatedWeighInPrefillsAndReplacesOnlyTheChosenDay() throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let old = WeighInPreview.saving(70.5, on: "2026-11-20", to: profile(), at: start)
        let prior = WeighInPreview.saving(71.1, on: "2026-11-25", to: old, at: start.addingTimeInterval(1))
        let current = WeighInPreview.saving(72.4, on: "2026-11-29", to: prior, at: start.addingTimeInterval(2))
        XCTAssertEqual(WeighInPreview.prefill(on: "2026-11-25", profile: current), 71.1)
        XCTAssertEqual(WeighInPreview.prefill(on: "2026-11-24", profile: current), 70.5)
        let preview = WeighInPreview(entries: try XCTUnwrap(current.weightEntries), today: "2026-11-29",
                                     selectedDay: "2026-11-25", reading: 71.0)
        XCTAssertEqual(preview.selected.label, YouFormat.dayMonth("2026-11-25"))
        XCTAssertEqual(preview.previous?.day, "2026-11-20")
        XCTAssertEqual(preview.past.count, 1)
        let saved = WeighInPreview.saving(71.0, on: "2026-11-25", to: current, at: start)
        XCTAssertGreaterThan(try XCTUnwrap(saved.weightEntries?[1].updatedAt), start.addingTimeInterval(1))
        XCTAssertEqual(saved.weightEntries?.map(\.kg), [70.5, 71.0, 72.4])
        XCTAssertEqual(saved.calorieGoal, current.calorieGoal)
    }

    func testWeighInKeepsCalculatedHeroChipsAndBlocksTogether() {
        func breakdown(_ profile: Profile) -> TargetBreakdown {
            let input = CalorieInput(gender: profile.gender, birthYear: profile.birthYear, heightCm: profile.heightCm,
                                     weightKg: profile.weightKg, activityLevel: profile.activityLevel, goal: profile.goal)
            return TargetBreakdown(input: input, currentYear: 2026, customTarget: nil)
        }
        var start = profile()
        let before = breakdown(start)
        start.calorieGoal = before.target
        let saved = WeighInPreview.saving(85, on: "2026-11-29", to: start)
        let after = breakdown(saved)
        XCTAssertEqual(after.target, saved.calorieGoal)
        XCTAssertEqual(after.chips(), before.chips())
        XCTAssertEqual(after.blocks(), before.blocks())
    }

    private func profile() -> Profile {
        Profile(id: "user-1", name: "", gender: .male, birthYear: 1990,
                heightCm: 170, weightKg: 70, activityLevel: .sedentary, goal: .lose,
                calorieGoal: 1405, proteinGoal: 105, carbsGoal: 141, fatGoal: 47,
                onboardingComplete: true, theme: .dark)
    }
}
