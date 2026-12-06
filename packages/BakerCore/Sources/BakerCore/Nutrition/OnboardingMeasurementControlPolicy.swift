import Foundation

/// The About you controls: the birth-year wheel and the height and weight
/// rulers. Their ranges sit inside ``OnboardingDraft``'s validation ranges, so
/// every value the controls can show is one the draft accepts.
public enum OnboardingMeasurementControlPolicy {
    /// The wheel's years, as the prototype draws them.
    public static let birthYearWheelRange = 1935...2010
    /// Height on the ruler, in whole centimetres.
    public static let heightRangeCm = 100.0...250.0
    public static let heightStepCm = 1.0
    /// Weight on the ruler, in tenths of a kilogram.
    public static let weightRangeKg = 30.0...300.0
    public static let weightStepKg = 0.1
    /// Both rulers label a major tick every ten steps.
    public static let rulerMajorEvery = 10

    /// The wheel's years for this draft: the prototype's range, widened to keep a
    /// later year the draft already holds (from an unfinished profile) reachable.
    public static func birthYears(for draft: OnboardingDraft) -> ClosedRange<Int> {
        let year = birthYearValue(draft)
        return min(birthYearWheelRange.lowerBound, year)...max(birthYearWheelRange.upperBound, year)
    }

    public static func birthYearValue(_ draft: OnboardingDraft) -> Int {
        clamp(draft.birthYear, to: OnboardingDraft.birthYearRange)
    }

    public static func heightValue(_ draft: OnboardingDraft) -> Double {
        normalizedHeightCm(draft.heightCm ?? OnboardingDraft.defaultHeightCm)
    }

    public static func weightValue(_ draft: OnboardingDraft) -> Double {
        normalizedWeightKg(draft.weightKg ?? OnboardingDraft.defaultWeightKg)
    }

    public static func normalizedHeightCm(_ value: Double) -> Double {
        rounded(value, step: heightStepCm, range: heightRangeCm)
    }

    public static func normalizedWeightKg(_ value: Double) -> Double {
        rounded(value, step: weightStepKg, range: weightRangeKg)
    }

    /// Fills missing body values with the defaults and brings held ones onto the
    /// rulers, so the draft saves exactly what the screen shows.
    public static func ensureBodyDefaults(_ draft: inout OnboardingDraft) {
        draft.setHeightCm(heightValue(draft))
        draft.setWeightKg(weightValue(draft))
    }

    private static func rounded(_ value: Double, step: Double, range: ClosedRange<Double>) -> Double {
        // Round on whole steps, then back to the step's decimals, so 0.1 steps
        // give 70.3 rather than 70.30000000000001.
        let steps = (value / step).rounded()
        let decimals = pow(10, max(0, -log10(step)).rounded(.up))
        let roundedValue = (steps * step * decimals).rounded() / decimals
        return min(max(roundedValue, range.lowerBound), range.upperBound)
    }

    private static func clamp(_ value: Int, to range: ClosedRange<Int>) -> Int {
        min(max(value, range.lowerBound), range.upperBound)
    }
}
