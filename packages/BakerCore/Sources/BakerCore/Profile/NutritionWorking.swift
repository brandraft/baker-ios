import Foundation
import BakerNutrition

public struct NutritionWorkingLine: Equatable, Identifiable, Sendable {
    public enum Kind: String, Sendable { case rest, day, goal, floor }
    public var id: String { kind.rawValue }
    public let kind: Kind
    public let expression: String
    public let value: Int
    public let label: String
}
public enum NutritionWorking {
    public static func provenance(profile: Profile, currentYear: Int, goalTitle: String,
                                  l10n: BakerLocalization, formatter: NutritionFormatter) -> String {
        guard profile.calorieTargetCustomised == true else { return l10n.text("you.targetSource") }
        let input = CalorieInput(profile: profile)
        let suggested = profile.suggestedCalorieGoal ?? NutritionGoalCalculator.calculate(input: input, currentYear: currentYear).calorieGoal
        return l10n.text("you.customSource", values: ["target": formatter.integer(profile.calorieGoal),
                                                     "suggested": formatter.integer(suggested), "goal": goalTitle.lowercased()])
    }

    public static func lines(draft: OnboardingDraft, route: OnboardingRoute, currentYear: Int,
                             l10n: BakerLocalization = BakerLocalization(), formatter: NutritionFormatter = NutritionFormatter()) -> [NutritionWorkingLine] {
        guard let gender = draft.gender, let height = draft.heightCm, let weight = draft.weightKg else { return [] }
        var input = CalorieInput(gender: gender, birthYear: draft.birthYear, heightCm: height, weightKg: weight,
                                activityLevel: draft.activityLevel ?? .sedentary, goal: draft.goal ?? .maintain)
        input.weeklyChangeOverride = draft.calorieInput?.weeklyChangeOverride
        let count = route == .gender || route == .birthYear || route == .body || draft.activityLevel == nil ? 1 : draft.goal != nil ? 3 : 2
        return lines(input: input, currentYear: currentYear, count: count, l10n: l10n, formatter: formatter)
    }

    public static func lines(input: CalorieInput, currentYear: Int, count: Int = 3,
                             l10n: BakerLocalization = BakerLocalization(), formatter: NutritionFormatter = NutritionFormatter()) -> [NutritionWorkingLine] {
        let terms = NutritionGoalCalculator.terms(input: input, currentYear: currentYear)
        let sex = terms.sexOffset >= 0 ? "+ \(terms.sexOffset)" : "− \(abs(terms.sexOffset))"
        let body = "10 × \(formatter.number(input.weightKg)) kg + 6.25 × \(formatter.number(input.heightCm)) cm − 5 × \(currentYear - input.birthYear) \(sex)"
        let activityKey = [ActivityLevel.sedentary: "onboarding.sedentary", .light: "onboarding.light", .moderate: "onboarding.moderate", .active: "onboarding.active"][input.activityLevel]!
        let goalKey = [Goal.lose: "onboarding.lose", .maintain: "onboarding.maintain", .gain: "onboarding.gain"][input.goal]!
        let sign = terms.adjustment > 0 ? "+" : terms.adjustment < 0 ? "−" : "±"
        var rows = [
            NutritionWorkingLine(kind: .rest, expression: body, value: terms.roundedResting, label: l10n.text("working.rest")),
            NutritionWorkingLine(kind: .day, expression: "× \(terms.activityMultiplier) \(l10n.text(activityKey).lowercased())", value: terms.maintenance, label: l10n.text("working.day")),
            NutritionWorkingLine(kind: .goal, expression: "\(sign) \(abs(terms.adjustment)) \(l10n.text(goalKey).lowercased())", value: terms.unclampedTarget, label: l10n.text("working.target"))
        ]
        rows = Array(rows.prefix(count))
        if count >= 3 && terms.isClamped {
            rows.append(NutritionWorkingLine(kind: .floor, expression: l10n.text("working.floor", values: ["count": formatter.integer(terms.minimum)]), value: terms.target, label: l10n.text("working.target")))
        }
        return rows
    }
}

/// How a daily target is built, drawn on You and in Edit: rest, × activity, ± goal, = target,
/// each as a block on one shared scale, plus the same equation folded into a line of chips.
public struct TargetBreakdown: Equatable, Sendable {
    public enum Row: String, Sendable { case rest, act, goal, tgt }
    public enum BarStyle: String, Sendable { case rest, ghost, act, cut, tgt, raise }
    public struct Bar: Equatable, Sendable {
        public let style: BarStyle
        /// Fractions of the block track, 0...1.
        public let start: Double
        public let width: Double
    }
    public struct Block: Equatable, Identifiable, Sendable {
        public var id: Row { row }
        public let row: Row
        public let bars: [Bar]
        public let value: String
        public let accessibilityLabel: String
    }
    public enum Chip: Equatable, Sendable {
        case rest(String), activity(String), goal(sign: String, amount: String), floor(String)
    }

