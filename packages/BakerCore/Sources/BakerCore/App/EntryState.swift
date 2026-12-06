import Foundation
import BakerNutrition

// MARK: - D1 · Skip to Ready as a pure logger

/// Ready's Start (08) writes this ledger preference and saves no profile. The preference travels
/// in backups; a restored profile always wins over a nil local one, so Restore after Skip adopts it.
public enum OnboardingSkip {
    public static let preferenceKey = "onboarding"
    public static let skipped = "skipped"
}

public extension Profile {
    /// Whether this profile carries a reference target: setup finished and saved a daily goal.
    var hasReferenceTarget: Bool { onboardingComplete && calorieGoal > 0 }

    /// What a skipped diary composes its days with, in memory only: no body, no goal, so
    /// `hasReferenceTarget` is false. It is never saved and never shown as data.
    static let withoutReference = Profile(
        id: "", name: "", gender: .male, birthYear: 0, heightCm: 0, weightKg: 0,
        activityLevel: .sedentary, goal: .maintain, calorieGoal: 0, proteinGoal: 0, carbsGoal: 0,
        fatGoal: 0, onboardingComplete: false, theme: .system
    )
}

public extension Profile {
    /// The weight a weigh-in just typed: the newest entry's kg, by when it was written. The weigh-in
    /// sheet writes only `weightEntries`, so on a skipped diary `weightKg` stays 0. Nil when none.
    var newestWeighInKg: Double? {
        guard let kg = weightEntries?.max(by: { $0.updatedAt < $1.updatedAt })?.kg, kg > 0 else { return nil }
        return kg
    }
}

public extension Optional where Wrapped == Profile {
    /// The one check every reader routes through (D1): no profile (setup skipped) or no goal
    /// means no target line, no "over", no target context and no weight trend.
    var hasReferenceTarget: Bool { self?.hasReferenceTarget ?? false }
}

// MARK: - D8 · Pace Floor (05)

/// Floor's Keep: a pace on the scale and the target the calculator gives for it.
public struct PaceFloorKeep: Equatable, Sendable {
    public let paceKg: Double
    public let target: Int
}

public enum PaceFloor {
    /// True when the floor holds the target: the calculated target is below the minimum and only
    /// the clamp keeps it there. Floor (05) shows only then.
    public static func holds(_ input: CalorieInput, currentYear: Int = NutritionCalendar.currentGregorianYear()) -> Bool {
        NutritionGoalCalculator.terms(input: input, currentYear: currentYear).isClamped
    }

    /// The fastest pace on the scale's steps whose own calculated target is still at least the
    /// floor, with that target, found by running the calculator over the steps. Nil when even the
    /// smallest step breaks the floor (maintenance at or below it): Floor then offers only Change pace.
    public static func keep(for input: CalorieInput, currentYear: Int = NutritionCalendar.currentGregorianYear()) -> PaceFloorKeep? {
        // Only a deficit lowers the target with pace; Keep and Gain held at the floor have no slower step.
        guard input.goal == .lose, let range = OnboardingPresentation.paceRange(for: .lose) else { return nil }
        let step = OnboardingPresentation.paceStepKg
        let steps = Int(((range.upperBound - range.lowerBound) / step).rounded())
        for index in stride(from: steps, through: 0, by: -1) {
            let pace = ((range.lowerBound + Double(index) * step) * 100).rounded() / 100
            var candidate = input
            candidate.weeklyChangeOverride = -pace
            let terms = NutritionGoalCalculator.terms(input: candidate, currentYear: currentYear)
            if !terms.isClamped { return PaceFloorKeep(paceKg: pace, target: terms.target) }
        }
        return nil
    }
}

// MARK: - Setup steps (02–07)

/// The setup screens a user sees, mapped onto the `OnboardingRoute` cases that dev routes, tests
/// and drafts use. Ready (08) is where Skip lands, not a step.
enum NativeOnboardingStep: Int, CaseIterable {
    case aboutYou = 1
    case activity
    case pace
    case floor
    case outlook
    case reference

    static func step(for route: OnboardingRoute) -> NativeOnboardingStep? {
        switch route {
        case .gender, .birthYear, .body: return .aboutYou
        case .activity: return .activity
        case .goal: return .pace
        case .goalValidation: return .floor
        case .progressProjection: return .outlook
        case .summary: return .reference
        case .ready: return nil
        }
    }

    /// Filled segments of the four-part step bar: Floor, Outlook and Reference all close step 4.
    var progress: Int { min(rawValue, 4) }

    /// Routes whose draft fields must be valid before this step can advance.
    var routes: [OnboardingRoute] {
        switch self {
        case .aboutYou: return [.gender, .birthYear, .body]
        case .activity: return [.activity]
        case .pace, .floor: return [.goal]
        case .outlook, .reference: return [.summary]
        }
    }

    /// The route pushed when this step advances; nil saves the target. Floor comes only when the
    /// floor holds the draft's target (D8); Keep has no projection to show.
    func next(for draft: OnboardingDraft, currentYear: Int = NutritionCalendar.currentGregorianYear()) -> OnboardingRoute? {
        switch self {
        case .aboutYou: return .activity
        case .activity: return .goal
        case .pace:
            if let input = draft.calorieInput, PaceFloor.holds(input, currentYear: currentYear) { return .goalValidation }
            return Self.afterFloor(draft)
        case .floor: return Self.afterFloor(draft)
        case .outlook: return .summary
        case .reference: return nil
        }
    }

    private static func afterFloor(_ draft: OnboardingDraft) -> OnboardingRoute {
        draft.goal == .maintain ? .summary : .progressProjection
    }

    /// The onboarding stack's path from Welcome to `route`: the route each earlier screen pushes,
    /// then `route`. A DEBUG route opens with this stack, so it has the real flow's back button.
    /// Floor is on the path only to itself; Ready is reached by Skip from About you.
    static func path(to route: OnboardingRoute) -> [OnboardingRoute] {
        guard let target = step(for: route) else { return [.gender, route] }
        let earlier: [OnboardingRoute] = [.gender, .activity, .goal, .progressProjection]
        return earlier.filter { (step(for: $0)?.rawValue ?? 0) < target.rawValue } + [route]
    }
}
