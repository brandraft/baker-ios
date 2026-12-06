import SwiftUI
import BakerLedger

struct YouEquation: View {
    let breakdown: TargetBreakdown
    let formatter: NutritionFormatter
    let l10n: BakerLocalization

    var body: some View {
        let terms = breakdown.terms
        let adjustment = (terms.adjustment < 0 ? " − " : " + ") + formatter.integer(abs(terms.adjustment))
        let equation = formatter.integer(terms.roundedResting) + " × " + TargetBreakdown.multiplier(terms.activityMultiplier)
            + adjustment + " = " + formatter.integer(terms.unclampedTarget)
        VStack(alignment: .leading, spacing: 2) {
            // A custom reference shows the calculated one as the alternative, not as its own maths (P6).
            Text(breakdown.isCustom ? l10n.text("fe.calculatedAlternative", values: ["equation": equation]) : equation)
            if terms.isClamped {
                Text(l10n.text("working.floor", values: ["count": formatter.integer(terms.minimum)]))
            }
        }
        .bakerType(BakerType.metadataItalic).monospacedDigit()
        .foregroundStyle(BakerSemanticColor.secondaryLabel.color)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(breakdown.equationAccessibility(formatter: formatter))
    }
}

/// The smoothed weight trend and the last point in the selected range.
struct NativeWeightTrend: View {
    let layout: WeightChartLayout
    let l10n: BakerLocalization
    var body: some View {
        GeometryReader { geo in
            let points = layout.points.map {
                CGPoint(x: $0.x * geo.size.width / layout.width, y: $0.trendY * geo.size.height / layout.height)
            }
            ZStack(alignment: .topLeading) {
                YouSmoothPath.path(points).stroke(BakerSemanticColor.primaryLabel.color,
                                                  style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                if let last = points.last {
                    Circle().fill(BakerSemanticColor.primaryLabel.color).frame(width: 7, height: 7).position(last)
                }
            }
        }
        .frame(height: 78)
        .accessibilityElement(children: .ignore).accessibilityLabel(layout.accessibilityLabel(l10n: l10n))
        .accessibilityIdentifier("native-profile-weight-chart")
    }
}

/// A smooth path through points (Catmull-Rom as cubic Béziers), as `youSmooth` draws it.
enum YouSmoothPath {
    static func path(_ points: [CGPoint]) -> Path {
        var path = Path()
        for (i, p) in points.enumerated() {
            if i == 0 { path.move(to: p); continue }
            let p0 = i >= 2 ? points[i - 2] : points[i - 1], p1 = points[i - 1], p3 = i + 1 < points.count ? points[i + 1] : p
            let c1 = CGPoint(x: p1.x + (p.x - p0.x) / 6, y: p1.y + (p.y - p0.y) / 6)
            let c2 = CGPoint(x: p.x - (p3.x - p1.x) / 6, y: p.y - (p3.y - p1.y) / 6)
            path.addCurve(to: p, control1: c1, control2: c2)
        }
        return path
    }
}

/// The weigh-in sheet's chart: the last six weigh-ins, and the selected day's reading in ink.
struct NativeWeighInChart: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let preview: WeighInPreview
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = scheme == .dark ? BakerColors.dark : BakerColors.light
        GeometryReader { geo in
            let sx = geo.size.width / preview.width, sy = geo.size.height / preview.height
            let past = preview.past.map { CGPoint(x: $0.x * sx, y: $0.y * sy) }
            let now = CGPoint(x: preview.selected.x * sx, y: preview.selected.y * sy)
            ZStack(alignment: .topLeading) {
                YouSmoothPath.path(past).stroke(palette.textTertiary.color, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                ForEach(Array(preview.past.enumerated()), id: \.offset) { index, point in
                    Circle().fill(palette.textPrimary.color.opacity(index == preview.past.count - 1 ? 1 : 0.32))
                        .frame(width: 7, height: 7).position(x: point.x * sx, y: point.y * sy)
                    if !typeSize.isAccessibilitySize {
                        Text(point.label).bakerType(BakerType.cap).foregroundStyle(palette.textTertiary.color).fixedSize()
                            .position(x: point.x * sx, y: (preview.height - 8) * sy)
                    }
                }
                if let last = past.last {
                    Path { p in p.move(to: last); p.addLine(to: now) }
                        .stroke(palette.ink.color, style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [2, 5]))
                }
                Circle().fill(palette.ink.color).frame(width: 14, height: 14)
                    .overlay { Circle().strokeBorder(palette.background.color, lineWidth: 3).padding(-3) }
                    .position(now)
                if !typeSize.isAccessibilitySize {
                    Text(preview.selected.label).bakerType(BakerType.cap).fontWeight(.semibold).foregroundStyle(palette.ink.color).fixedSize()
                        .position(x: now.x, y: (preview.height - 8) * sy)
                }
            }
        }
        .frame(height: 150)
        .accessibilityHidden(true)
        if typeSize.isAccessibilitySize, let first = preview.past.first {
            HStack {
                Text(first.label).foregroundStyle(palette.textSecondary.color)
                Spacer()
                Text(preview.selected.label).foregroundStyle(palette.ink.color)
            }.bakerType(BakerType.cap)
        }
    }
}

