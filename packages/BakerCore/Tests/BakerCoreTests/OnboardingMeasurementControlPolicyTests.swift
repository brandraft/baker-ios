import XCTest
import BakerLedger
@testable import BakerCore
import BakerNutrition

final class OnboardingMeasurementControlPolicyTests: XCTestCase {
    func testBirthYearWheelUsesThePrototypeRangeAndKeepsAHeldYear() {
        XCTAssertEqual(OnboardingMeasurementControlPolicy.birthYears(for: OnboardingDraft()), 1935...2010)
        XCTAssertEqual(OnboardingMeasurementControlPolicy.birthYears(for: OnboardingDraft(birthYear: 2013)), 1935...2013)
        XCTAssertEqual(
            OnboardingMeasurementControlPolicy.birthYearValue(OnboardingDraft(birthYear: 1800)),
            1935
        )
    }

    func testBodyRulersUseDefaultsUntilUserAdjusts() {
        var draft = OnboardingDraft()

        XCTAssertNil(draft.heightCm)
        XCTAssertNil(draft.weightKg)
        XCTAssertEqual(OnboardingMeasurementControlPolicy.heightValue(draft), OnboardingDraft.defaultHeightCm)
        XCTAssertEqual(OnboardingMeasurementControlPolicy.weightValue(draft), OnboardingDraft.defaultWeightKg)

        OnboardingMeasurementControlPolicy.ensureBodyDefaults(&draft)

        XCTAssertEqual(draft.heightCm, OnboardingDraft.defaultHeightCm)
        XCTAssertEqual(draft.weightKg, OnboardingDraft.defaultWeightKg)
        XCTAssertTrue(draft.bodyMeasurementsAreValid)
    }

    func testRulerRangesFitInsideTheDraftsValidation() {
        XCTAssertEqual(OnboardingMeasurementControlPolicy.heightRangeCm, 100...250)
        XCTAssertEqual(OnboardingMeasurementControlPolicy.weightRangeKg, 30...300)
        XCTAssertEqual(OnboardingMeasurementControlPolicy.heightStepCm, 1)
        XCTAssertEqual(OnboardingMeasurementControlPolicy.weightStepKg, 0.1)
        XCTAssertEqual(OnboardingMeasurementControlPolicy.rulerMajorEvery, 10)
        XCTAssertTrue(OnboardingDraft.heightRange.contains(OnboardingMeasurementControlPolicy.heightRangeCm.lowerBound))
        XCTAssertTrue(OnboardingDraft.heightRange.contains(OnboardingMeasurementControlPolicy.heightRangeCm.upperBound))
        XCTAssertTrue(OnboardingDraft.weightRange.contains(OnboardingMeasurementControlPolicy.weightRangeKg.lowerBound))
        XCTAssertTrue(OnboardingDraft.weightRange.contains(OnboardingMeasurementControlPolicy.weightRangeKg.upperBound))
        XCTAssertTrue(OnboardingDraft.birthYearRange.contains(OnboardingMeasurementControlPolicy.birthYearWheelRange.lowerBound))
        XCTAssertTrue(OnboardingDraft.birthYearRange.contains(OnboardingMeasurementControlPolicy.birthYearWheelRange.upperBound))
    }

    func testRulerValuesClampAndSnapToSupportedSteps() {
        XCTAssertEqual(OnboardingMeasurementControlPolicy.normalizedHeightCm(172.4), 172)
        XCTAssertEqual(OnboardingMeasurementControlPolicy.normalizedHeightCm(20), 100)
        XCTAssertEqual(OnboardingMeasurementControlPolicy.normalizedHeightCm(400), 250)

        XCTAssertEqual(OnboardingMeasurementControlPolicy.normalizedWeightKg(70.24), 70.2)
        XCTAssertEqual(OnboardingMeasurementControlPolicy.normalizedWeightKg(70.26), 70.3)
        XCTAssertEqual(OnboardingMeasurementControlPolicy.normalizedWeightKg(10), 30)
        XCTAssertEqual(OnboardingMeasurementControlPolicy.normalizedWeightKg(900), 300)
        XCTAssertEqual(OnboardingMeasurementControlPolicy.normalizedWeightKg(212.7), 212.7, "a body over 200 kg can be entered")
    }

    func testRulerValuesSupportCommonExactWeights() {
        for value in [70.0, 70.1, 74.2, 80.5, 99.9, 150.3, 299.9] {
            XCTAssertEqual(OnboardingMeasurementControlPolicy.normalizedWeightKg(value), value)
        }
    }

