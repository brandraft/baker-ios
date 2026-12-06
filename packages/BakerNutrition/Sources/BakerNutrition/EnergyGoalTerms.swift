import Foundation

/// One arithmetic source for the app calculator and stored-profile migration.
public struct EnergyGoalTerms: Equatable, Sendable {
    public static let minimumGoal = 1200
    /// The weekly pace a user can choose, in kilograms a week: from 0.1 up to a
    /// 1 kg loss or a 0.5 kg gain. The app's pace scale and the stored profile
    /// share these bounds, so a pace the scale offers is always one the diary keeps.
    public static let minimumWeeklyChangeKg = 0.1
    public static let maximumWeeklyLossKg = 1.0
    public static let maximumWeeklyGainKg = 0.5

    /// The signed weekly changes a stored pace may hold for a goal's raw value:
    /// negative to lose, positive to gain. Keep, and anything unknown, has none.
    public static func weeklyChangeRange(goal: String) -> ClosedRange<Double>? {
        switch goal {
        case "lose": return -maximumWeeklyLossKg ... -minimumWeeklyChangeKg
        case "gain": return minimumWeeklyChangeKg...maximumWeeklyGainKg
        default: return nil
        }
    }

    /// `change` when it is a finite pace inside `goal`'s range, otherwise nil
    /// (the goal's default pace).
    public static func validWeeklyChange(_ change: Double?, goal: String) -> Double? {
        guard let change, change.isFinite, let range = weeklyChangeRange(goal: goal), range.contains(change) else { return nil }
        return change
    }

    public let weightTerm: Double
    public let heightTerm: Double
    public let ageTerm: Double
    public let sexOffset: Int
    public let activityMultiplier: Double
    public let adjustment: Int
    public let resting: Double
    public var roundedResting: Int { Int(resting.rounded()) }
    public let maintenance: Int
    public let unclampedTarget: Int
    public let target: Int
    public let minimum: Int
    public var isClamped: Bool { target > unclampedTarget }

    public init(weightKg: Double, heightCm: Double, age: Int, sexOffset: Int,
                activityMultiplier: Double, adjustment: Int, minimum: Int = Self.minimumGoal) {
        weightTerm = 10 * weightKg
        heightTerm = 6.25 * heightCm
        ageTerm = -5 * Double(age)
        self.sexOffset = sexOffset
        self.activityMultiplier = activityMultiplier
        self.adjustment = adjustment
        self.minimum = minimum
        resting = weightTerm + heightTerm + ageTerm + Double(sexOffset)
        maintenance = Int((resting * activityMultiplier).rounded())
        unclampedTarget = maintenance + adjustment
        target = max(minimum, unclampedTarget)
    }

    /// Raw enum values are shared with the diary; invalid profiles are never guessed.
    public static func storedProfile(gender: String, birthYear: Int, heightCm: Double, weightKg: Double,
                                     activity: String, goal: String, year: Int) -> Self? {
        guard let offset = ["male": 5, "female": -161][gender],
              let multiplier = ["sedentary": 1.2, "light": 1.375, "moderate": 1.55, "active": 1.725][activity],
              let adjustment = ["lose": -500, "maintain": 0, "gain": 300][goal],
              heightCm.isFinite, weightKg.isFinite, (0...1000).contains(heightCm), (0...10000).contains(weightKg), (0...10000).contains(birthYear), (0...10000).contains(year) else { return nil }
        return Self(weightKg: weightKg, heightCm: heightCm, age: year - birthYear,
                    sexOffset: offset, activityMultiplier: multiplier, adjustment: adjustment)
    }
}
