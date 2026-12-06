import SwiftUI
import BakerNutrition

struct NativeNutrientsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type

    let day: String
    let summary: DayNutrientSummary
    let palette: BakerPalette
    let l10n: BakerLocalization
    let formatter: NutritionFormatter

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                if summary.entries == 0 {
                    Text(l10n.text("s3.empty")).bakerType(BakerType.body)
                        .foregroundStyle(palette.ink2.color)
                        .frame(maxWidth: .infinity)
                } else {
                    ForEach(DayNutrientGroup.allCases, id: \.self) { group in
                        VStack(alignment: .leading, spacing: 8) {
                            BakerSectionHeader(l10n.text("nutrients.\(group.rawValue)"))
                            VStack(spacing: 0) {
                                ForEach(group.nutrients, id: \.self) { key in
                                    if key != group.nutrients.first { YouDivider(inset: 16) }
                                    row(key)
                                }
                            }
                            .bakerGroupCard()
                        }
                    }
                }
            }
            .padding(BakerSpacing.screen)
        }
        .foregroundStyle(palette.textPrimary.color)
        .bakerPaperGround()
        .presentationDragIndicator(.visible)
        .bakerReadOnlySheetChrome(title: l10n.text("nutrients.title"), doneIdentifier: "native-nutrients-close")
    }

    private var header: some View {
        let energy = summary.row(.energy)
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
        return VStack(spacing: 12) {
            layout {
                VStack(alignment: .leading, spacing: 4) {
                    Text(l10n.text("s3.kcal", values: ["count": formatter.calories(summary.logged.calories)]))
                        .bakerType(BakerType.heroCompact).monospacedDigit()
                    Text(l10n.text("feToday.nutrientDate", values: [
                        "date": YouFormat.dayMonth(day), "known": formatter.integer(energy.known),
                        "total": formatter.integer(summary.entries)
                    ]))
                    .bakerType(BakerType.foot).monospacedDigit().foregroundStyle(palette.ink2.color)
                }
                if !type.isAccessibilitySize { Spacer() }
                if summary.logged.protein + summary.logged.carbs + summary.logged.fat > 0 {
                    BakerMacroSquare(protein: summary.logged.protein, carbs: summary.logged.carbs,
                                     fat: summary.logged.fat, seamColor: palette.surfaceCard.color)
                        .frame(width: 64, height: 64)
                }
            }
            Divider()
            TodayMacroGrid(protein: summary.logged.protein, carbs: summary.logged.carbs, fat: summary.logged.fat,
                           palette: palette, formatter: formatter, l10n: l10n)
        }
        .padding(BakerSpacing.screen).bakerGroupCard()
    }

    private func row(_ key: NutrientKey) -> some View {
        let row = summary.row(key)
        let name = l10n.text("nutrient.\(key.rawValue)")
        let layout = type.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
        return layout {
            Text(name).bakerType(BakerType.body)
            if !type.isAccessibilitySize { Spacer(minLength: 0) }
            VStack(alignment: type.isAccessibilitySize ? .leading : .trailing, spacing: 2) { reading(row) }
            .monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16).padding(.vertical, 10)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(row.spokenValue(formatter, l10n: l10n))
        .accessibilityHint(row.state == .partial ? "" : l10n.text("nutrients.coverage", values: [
            "known": formatter.integer(row.known), "total": formatter.integer(row.total)
        ]))
        .accessibilityIdentifier("native-nutrient-\(key.rawValue)")
    }

    @ViewBuilder private func reading(_ row: DayNutrientSummary.Row) -> some View {
        Text(row.value(formatter)).bakerType(BakerType.bodyMedium.weight(600))
        Text(verbatim: "\(formatter.integer(row.known))/\(formatter.integer(row.total))")
            .bakerType(BakerType.foot).foregroundStyle(palette.ink3.color)
    }
}

struct TodayMacroGrid: View {
    let protein: Double
    let carbs: Double
    let fat: Double
    let palette: BakerPalette
    let formatter: NutritionFormatter
    let l10n: BakerLocalization
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 8))
        layout {
            column(protein, "today.protein")
            separator
            column(carbs, "today.carbs")
            separator
            column(fat, "today.fat")
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var separator: some View {
        if type.isAccessibilitySize {
            Rectangle().fill(palette.rule.color).frame(height: 0.5)
        } else {
            Rectangle().fill(palette.rule.color).frame(width: 0.5)
        }
    }

    private func column(_ amount: Double, _ key: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(l10n.text("log.grams", values: ["grams": formatter.macroAmount(amount)]))
                .bakerType(BakerType.bodyMedium.weight(600))
            Text(l10n.text(key)).bakerType(BakerType.foot).foregroundStyle(palette.ink3.color)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