    func testHeldBodyValuesMoveOntoTheRulers() {
        var draft = OnboardingDraft(heightCm: 260, weightKg: 25.04)
        OnboardingMeasurementControlPolicy.ensureBodyDefaults(&draft)
        XCTAssertEqual(draft.heightCm, 250)
        XCTAssertEqual(draft.weightKg, 30)
    }
}

extension OnboardingMeasurementControlPolicyTests {
    func testStepOrderAndValidation() {
        XCTAssertEqual(NativeOnboardingStep.aboutYou.routes, [.gender, .birthYear, .body])
        XCTAssertEqual(NativeOnboardingStep.step(for: .birthYear), .aboutYou)
        XCTAssertEqual(NativeOnboardingStep.step(for: .goal), .pace)
        XCTAssertEqual(NativeOnboardingStep.step(for: .goalValidation), .floor)
        XCTAssertEqual(NativeOnboardingStep.step(for: .progressProjection), .outlook)
        XCTAssertEqual(NativeOnboardingStep.step(for: .summary), .reference)
        XCTAssertNil(NativeOnboardingStep.step(for: .ready), "Ready is where Skip lands, not a step")
        XCTAssertEqual(NativeOnboardingStep.allCases.map(\.progress), [1, 2, 3, 4, 4, 4])
        let lose = OnboardingDraft(gender: .male, birthYear: 1994, heightCm: 175, weightKg: 74.5, activityLevel: .moderate, goal: .lose)
        XCTAssertEqual(NativeOnboardingStep.aboutYou.next(for: lose), .activity)
        XCTAssertEqual(NativeOnboardingStep.activity.next(for: lose), .goal)
        XCTAssertEqual(NativeOnboardingStep.pace.next(for: lose, currentYear: 2026), .progressProjection, "no floor: straight to Outlook")
        XCTAssertEqual(NativeOnboardingStep.outlook.next(for: lose), .summary)
        XCTAssertNil(NativeOnboardingStep.reference.next(for: lose))
        var keep = lose
        keep.goal = .maintain
        XCTAssertEqual(NativeOnboardingStep.pace.next(for: keep, currentYear: 2026), .summary, "Keep has no projection")
        let held = OnboardingDraft(gender: .female, birthYear: 2006, heightCm: 150, weightKg: 45, activityLevel: .sedentary, goal: .lose)
        XCTAssertEqual(NativeOnboardingStep.pace.next(for: held, currentYear: 2026), .goalValidation, "Floor only when the floor holds")
        XCTAssertEqual(NativeOnboardingStep.floor.next(for: held), .progressProjection)
        XCTAssertTrue(OnboardingDraft().canAdvance(from: .ready))
        let draft = OnboardingDraft()
        XCTAssertFalse(NativeOnboardingStep.aboutYou.routes.allSatisfy { draft.canAdvance(from: $0) })
    }

    func testStackPathFromWelcomeMatchesTheRealPushes() {
        XCTAssertTrue(RootDestination.welcome.isOnboardingFlow)
        XCTAssertTrue(RootDestination.onboarding(.goal).isOnboardingFlow)
        XCTAssertFalse(RootDestination.loading.isOnboardingFlow)
        XCTAssertFalse(RootDestination.app(AppRoute(branch: .today)).isOnboardingFlow)
        XCTAssertEqual(NativeOnboardingStep.path(to: .gender), [.gender])
        XCTAssertEqual(NativeOnboardingStep.path(to: .body), [.body])
        XCTAssertEqual(NativeOnboardingStep.path(to: .activity), [.gender, .activity])
        XCTAssertEqual(NativeOnboardingStep.path(to: .goal), [.gender, .activity, .goal])
        XCTAssertEqual(NativeOnboardingStep.path(to: .goalValidation), [.gender, .activity, .goal, .goalValidation])
        XCTAssertEqual(NativeOnboardingStep.path(to: .progressProjection), [.gender, .activity, .goal, .progressProjection])
        XCTAssertEqual(NativeOnboardingStep.path(to: .summary), [.gender, .activity, .goal, .progressProjection, .summary])
        XCTAssertEqual(NativeOnboardingStep.path(to: .ready), [.gender, .ready])
    }