/// November of training: a small dot a day, a filled dot for a training day, a half-filled ring while
/// today's session is under way, an outline for days still ahead.
struct NativeTrainingMonth: View {
    @Environment(\.locale) private var locale
    let month: TrainingMonth
    let l10n: BakerLocalization
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = scheme == .dark ? BakerColors.dark : BakerColors.light
        let weekdays = YouFormat.calendar(locale).veryShortStandaloneWeekdaySymbols
        let mondayFirst = Array(weekdays.dropFirst()) + weekdays.prefix(1)
        let columns = Array(repeating: GridItem(.flexible(), spacing: 0), count: 7)
        LazyVGrid(columns: columns, spacing: 2) {
            ForEach(Array(mondayFirst.enumerated()), id: \.offset) { _, initial in
                Text(String(initial)).bakerType(BakerType.foot).fontWeight(.medium).foregroundStyle(palette.textTertiary.color)
                    .padding(.bottom, 6).accessibilityHidden(true)
            }
            ForEach(0..<month.leadingBlanks, id: \.self) { _ in Color.clear.frame(height: 28).accessibilityHidden(true) }
            ForEach(month.cells) { cell in
                dot(cell.state, palette).frame(height: 28)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(cell.accessibilityLabel)
            }
        }
    }

    @ViewBuilder private func dot(_ state: TrainingMonth.State, _ palette: BakerPalette) -> some View {
        switch state {
        case .rest: Circle().fill(palette.fill2.color).frame(width: 6, height: 6)
        case .trained: Circle().fill(palette.ink.color).frame(width: 14, height: 14)
        case .underway:
            ZStack {
                GeometryReader { proxy in
                    Path { path in
                        let center = CGPoint(x: proxy.size.width / 2, y: proxy.size.height / 2)
                        path.move(to: center)
                        path.addArc(center: center, radius: min(center.x, center.y), startAngle: .degrees(-90), endAngle: .degrees(111.6), clockwise: false)
                        path.closeSubpath()
                    }.fill(palette.ink.color)
                }
                Circle().strokeBorder(palette.ink.color, lineWidth: 2)
            }
            .frame(width: 14, height: 14)
        case .today: Circle().strokeBorder(palette.ink.color, lineWidth: 2).frame(width: 14, height: 14)
        case .future: Circle().strokeBorder(palette.textTertiary.color, lineWidth: 1.2).frame(width: 6, height: 6)
        }
    }
}

struct NativeSevenDayBars: View {
    @Environment(\.colorSchemeContrast) private var contrast
    let days: [CalendarLedgerDay]
    let today: String
    /// Nil on a skipped diary (D1): the bars draw with no target line.
    let target: Int?
    let palette: BakerPalette
    let l10n: BakerLocalization
    let formatter: NutritionFormatter
    var forceContrast = false
    var body: some View {
        VStack(spacing: 6) {
            Canvas { context, size in
                guard !days.isEmpty else { return }
                let scale = max(Double(target ?? 0) * 1.3, days.map(\.total).max() ?? 0, 1)
                let stride = size.width / Double(days.count)
                let width = max(1, stride - 8)
                if let target {
                    let y = size.height - Double(target) / scale * size.height
                    var targetLine = Path(); targetLine.move(to: CGPoint(x: 0, y: y)); targetLine.addLine(to: CGPoint(x: size.width, y: y))
                    context.stroke(targetLine, with: .color(palette.textPrimary.color.opacity(0.5)), lineWidth: 1)
                }
                for (index, day) in days.enumerated() {
                    let height = day.isLogged ? day.total / scale * size.height : 22
                    let rect = CGRect(x: Double(index) * stride + 4, y: size.height - height, width: width, height: height)
                    let path = Path(roundedRect: rect, cornerRadius: 5, style: .continuous)  // The prototype's 5 px bar ends.
                    if day.isLogged { context.fill(path, with: .color(day.day == today ? palette.ink.color : palette.textPrimary.color.opacity((contrast == .increased || forceContrast) ? 0.55 : 0.22))) }
                    else { context.stroke(path, with: .color(palette.textTertiary.color), style: StrokeStyle(lineWidth: 1.5, dash: [3, 3])) }
                }
            }.frame(height: 64).accessibilityHidden(true)
            HStack(spacing: 0) { ForEach(days) { day in Text(String(Int(day.day.suffix(2)) ?? 0)).bakerType(BakerType.caption).fixedSize().foregroundStyle(day.day == today ? palette.ink.color : palette.textTertiary.color).frame(maxWidth: .infinity) } }
        }.accessibilityElement(children: .ignore)
            .accessibilityLabel(days.map { day in
                YouFormat.dayMonth(day.day) + ", " + (day.isLogged ? formatter.calories(day.total) + " " + l10n.text("scale.kcal") : l10n.text("you.notLogged"))
            }.joined(separator: "; "))
    }
}
