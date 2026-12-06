import BakerLedger
import SwiftUI

/// Against last time on the finish screen: one grouped card, a row per exercise ranked by its climb.
struct TrainingReviewClimb: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var type
    let workout: TrainingWorkout
    let history: [TrainingWorkout]
    let unit: TrainingWeightUnit
    var body: some View {
        let palette = scheme == .dark ? BakerColors.dark : BakerColors.light
        let previous = TrainingComparison.previous(to: workout, in: history)
        let rows = TrainingComparison.climb(workout, history: history).reversed()
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, movement in
                let last = TrainingComparison.sets(for: movement, in: previous, workout: workout)
                let totals = TrainingComparison.totals(movement: movement, last: last, unit: unit)
                let baseline = totals.total - totals.difference
                let fraction = baseline > 0 ? totals.difference / baseline : 0
                let change = TrainingDelta(fraction: movement.exercise.mode == .assisted ? -fraction : fraction)
                let text = last.isEmpty || baseline <= 0 ? trainingText("firstSession")
                    : TrainingDelta(fraction: fraction).signedText
                if index > 0 { Rectangle().fill(palette.hairline.color).frame(height: 0.5) }
                (type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))) {
                    VStack(alignment: .leading, spacing: 7) {
                        Text(movement.exercise.name).bakerType(BakerType.bodyMedium)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    Text(text).bakerType(BakerType.body.weight(change.improved && !last.isEmpty ? 500 : 400)).monospacedDigit()
                        .foregroundStyle(change.improved && !last.isEmpty ? palette.ink.color : palette.ink2.color)
                        .frame(minWidth: 56, alignment: .trailing)
                }
                .padding(.horizontal, 16).padding(.vertical, 10)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(BakerLocalization().text("training.climbSpoken", values: ["name": movement.exercise.name, "change": text]))
            }
        }
        .bakerGroupCard()
        .accessibilityElement(children: .contain).accessibilityIdentifier("training-review-climb")
    }
}