    func testCompletedProfileKeepsWeighInDateAndUsesFinalSetupWeight() throws {
        let original = LedgerWeightEntry(day: "2026-10-08", kg: 74.2, updatedAt: Date(timeIntervalSince1970: 1791450000))
        var draft = OnboardingDraft(gender: .male, birthYear: 1996, heightCm: 177, weightKg: original.kg,
                                    activityLevel: .moderate, goal: .lose, pendingWeighIn: original)
        for weight in [original.kg, 73.8] {
            draft.weightKg = weight
            let profile = try XCTUnwrap(draft.completedProfile(userId: "test", theme: .system, currentYear: 2026))
            XCTAssertEqual(profile.weightKg, weight)
            XCTAssertEqual(profile.weightEntries, [LedgerWeightEntry(day: original.day, kg: weight, updatedAt: original.updatedAt)])
        }
    }

    func testProjectionAndAdjustedTargetStayTogether() throws {
        var draft = OnboardingDraft(gender: .male, birthYear: 1996, heightCm: 177, weightKg: 74.2, activityLevel: .moderate, goal: .lose)
        let baseline = try XCTUnwrap(draft.calorieGoals(currentYear: 2026))
        draft.setPace(0.254)
        XCTAssertEqual(draft.weeklyWeightChangeKg, -0.25)
        XCTAssertEqual(draft.projectedWeightKg, 72.2)
        let profile = try XCTUnwrap(draft.completedProfile(userId: "test", theme: .system, currentYear: 2026))
        XCTAssertEqual(profile.calorieGoal, baseline.calorieGoal + 250)
        // The pace is stored (schema 8), so the target is the calculation for it, not a custom one.
        XCTAssertEqual(profile.weeklyWeightChangeKg, -0.25)
        XCTAssertEqual(profile.suggestedCalorieGoal, profile.calorieGoal)
        XCTAssertEqual(profile.calorieTargetCustomised, false)
        draft.goal = .gain
        XCTAssertEqual(draft.weeklyWeightChangeKg, 0.3)
        draft.setPace(2)
        XCTAssertEqual(draft.weeklyWeightChangeKg, 0.5)
        XCTAssertFalse(PaceFloor.holds(try XCTUnwrap(draft.calorieInput), currentYear: 2026),
                       "the top of the gain scale can finish")
        draft.goal = .maintain
        XCTAssertEqual(draft.projectedWeightKg, draft.weightKg)
    }

    func testProjectionDateCrossesYearBoundary() throws {
        let calendar = Calendar(identifier: .gregorian)
        let start = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 29)))
        let end = OnboardingDraft.projectionDate(from: start, calendar: calendar)
        XCTAssertEqual(calendar.dateComponents([.year, .month, .day], from: end), DateComponents(year: 2027, month: 1, day: 24))
    }
}

extension OnboardingMeasurementControlPolicyTests {
    func testPaceRangesAndActivityDaysFollowTheGoalAndLevel() {
        XCTAssertEqual(OnboardingPresentation.paceRange(for: .lose), 0.1...1)
        XCTAssertEqual(OnboardingPresentation.paceRange(for: .gain), 0.1...0.5)
        XCTAssertEqual(OnboardingPresentation.paceRange(for: .lose)?.upperBound, GoalValidationPolicy.maxSustainableWeeklyLossKg)
        XCTAssertEqual(OnboardingPresentation.paceRange(for: .gain)?.upperBound, GoalValidationPolicy.maxSustainableWeeklyGainKg)
        XCTAssertEqual(OnboardingPresentation.paceStepKg, 0.01)
        XCTAssertNil(OnboardingPresentation.paceRange(for: .maintain))
        XCTAssertEqual(ActivityLevel.allCases.map(OnboardingPresentation.activeDays), [0, 2, 4, 6])
        var draft = OnboardingDraft(gender: .female, heightCm: 160, weightKg: 60, activityLevel: .light, goal: .maintain)
        draft.setPace(0.4)
        XCTAssertNil(draft.pace, "Keep has no pace")
        draft.goal = .lose
        draft.setPace(0.04)
        XCTAssertEqual(draft.pace, 0.1)
    }

