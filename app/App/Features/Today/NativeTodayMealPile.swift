import SwiftUI

struct NativeMealRow: View {
    let meal: Meal
    let palette: BakerPalette
    let formatter: NutritionFormatter
    /// When another row of the day has a photo, a row without one keeps the photo's slot so names align.
    var alignsWithPhotos = false
    @Environment(\.dynamicTypeSize) private var type

    static func time(_ meal: Meal) -> String {
        EntryTimestampFormatter.clockString(for: meal.createdAt) ?? meal.portionDescription
    }

    var body: some View {
        let layout = type.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 6))
        layout {
            if meal.photoURL != nil {
                NativeMealThumbnail(meal: meal)
            } else if alignsWithPhotos && !type.isAccessibilitySize {
                Color.clear.frame(width: 36, height: 36).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(meal.name).bakerType(BakerType.bodyMedium)
                    .fixedSize(horizontal: false, vertical: true)
                Text([EntryTimestampFormatter.clockString(for: meal.createdAt), meal.portionDescription]
                    .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                    .bakerType(BakerType.foot).foregroundStyle(palette.ink2.color)
            }
            if !type.isAccessibilitySize { Spacer(minLength: 4) }
            HStack(spacing: 6) {
                Text(formatter.calories(meal.totals.calories)).bakerType(BakerType.bodyMedium.weight(600))
                    .monospacedDigit().fixedSize()
                Image(systemName: "chevron.right").font(.footnote)
                    .foregroundStyle(palette.ink3.color).accessibilityHidden(true)
            }
        }
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .foregroundStyle(palette.ink.color).contentShape(Rectangle())
    }
}