    public let terms: EnergyGoalTerms
    public let goal: Goal
    public let activityLevel: ActivityLevel
    public let customTarget: Int?
    public var isCustom: Bool { customTarget != nil }
    public var target: Int { customTarget ?? terms.target }
    /// The floor lifted the calculation, and nothing replaced it.
    public var showsFloorLift: Bool { terms.isClamped && !isCustom }

    public init(input: CalorieInput, currentYear: Int, customTarget: Int?) {
        terms = NutritionGoalCalculator.terms(input: input, currentYear: currentYear)
        goal = input.goal
        activityLevel = input.activityLevel
        self.customTarget = customTarget
    }

    public static func multiplier(_ value: Double) -> String {
        var text = String(format: "%.3f", value)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }

    public func blocks(l10n: BakerLocalization = BakerLocalization(), formatter: NutritionFormatter = NutritionFormatter()) -> [Block] {
        let rest = Double(terms.roundedResting), day = Double(terms.maintenance), raw = Double(terms.unclampedTarget)
        let scale = max(day, Double(target), raw) * 1.04
        func f(_ value: Double) -> Double { scale > 0 ? max(0, value) / scale : 0 }
        let x = Self.multiplier(terms.activityMultiplier)
        var rows = [
            Block(row: .rest, bars: [Bar(style: .rest, start: 0, width: f(rest))], value: formatter.integer(terms.roundedResting),
                  accessibilityLabel: l10n.text("s10.blockRest", values: ["kcal": formatter.integer(terms.roundedResting)])),
            Block(row: .act, bars: [Bar(style: .ghost, start: 0, width: f(rest)), Bar(style: .act, start: f(rest), width: f(day - rest))],
                  value: "×" + x, accessibilityLabel: l10n.text("s10.blockActivity", values: ["x": x, "kcal": formatter.integer(terms.maintenance)]))
        ]
        if terms.adjustment != 0 {
            let low = min(day, raw), amount = abs(terms.adjustment)
            rows.append(Block(row: .goal, bars: [Bar(style: .ghost, start: 0, width: f(low)),
                                                 Bar(style: terms.adjustment < 0 ? .cut : .act, start: f(low), width: f(Double(amount)))],
                              value: (terms.adjustment < 0 ? "\u{2212}" : "+") + formatter.integer(amount),
                              accessibilityLabel: l10n.text(terms.adjustment < 0 ? "s10.blockMinus" : "s10.blockPlus", values: ["kcal": formatter.integer(amount)])))
        }
        let bars = showsFloorLift
            ? [Bar(style: .tgt, start: 0, width: f(raw)), Bar(style: .raise, start: f(raw), width: f(Double(terms.minimum) - raw))]
            : [Bar(style: .tgt, start: 0, width: f(Double(target)))]
        var label = l10n.text("s10.blockTarget", values: ["kcal": formatter.integer(target)])
        if terms.isClamped { label += l10n.text("s10.blockFloor", values: ["kcal": formatter.integer(terms.minimum)]) }
        if isCustom { label += l10n.text("s10.blockMine") }
        rows.append(Block(row: .tgt, bars: bars, value: formatter.integer(target), accessibilityLabel: label))
        return rows
    }

    public func chips(formatter: NutritionFormatter = NutritionFormatter()) -> [Chip] {
        var chips: [Chip] = [.rest(formatter.integer(terms.roundedResting)), .activity(Self.multiplier(terms.activityMultiplier))]
        if terms.adjustment != 0 {
            chips.append(.goal(sign: terms.adjustment < 0 ? "\u{2212}" : "+", amount: formatter.integer(abs(terms.adjustment))))
        }
        if showsFloorLift { chips.append(.floor(formatter.integer(terms.minimum))) }
        return chips
    }

    public func equationAccessibility(l10n: BakerLocalization = BakerLocalization(), formatter: NutritionFormatter = NutritionFormatter()) -> String {
        var text = l10n.text("s10.eqRest", values: ["kcal": formatter.integer(terms.roundedResting), "x": Self.multiplier(terms.activityMultiplier)])
        if terms.adjustment != 0 {
            text += l10n.text("s10.eqGoal", values: ["signed": (terms.adjustment < 0 ? "\u{2212}" : "+") + formatter.integer(abs(terms.adjustment))])
        }
        if isCustom { text += ", " + l10n.text("s10.setByYou") + " " + formatter.integer(target) }
        return text
    }
}