    func testFormattingUsesTrueMinusGroupingAndDayMonth() throws {
        XCTAssertEqual(OnboardingPresentation.signedKcal(-500), "\u{2212}500")
        XCTAssertEqual(OnboardingPresentation.signedKcal(1250), "+1,250")
        XCTAssertEqual(OnboardingPresentation.signedKcal(0), "0")
        XCTAssertEqual(OnboardingPresentation.paceText(0.5), "0.5")
        XCTAssertEqual(OnboardingPresentation.paceText(-0.25), "0.25")
        XCTAssertEqual(OnboardingPresentation.paceText(1), "1")
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let date = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 1, day: 24)))
        XCTAssertEqual(OnboardingPresentation.dateLabel(date, calendar: calendar), "24 Jan")
    }

    func testRevealCountsUpAfterTheDelayAndRestsOnTheTarget() {
        XCTAssertEqual(OnboardingPresentation.revealValue(target: 2140, elapsed: 0), 0)
        XCTAssertEqual(OnboardingPresentation.revealValue(target: 2140, elapsed: 0.16), 0)
        XCTAssertEqual(OnboardingPresentation.revealValue(target: 2140, elapsed: 0.66), 2006)
        XCTAssertEqual(OnboardingPresentation.revealValue(target: 2140, elapsed: 1.16), 2140)
        XCTAssertEqual(OnboardingPresentation.revealValue(target: 2140, elapsed: 9), 2140)
    }

    func testBlocksMatchTheReferenceInputsOnOneScale() throws {
        let draft = OnboardingDraft(gender: .male, birthYear: 1996, heightCm: 177, weightKg: 74.2, activityLevel: .moderate, goal: .lose)
        let terms = NutritionGoalCalculator.terms(input: try XCTUnwrap(draft.calorieInput), currentYear: 2026)
        let blocks = OnboardingPresentation.blocks(terms)
        XCTAssertEqual(blocks.map(\.kind), [.rest, .activity, .goal, .target])
        XCTAssertEqual(blocks.map(\.value), ["1,703", "×1.55", "\u{2212}500", "2,140"])
        XCTAssertEqual(blocks.map(\.spokenKey), ["s9.restSpoken", "s9.activitySpoken", "s9.minusSpoken", "s9.targetRowSpoken"])
        let segments = blocks.flatMap(\.segments)
        XCTAssertEqual(segments.map(\.style), [.rest, .ghost, .activity, .ghost, .cut, .target])
        assertClose(segments.map(\.delay), [0.78, 0.85, 0.92, 0.99, 1.06, 1.13])
        let scale = 2640 * 1.04
        XCTAssertEqual(segments[2].start, 1703 / scale, accuracy: 1e-9)
        XCTAssertEqual(segments[2].end, 2640 / scale, accuracy: 1e-9)
        XCTAssertEqual(segments[4].start, 2140 / scale, accuracy: 1e-9)
        XCTAssertEqual(segments[4].end, 2640 / scale, accuracy: 1e-9)
        XCTAssertEqual(segments[5].end, 2140 / scale, accuracy: 1e-9)
        let keep = NutritionGoalCalculator.terms(input: CalorieInput(gender: .male, birthYear: 1996, heightCm: 177, weightKg: 74.2, activityLevel: .moderate, goal: .maintain), currentYear: 2026)
        XCTAssertEqual(OnboardingPresentation.blocks(keep).map(\.kind), [.rest, .activity, .target])
    }

    func testFloorHeldTargetDrawsTheLiftAndNamesTheFloor() {
        let terms = NutritionGoalCalculator.terms(input: CalorieInput(gender: .female, birthYear: 2006, heightCm: 150, weightKg: 45, activityLevel: .sedentary, goal: .lose), currentYear: 2026)
        XCTAssertTrue(terms.isClamped)
        let target = OnboardingPresentation.blocks(terms).last!
        XCTAssertEqual(target.segments.map(\.style), [.target, .raise])
        XCTAssertEqual(target.segments[0].end, Double(terms.unclampedTarget) / (Double(terms.maintenance) * 1.04), accuracy: 1e-9)
        XCTAssertEqual(target.segments[1].end, 1200 / (Double(terms.maintenance) * 1.04), accuracy: 1e-9)
        XCTAssertEqual(target.spokenKey, "s9.targetFloorSpoken")
        XCTAssertEqual(target.spokenValues["floor"], "1,200")
    }
}

extension OnboardingMeasurementControlPolicyTests {
    private var reference: OnboardingDraft {
        OnboardingDraft(gender: .male, birthYear: 1996, heightCm: 177, weightKg: 74.2, activityLevel: .moderate, goal: .lose)
    }

