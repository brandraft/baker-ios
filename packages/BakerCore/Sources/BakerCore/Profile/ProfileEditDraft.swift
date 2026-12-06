import Foundation

/// Editable profile values, separate from the persisted on-device profile.
public struct ProfileEditDraft: Equatable, Sendable {
    public var nameInput: String
    public var gender: Gender {
        didSet { if oldValue != gender { customTarget = nil } }
    }
    public var birthYearInput: String {
        didSet { if oldValue != birthYearInput { customTarget = nil } }
    }
    public var heightInput: String {
        didSet { if oldValue != heightInput { customTarget = nil } }
    }
    public var weightInput: String {
        didSet { if oldValue != weightInput { customTarget = nil } }
    }
    public var activityLevel: ActivityLevel {
        didSet { if oldValue != activityLevel { customTarget = nil } }
    }
    public var customTarget: Int?
    /// A goal's pace means nothing for another goal: changing the goal goes back to
    /// the new goal's default pace.
    public var goal: Goal {
        didSet { if oldValue != goal { customTarget = nil; weeklyWeightChangeKg = nil } }
    }
    /// The stored pace (signed kg a week; nil is the goal's default). Set it through
    /// ``setPace(_:)``. Like the body fields, a new pace drops a custom target.
    public private(set) var weeklyWeightChangeKg: Double? {
        didSet { if oldValue != weeklyWeightChangeKg { customTarget = nil } }
    }
    private let initialHeightInput: String
    private let initialWeightInput: String

    public init(profile: Profile, formatter: NutritionFormatter) {
        nameInput = profile.name
        gender = profile.gender
        birthYearInput = formatter.year(profile.birthYear)
        let height = formatter.number(profile.heightCm)
        let weight = formatter.number(profile.weightKg)
        heightInput = height
        weightInput = weight
        initialHeightInput = height
        initialWeightInput = weight
        activityLevel = profile.activityLevel
        customTarget = profile.calorieTargetCustomised == true ? profile.calorieGoal : nil
        goal = profile.goal
        weeklyWeightChangeKg = GoalValidationPolicy.storedWeeklyChangeKg(profile.weeklyWeightChangeKg, for: profile.goal)
    }

    /// The pace the Edit row and scale show, in kilograms a week; nil for Keep.
    public var pace: Double? {
        guard OnboardingPresentation.paceRange(for: goal) != nil else { return nil }
        return abs(weeklyWeightChangeKg ?? GoalValidationPolicy.weeklyWeightChangeKg(for: goal))
    }

    /// Moves the pace on the scale: clamped to the goal's range and to a hundredth, as
    /// in onboarding; the goal's default is stored as nil. Keep has no pace.
    public mutating func setPace(_ value: Double) {
        guard let range = OnboardingPresentation.paceRange(for: goal), value.isFinite else { return }
        let pace = min(range.upperBound, max(range.lowerBound, (value * 100).rounded() / 100))
        weeklyWeightChangeKg = GoalValidationPolicy.storedWeeklyChangeKg(goal == .lose ? -pace : pace, for: goal)
    }

    /// What the target is calculated from, with the draft's pace.
    public func calorieInput(birthYear: Int, heightCm: Double, weightKg: Double) -> CalorieInput {
        CalorieInput(gender: gender, birthYear: birthYear, heightCm: heightCm, weightKg: weightKg,
                     activityLevel: activityLevel, goal: goal, weeklyChangeOverride: weeklyWeightChangeKg)
    }

    public func updatedProfile(from profile: Profile) -> Profile? {
        guard let birthYear = OnboardingNumericInput.birthYear(from: birthYearInput),
              let parsedHeight = OnboardingNumericInput.heightCm(from: heightInput),
              let parsedWeight = OnboardingNumericInput.weightKg(from: weightInput) else {
            return nil
        }
        // Display formatting rounds measurements; unchanged fields retain their
        // saved precision rather than turning a rename into a body-data edit.
        let heightCm = heightInput == initialHeightInput ? profile.heightCm : parsedHeight
        let weightKg = weightInput == initialWeightInput ? profile.weightKg : parsedWeight

        var updated = profile
        updated.name = nameInput.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.gender = gender
        updated.birthYear = birthYear
        updated.heightCm = heightCm
        updated.weightKg = weightKg
        updated.activityLevel = activityLevel
        updated.goal = goal
        updated.weeklyWeightChangeKg = weeklyWeightChangeKg

        let storedPace = GoalValidationPolicy.storedWeeklyChangeKg(profile.weeklyWeightChangeKg, for: profile.goal)
        let bodyChanged = gender != profile.gender || birthYear != profile.birthYear || heightCm != profile.heightCm
            || weightKg != profile.weightKg || activityLevel != profile.activityLevel || goal != profile.goal
            || weeklyWeightChangeKg != storedPace
        let originalTarget = profile.calorieTargetCustomised == true ? profile.calorieGoal : nil
        if bodyChanged || customTarget != originalTarget {
            let calculated = NutritionGoalCalculator.calculate(input: calorieInput(birthYear: birthYear, heightCm: heightCm, weightKg: weightKg))
            let goals = customTarget.map(NutritionGoalCalculator.goals(calorieGoal:)) ?? calculated
            updated.calorieTargetCustomised = customTarget != nil
            updated.suggestedCalorieGoal = calculated.calorieGoal
            updated.calorieGoal = goals.calorieGoal
            updated.proteinGoal = goals.proteinGoal
            updated.carbsGoal = goals.carbsGoal
            updated.fatGoal = goals.fatGoal
        }
        return updated
    }
}
