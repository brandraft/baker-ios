import Foundation
import BakerNutrition

/// The pace limits and the stored-pace spelling the setup scale and profiles share. The Floor
/// step (05) asks `PaceFloor`, not a check list, whether the floor holds a target.
public enum GoalValidationPolicy {
    /// The steepest weekly change the pace scale offers, and the steepest this
    /// policy accepts: loss up to 1 kg a week, gain up to 0.5. The scale takes its
    /// upper bounds from these (``OnboardingPresentation/paceRange(for:)``), so the
    /// two cannot diverge. A deficit too steep for a small body is still held by
    /// the calorie floor (`PaceFloor.holds`), whatever the pace.
    public static let maxSustainableWeeklyLossKg = EnergyGoalTerms.maximumWeeklyLossKg
    public static let maxSustainableWeeklyGainKg = EnergyGoalTerms.maximumWeeklyGainKg

    public static func weeklyWeightChangeKg(for goal: Goal) -> Double {
        switch goal {
        case .lose: return -0.5
        case .maintain: return 0
        case .gain: return 0.3
        }
    }

    /// The pace a profile stores for `goal`: the signed weekly change, or nil when it is
    /// the goal's default, when the goal is Keep, or when it lies outside the goal's range
    /// (`EnergyGoalTerms.weeklyChangeRange(goal:)`). Nil always means the default, so a
    /// profile has one spelling for each pace.
    public static func storedWeeklyChangeKg(_ change: Double?, for goal: Goal) -> Double? {
        guard let valid = EnergyGoalTerms.validWeeklyChange(change, goal: goal.rawValue),
              abs(valid - weeklyWeightChangeKg(for: goal)) > 0.0001 else { return nil }
        return valid
    }

    /// The weekly change a profile's target is built from: its stored pace, else the goal's default.
    public static func weeklyWeightChangeKg(for profile: Profile) -> Double {
        storedWeeklyChangeKg(profile.weeklyWeightChangeKg, for: profile.goal) ?? weeklyWeightChangeKg(for: profile.goal)
    }

}
