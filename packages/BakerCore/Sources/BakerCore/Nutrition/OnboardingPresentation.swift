import Foundation
import BakerNutrition

/// What the four onboarding screens show, computed from the draft and the
/// shipped energy maths. Views only draw these values.
enum OnboardingPresentation {
    /// The slowest pace the scale offers, in kilograms a week.
    static let minimumPaceKg = EnergyGoalTerms.minimumWeeklyChangeKg
    /// The pace scale's step: a hundredth of a kilogram, shown with two decimals.
    static let paceStepKg = 0.01

    /// The pace scale per goal, in kilograms a week. Keep has no pace. The upper
    /// bounds are the validation policy's, so every pace on the scale can finish.
    static func paceRange(for goal: Goal) -> ClosedRange<Double>? {
        switch goal {
        case .lose: return minimumPaceKg...GoalValidationPolicy.maxSustainableWeeklyLossKg
        case .gain: return minimumPaceKg...GoalValidationPolicy.maxSustainableWeeklyGainKg
        case .maintain: return nil
        }
    }

    /// Marked days on an activity card: none, two, four or six of seven.
    static func activeDays(_ level: ActivityLevel) -> Int {
        switch level {
        case .sedentary: return 0
        case .light: return 2
        case .moderate: return 4
        case .active: return 6
        }
    }

    /// Calories with a true minus or a plus: `−500`, `+300`, `0`.
    static func signedKcal(_ value: Int, formatter: NutritionFormatter = NutritionFormatter()) -> String {
        value == 0 ? "0" : (value < 0 ? "\u{2212}" : "+") + formatter.integer(abs(value))
    }

    /// The pace as the scale shows it: `0.5`, `0.25`, `1`.
    static func paceText(_ pace: Double, formatter: NutritionFormatter = NutritionFormatter()) -> String {
        formatter.number(abs(pace))
    }

    /// The projection's end date, day then short month: `24 Jan`.
    static func dateLabel(_ date: Date, calendar: Calendar = .current) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_GB")
        format.calendar = calendar
        format.timeZone = calendar.timeZone
        format.dateFormat = "d MMM"
        return format.string(from: date)
    }

    /// The target reveal counts up for one second after 160 ms, easing out
    /// (quartic), and rests on the exact target.
    static let revealDelay = 0.16
    static let revealDuration = 1.0
    static func revealValue(target: Int, elapsed: Double) -> Int {
        let t = min(1, max(0, (elapsed - revealDelay) / revealDuration))
        return Int((Double(target) * (1 - pow(1 - t, 4))).rounded())
    }

    enum BlockKind: Equatable { case rest, activity, goal, target }
    enum SegmentStyle: Equatable { case rest, ghost, activity, cut, target, raise }

    struct Segment: Equatable {
        let style: SegmentStyle
        /// Fractions of the track width.
        let start: Double
        let end: Double
        /// When the bar starts growing, in seconds after the screen appears.
        let delay: Double
    }

    struct Block: Equatable {
        let kind: BlockKind
        let segments: [Segment]
        let value: String
        let spokenKey: String
        let spokenValues: [String: String]
    }

    /// Rest, times activity, plus or minus the goal, equals the target, as bars on
    /// one scale (104% of the largest term). A goal of Keep has no goal row. A
    /// target held at the floor draws the lift from the unclamped target.
    static func blocks(_ terms: EnergyGoalTerms, formatter: NutritionFormatter = NutritionFormatter()) -> [Block] {
        let rest = terms.roundedResting, day = terms.maintenance, raw = terms.unclampedTarget, target = terms.target
        let scale = Double(max(1, day, target, raw)) * 1.04
        func f(_ value: Int) -> Double { Double(max(0, value)) / scale }
        var delay = 0.78
        func segment(_ style: SegmentStyle, _ start: Int, _ end: Int) -> Segment {
            defer { delay += 0.07 }
            return Segment(style: style, start: f(start), end: f(end), delay: delay)
        }
        let multiplier = terms.activityMultiplier.formatted(.number.locale(Locale(identifier: "en_US")))
        var rows = [
            Block(kind: .rest, segments: [segment(.rest, 0, rest)], value: formatter.integer(rest),
                  spokenKey: "s9.restSpoken", spokenValues: ["value": formatter.integer(rest)]),
            Block(kind: .activity, segments: [segment(.ghost, 0, rest), segment(.activity, rest, day)], value: "×" + multiplier,
                  spokenKey: "s9.activitySpoken", spokenValues: ["multiplier": multiplier, "value": formatter.integer(day)]),
        ]
        if terms.adjustment != 0 {
            let low = min(day, raw)
            rows.append(Block(kind: .goal, segments: [segment(.ghost, 0, low), segment(terms.adjustment < 0 ? .cut : .activity, low, low + abs(terms.adjustment))],
                              value: signedKcal(terms.adjustment, formatter: formatter),
                              spokenKey: terms.adjustment < 0 ? "s9.minusSpoken" : "s9.plusSpoken",
                              spokenValues: ["value": formatter.integer(abs(terms.adjustment))]))
        }
        let targetSegments = terms.isClamped ? [segment(.target, 0, raw), segment(.raise, raw, target)] : [segment(.target, 0, target)]
        rows.append(Block(kind: .target, segments: targetSegments, value: formatter.integer(target),
                          spokenKey: terms.isClamped ? "s9.targetFloorSpoken" : "s9.targetRowSpoken",
                          spokenValues: ["value": formatter.integer(target), "floor": formatter.integer(terms.minimum)]))
        return rows
    }
}