    func testPacesAboveTheOldCapsFinishForABodyAboveTheFloor() throws {
        var lose = reference
        lose.setPace(0.75)
        let loseInput = try XCTUnwrap(lose.calorieInput)
        XCTAssertFalse(PaceFloor.holds(loseInput, currentYear: 2026))
        XCTAssertEqual(NutritionGoalCalculator.calculate(input: loseInput, currentYear: 2026).calorieGoal, 2640 - 750)
        XCTAssertNotNil(lose.completedProfile(userId: "test", theme: .system, currentYear: 2026))

        var gain = reference
        gain.goal = .gain
        gain.setPace(0.5)
        let gainInput = try XCTUnwrap(gain.calorieInput)
        XCTAssertFalse(PaceFloor.holds(gainInput, currentYear: 2026))
        XCTAssertEqual(NutritionGoalCalculator.calculate(input: gainInput, currentYear: 2026).calorieGoal, 2640 + NutritionGoalCalculator.maxSurplus,
                       "a 0.5 kg gain is the widest surplus")
    }

    func testTheFloorStillBlocksTheFastestLossForASmallBody() throws {
        var draft = OnboardingDraft(gender: .female, birthYear: 2006, heightCm: 150, weightKg: 45, activityLevel: .sedentary, goal: .lose)
        draft.setPace(1.0)
        let input = try XCTUnwrap(draft.calorieInput)
        XCTAssertLessThan(NutritionGoalCalculator.unclampedTarget(input: input, currentYear: 2026), BakerNutritionConstants.minCalorieGoal)
        XCTAssertTrue(PaceFloor.holds(input, currentYear: 2026))
        XCTAssertEqual(NutritionGoalCalculator.calculate(input: input, currentYear: 2026).calorieGoal, BakerNutritionConstants.minCalorieGoal)
    }

    func testPolicyCapsMatchTheScaleAndTheSurplus() {
        XCTAssertEqual(NutritionGoalCalculator.dailyAdjustment(weeklyChangeKg: -0.5), -500, "the shipped lose adjustment")
        XCTAssertEqual(NutritionGoalCalculator.dailyAdjustment(weeklyChangeKg: 0.3), 300, "the shipped gain adjustment")
        XCTAssertEqual(NutritionGoalCalculator.maxSurplus, 500)
    }

    func testShippedGoalTableMatchesTheDefaultPaceTimesKcalPerKg() throws {
        for goal in [Goal.lose, .gain] {
            let table = try XCTUnwrap(EnergyGoalTerms.storedProfile(gender: "male", birthYear: 1996, heightCm: 177, weightKg: 74.2,
                                                                     activity: "moderate", goal: goal.rawValue, year: 2026))
            let derived = GoalValidationPolicy.weeklyWeightChangeKg(for: goal) * NutritionGoalCalculator.kcalPerWeeklyKg
            XCTAssertEqual(Double(table.adjustment), derived, "\(goal)")
        }
    }

    func testAFloorHeldTargetProjectsTheChangeItAllows() throws {
        // GoalClamp: maintenance 1,352, held at the 1,200 floor, so −152 kcal a day.
        let clamp = OnboardingDraft(gender: .female, birthYear: 2006, heightCm: 150, weightKg: 45, activityLevel: .sedentary, goal: .lose)
        XCTAssertEqual(clamp.weeklyWeightChangeKg, -0.5, "the requested pace is unchanged")
        XCTAssertEqual(try XCTUnwrap(clamp.projectedWeeklyChangeKg(currentYear: 2026)), -0.152, accuracy: 1e-9)
        XCTAssertEqual(clamp.projectedWeightKg(currentYear: 2026), 43.8)
    }

    func testAnUnclampedDraftProjectsItsRequestedPace() throws {
        var draft = OnboardingDraft(gender: .male, birthYear: 1996, heightCm: 177, weightKg: 74.2, activityLevel: .moderate, goal: .lose)
        XCTAssertEqual(draft.projectedWeeklyChangeKg(currentYear: 2026), -0.5)
        XCTAssertEqual(draft.projectedWeightKg(currentYear: 2026), 70.2)
        draft.setPace(0.75)
        XCTAssertEqual(draft.projectedWeightKg(currentYear: 2026), 68.2)
        draft.goal = .gain
        XCTAssertEqual(draft.projectedWeeklyChangeKg(currentYear: 2026), 0.3)
        XCTAssertEqual(draft.projectedWeightKg(currentYear: 2026), 76.6)
        draft.goal = .maintain
        XCTAssertEqual(draft.projectedWeeklyChangeKg(currentYear: 2026), 0)
        XCTAssertEqual(draft.projectedWeightKg(currentYear: 2026), 74.2)
    }
}

private func assertClose(_ lhs: [Double], _ rhs: [Double], accuracy: Double = 1e-9, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertEqual(lhs.count, rhs.count, file: file, line: line)
    for (a, b) in zip(lhs, rhs) { XCTAssertEqual(a, b, accuracy: accuracy, file: file, line: line) }
}
