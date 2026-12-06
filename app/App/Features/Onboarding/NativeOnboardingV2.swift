import SwiftUI
import BakerNutrition

// Setup (02–07) and Ready (08) in Framed Elements. Sizes are the gallery's, measured on the
// 393 pt phone (1 CSS px ≈ 1.636 pt); colours are FE-0's paper and ink tokens.

/// The entry screens' type beyond the shared scale.
enum EntryType {
    /// `.h-title`, 25 px: the centred step title.
    static let title = BakerTypeToken(face: .serif, size: 41, weight: 400, textStyle: .largeTitle)
    /// Ready's title, 24 px.
    static let ready = BakerTypeToken(face: .serif, size: 39, weight: 400, textStyle: .largeTitle)
    /// Outlook's projected weight, 36 px.
    static let outlook = BakerTypeToken(face: .serif, size: 59, weight: 400, textStyle: .largeTitle)
    static let rowLabel = BakerType.bodyMedium
    static let rowValue = BakerType.bodyMedium.weight(600)
    /// `.macro-ink`, 10.5 px.
    static let macro = BakerTypeToken(face: .sans, size: 17, weight: 400, textStyle: .body)
}

extension ColorScheme {
    var entryPalette: BakerPalette { self == .dark ? BakerColors.dark : BakerColors.light }
}

// MARK: - Chrome

/// Setup scrolls beneath its navigation bar. Ready centers its mark above the footer.
struct OnboardingStepScreen<Content: View, Footer: View>: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    let title: String?
    let progress: Int?
    let l10n: BakerLocalization
    let onSkip: (() -> Void)?
    /// Setup opened from the app starts here, with nothing beneath: this Back returns to the app.
    var onLeave: (() -> Void)? = nil
    @ViewBuilder let content: () -> Content
    @ViewBuilder let footer: () -> Footer

    var body: some View {
        let p = scheme.entryPalette
        Group {
            if let title {
                ScrollView {
                    VStack(alignment: .leading, spacing: BakerSpacing.screen) {
                        Text(title)
                            .bakerType(EntryType.title)
                            .foregroundStyle(p.ink.color)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.isHeader)
                        content()
                    }
                    .entryColumn().padding(.vertical, BakerSpacing.screen)
                }
            } else {
                BakerCenterField(golden: true) { content().entryColumn() }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            // The last action sits where Welcome's Begin does: its centre on 8/9 H (the gallery's
            // 69 pt above the screen's foot, 35 pt above the home-indicator inset). At accessibility
            // sizes the actions sit closer to the inset, so the field keeps the room (r2 item 9).
            footer().entryColumn().padding(.top, 8).padding(.bottom, typeSize.isAccessibilitySize ? 12 : 35)
                // Paper behind the actions, so a field that scrolls at large sizes passes under them.
                .frame(maxWidth: .infinity)
                .background { p.paper.color.ignoresSafeArea(edges: .bottom) }
        }
        .bakerPaperGround()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let onLeave {
                ToolbarItem(placement: .topBarLeading) {
                    // The system Back's glyph, matched pixel for pixel: `chevron.backward` (mirrors in
                    // right-to-left) at 17 pt light, in the label colour rather than the app's ink tint.
                    Button(action: onLeave) {
                        Image(systemName: "chevron.backward")
                            .font(.system(size: 17, weight: .light))
                            .foregroundStyle(Color(uiColor: .label))
                            .offset(y: 1.0 / 3)  // the system glyph sits one pixel lower in the glass circle
                    }
                        .accessibilityLabel(l10n.text("common.back"))
                        .accessibilityIdentifier("native-onboarding-leave")
                }
            }
            if let progress {
                ToolbarItem(placement: .principal) {
                    OnboardingStepBar(progress: progress, l10n: l10n)
                }
            }
            if let onSkip {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: onSkip) {
                        Text(l10n.text("fe.entry.skip")).foregroundStyle(Color(uiColor: .label))
                    }
                    .accessibilityIdentifier("native-onboarding-skip")
                }
            }
        }
    }
}

extension View {
    func entryColumn() -> some View {
        frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, BakerSpacing.screen)
    }

    func entryGroup() -> some View {
        padding(.horizontal, BakerSpacing.screen).padding(.vertical, 4).bakerGroupCard()
    }
}

/// The four-part hairline: one segment per step, the finished ones in ink.
struct OnboardingStepBar: View {
    @Environment(\.colorScheme) private var scheme
    let progress: Int
    let l10n: BakerLocalization

    var body: some View {
        let p = scheme.entryPalette
        HStack(spacing: 6.5) {
            ForEach(1...4, id: \.self) { step in
                Rectangle().fill(step <= progress ? p.ink.color : p.rule.color).frame(height: 3)
            }
        }
        .frame(width: 118)
        .accessibilityElement()
        .accessibilityLabel(l10n.text("v2.stepOf", values: ["step": "\(progress)", "total": "4"]))
        .accessibilityIdentifier("native-onboarding-step")
    }
}

/// A grouped row: label at the leading edge, value or sign at the trailing edge, a rule beneath
/// unless it is the last. Labels and values stack at accessibility sizes; a sign (`sign: true`,
/// a chevron or check) stays trailing beside its label, since alone on a line it reads as nothing.
struct EntryRow<Trailing: View>: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    let label: String
    var token = EntryType.rowLabel
    var last = false
    var compact = false
    var sign = false
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        let p = scheme.entryPalette
        let stacked = typeSize.isAccessibilitySize && !sign
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 6))
        layout {
            Text(label)
                .bakerType(token)
                .foregroundStyle(p.ink.color)
                // A sign row keeps one word on one line: it shrinks before it breaks mid-word.
                .lineLimit(sign ? 1 : nil)
                .minimumScaleFactor(sign ? 0.6 : 1)
                .fixedSize(horizontal: false, vertical: !sign)
            if !stacked { Spacer(minLength: 6) }
            trailing()
        }
        // `.row`: 7.5 px padding around an 11 px label, 51 pt tall; `.row.compact` is 5 px, 44 pt.
        .padding(.vertical, compact ? 8 : 10)
        .frame(maxWidth: .infinity, minHeight: compact ? 44 : 51, alignment: .leading)
        .overlay(alignment: .bottom) { if !last { Rectangle().fill(p.rule.color).frame(height: 1) } }
        .contentShape(Rectangle())
    }
}

/// The hero number and its italic unit under it (`.plate-hero`).
struct EntryHero: View {
    @Environment(\.colorScheme) private var scheme
    let value: String
    let number: Double
    let unit: String

    var body: some View {
        let p = scheme.entryPalette
        VStack(spacing: 6) {
            Text(value)
                .bakerType(BakerType.loggedEnergy)
                .foregroundStyle(p.ink.color)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .bakerNumberTransition(value: number)
            Text(unit).bakerGroupHeader()
        }
    }
}

// MARK: - 02 · About you

struct OnboardingAboutYou: View {
    enum Measure: String, CaseIterable { case born, height, weight }

    @EnvironmentObject private var environment: BakerAppEnvironment
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduced
    /// The row the scale edits. Weight is the one most people change.
    @State private var editing = Measure.weight
    let l10n: BakerLocalization
    let formatter: NutritionFormatter

    var body: some View {
        let draft = environment.onboardingDraft
        VStack(spacing: 20) {
            BakerSegmentedControl(Gender.allCases.map(Optional.some), selection: Binding(
                get: { environment.onboardingDraft.gender },
                set: { if let sex = $0 { environment.selectOnboardingGender(sex) } }
            )) { sex in sex.map { l10n.text("onboarding." + $0.rawValue) } ?? "" }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(l10n.text("s9.sex"))
            VStack(spacing: 0) {
                row(.born, value: formatter.year(OnboardingMeasurementControlPolicy.birthYearValue(draft)))
                row(.height, value: measurement(OnboardingMeasurementControlPolicy.heightValue(draft), step: OnboardingMeasurementControlPolicy.heightStepCm, unit: .centimetres))
                row(.weight, value: measurement(OnboardingMeasurementControlPolicy.weightValue(draft), step: OnboardingMeasurementControlPolicy.weightStepKg, unit: .kilograms), last: true)
            }
            .entryGroup()
            editor
        }
        .onAppear(perform: environment.ensureOnboardingBodyDefaults)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("native-onboarding-body")
    }

    private func measurement(_ value: Double, step: Double, unit: BakerScaleUnit) -> String {
        let digits = BakerScaleUnit.fractionDigits(step: step)
        return value.formatted(.number.locale(Locale(identifier: "en_US")).precision(.fractionLength(digits))) + " " + unit.symbol
    }

    private func row(_ measure: Measure, value: String, last: Bool = false) -> some View {
        let selected = editing == measure
        let p = scheme.entryPalette
        return Button {
            guard !selected else { return }
            BakerHaptic.selection.fire()
            withAnimation(reduced ? nil : BakerMotion.snap) { editing = measure }
        } label: {
            EntryRow(label: l10n.text("fe.entry." + measure.rawValue), token: selected ? EntryType.rowLabel.weight(500).italic() : EntryType.rowLabel, last: last) {
                Text(value)
                    .bakerType(EntryType.rowValue)
                    .monospacedDigit()
                    .underline(selected, color: p.ink.color)
                    .foregroundStyle(p.ink.color)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("native-onboarding-row-" + measure.rawValue)
    }

    /// The scale for the chosen row; the year keeps its wheel, as years are not a measurement.
    @ViewBuilder private var editor: some View {
        switch editing {
        case .born:
            NativeBirthYearWheel(year: birthYear, years: OnboardingMeasurementControlPolicy.birthYears(for: environment.onboardingDraft),
                                 label: l10n.text("onboarding.birthYear"), formatter: formatter)
                .accessibilityIdentifier("native-onboarding-birth-year")
        case .height:
            BakerScale(value: Binding(get: { OnboardingMeasurementControlPolicy.heightValue(environment.onboardingDraft) },
                                      set: { environment.setOnboardingHeightCm(OnboardingMeasurementControlPolicy.normalizedHeightCm($0)) }),
                       range: OnboardingMeasurementControlPolicy.heightRangeCm, step: OnboardingMeasurementControlPolicy.heightStepCm,
                       major: OnboardingMeasurementControlPolicy.rulerMajorEvery, label: l10n.text("s9.height"), unit: .centimetres)
                .accessibilityIdentifier("native-onboarding-ruler-height-adjustable")
        case .weight:
            BakerScale(value: Binding(get: { OnboardingMeasurementControlPolicy.weightValue(environment.onboardingDraft) },
                                      set: { environment.setOnboardingWeightKg(OnboardingMeasurementControlPolicy.normalizedWeightKg($0)) }),
                       range: OnboardingMeasurementControlPolicy.weightRangeKg, step: OnboardingMeasurementControlPolicy.weightStepKg,
                       major: OnboardingMeasurementControlPolicy.rulerMajorEvery, label: l10n.text("s9.weight"), unit: .kilograms)
                .accessibilityIdentifier("native-onboarding-ruler-weight-adjustable")
        }
    }

    private var birthYear: Binding<Int> {
        Binding(
            get: { OnboardingMeasurementControlPolicy.birthYearValue(environment.onboardingDraft) },
            set: { value in
                // One selection haptic per real change, not for the wheel writing its position back.
                let changed = value != OnboardingMeasurementControlPolicy.birthYearValue(environment.onboardingDraft)
                environment.setOnboardingBirthYear(value)
                if changed { BakerHaptic.selection.fire() }
            }
        )
    }
}

/// Birth years on a horizontal wheel inside a paper-2 capsule; the chosen year in ink.
struct NativeBirthYearWheel: View {
    @Environment(\.colorScheme) private var scheme
    @Binding var year: Int
    let years: ClosedRange<Int>
    let label: String
    let formatter: NutritionFormatter
    @ScaledMetric(relativeTo: .title3) private var width = 84.0
    @ScaledMetric(relativeTo: .title3) private var height = 56.0
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        let p = scheme.entryPalette
        GeometryReader { proxy in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(years, id: \.self) { candidate in
                        Text(formatter.year(candidate))
                            .bakerType(EntryType.rowValue)
                            .monospacedDigit()
                            .foregroundStyle(year == candidate ? p.ink.color : p.ink3.color)
                            .frame(width: width, height: height)
                            .contentShape(Rectangle())
                            .onTapGesture { withAnimation(reduced ? nil : BakerMotion.snap) { year = candidate } }
                    }
                }
                .scrollTargetLayout()
            }
            .scrollIndicators(.hidden)
            .contentMargins(.horizontal, max(0, (proxy.size.width - width) / 2), for: .scrollContent)
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: Binding<Int?>(get: { year }, set: { if let value = $0 { year = value } }), anchor: .center)
            .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.26),
                                         .init(color: .black, location: 0.74), .init(color: .clear, location: 1)],
                                 startPoint: .leading, endPoint: .trailing))
            .background {
                Capsule().fill(p.paper2.color).frame(width: width * 1.24, height: height - 6)
            }
        }
        .frame(height: height)
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue(formatter.year(year))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: year = min(years.upperBound, year + 1)
            case .decrement: year = max(years.lowerBound, year - 1)
            @unknown default: break
            }
        }
    }
}

// MARK: - 03 · Activity

/// Four checked rows; a single tap chooses and advances (FE-RULINGS 03: no Continue).
struct OnboardingActivity: View {
    @EnvironmentObject private var environment: BakerAppEnvironment
    @Environment(\.colorScheme) private var scheme
    let l10n: BakerLocalization
    let advance: () -> Void

    var body: some View {
        let p = scheme.entryPalette
        VStack(spacing: 0) {
            ForEach(ActivityLevel.allCases, id: \.self) { level in
                let selected = environment.onboardingDraft.activityLevel == level
                Button {
                    BakerHaptic.selection.fire()
                    environment.selectOnboardingActivityLevel(level)
                    advance()
                } label: {
                    EntryRow(label: l10n.text(Self.key(level)), token: selected ? EntryType.rowLabel.weight(500) : EntryType.rowLabel,
                             last: level == ActivityLevel.allCases.last, sign: true) {
                        Image(systemName: "checkmark")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(p.ink.color)
                            .opacity(selected ? 1 : 0)
                            .accessibilityHidden(true)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(l10n.text("s9." + level.rawValue + ".spoken"))
                .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
                .accessibilityIdentifier("native-onboarding-activity-" + level.rawValue)
            }
        }
        .entryGroup()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(l10n.text("s9.activityGroup"))
    }

    static func key(_ level: ActivityLevel) -> String {
        switch level {
        case .sedentary: "fe.entry.seated"
        case .light: "fe.entry.light"
        case .moderate: "fe.entry.moderate"
        case .active: "fe.entry.active"
        }
    }
}

// MARK: - 04 · Pace

/// Lose / Keep / Gain, the weekly pace large, and the monochrome ruler under it.
struct OnboardingPace: View {
    @EnvironmentObject private var environment: BakerAppEnvironment
    @Environment(\.accessibilityReduceMotion) private var reduced
    let l10n: BakerLocalization
    let formatter: NutritionFormatter

    var body: some View {
        let draft = environment.onboardingDraft
        VStack(spacing: 22) {
            BakerSegmentedControl(Goal.allCases.map(Optional.some), selection: Binding(
                get: { environment.onboardingDraft.goal },
                set: { goal in
                    guard let goal else { return }
                    // Reduce Motion: the scale appears with the layout, nothing slides.
                    withAnimation(reduced ? nil : BakerMotion.reveal) { environment.selectOnboardingGoal(goal) }
                }
            )) { goal in goal.map { l10n.text("s9." + $0.rawValue) } ?? "" }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(l10n.text("s9.goalGroup"))
            if let goal = draft.goal {
                let pace = abs(draft.weeklyWeightChangeKg ?? 0)
                EntryHero(value: OnboardingPresentation.paceText(pace, formatter: formatter), number: pace, unit: l10n.text("fe.entry.perWeek"))
                    .accessibilityHidden(true)
                if let range = OnboardingPresentation.paceRange(for: goal) {
                    BakerScale(value: Binding(get: { abs(environment.onboardingDraft.weeklyWeightChangeKg ?? pace) }, set: environment.setOnboardingPace),
                               range: range, step: OnboardingPresentation.paceStepKg, major: OnboardingMeasurementControlPolicy.rulerMajorEvery,
                               label: l10n.text("s9.pace"), unit: .kilogramsPerWeek)
                        .accessibilityIdentifier("native-onboarding-pace")
                        .transition(.opacity)
                }
            }
        }
    }
}

// MARK: - 05 · Floor (D8)

/// Shown only when the floor holds the target: the minimum, and the fastest pace that clears it.
struct OnboardingFloor: View {
    @EnvironmentObject private var environment: BakerAppEnvironment
    @Environment(\.colorScheme) private var scheme
    let l10n: BakerLocalization
    let formatter: NutritionFormatter

    var body: some View {
        let p = scheme.entryPalette
        let floor = EnergyGoalTerms.minimumGoal
        VStack(spacing: 16) {
            EntryHero(value: formatter.integer(floor), number: Double(floor), unit: l10n.text("fe.entry.floorUnit"))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(l10n.text("s9.heldSpoken", values: ["floor": formatter.integer(floor)]))
            if let keep = environment.onboardingDraft.calorieInput.flatMap({ PaceFloor.keep(for: $0) }) {
                EntryRow(label: l10n.text("fe.entry.adjustedPace"), last: true) {
                    Text(l10n.text("fe.entry.paceValue", values: ["value": formatter.number(keep.paceKg)]))
                        .bakerType(EntryType.rowValue)
                        .monospacedDigit()
                        .foregroundStyle(p.ink.color)
                        .fixedSize()
                }
                .entryGroup()
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("native-onboarding-adjusted-pace")
            } else {
                // Worded per goal: only Lose has slower steps to search; Keep and Gain sit below on their own.
                Text(l10n.text("fe.entry.noPace." + (environment.onboardingDraft.goal ?? .lose).rawValue))
                    .bakerGroupHeader()
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - 06 · Outlook

/// The weight in eight weeks at the pace the target allows: the number, the line, two dated rows.
struct OnboardingOutlook: View {
    @EnvironmentObject private var environment: BakerAppEnvironment
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    let l10n: BakerLocalization
    let formatter: NutritionFormatter

    var body: some View {
        let p = scheme.entryPalette
        let draft = environment.onboardingDraft
        let current = draft.weightKg ?? OnboardingDraft.defaultWeightKg
        let projected = draft.projectedWeightKg ?? current
        let weekly = abs(draft.projectedWeeklyChangeKg() ?? 0)
        let end = OnboardingDraft.projectionDate(from: Date())
        let kg = BakerScaleUnit.kilograms.symbol
        VStack(spacing: 20) {
            // Stacked at accessibility sizes, so the line never squeezes the number (r2 item 8).
            let header = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
            header {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(Self.kg(projected)).bakerType(EntryType.outlook).foregroundStyle(p.ink.color)
                    Text(kg).bakerGroupHeader()
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(l10n.text("onboarding.projectedWeight") + ", " + Self.kg(projected) + " " + kg)
                if !typeSize.isAccessibilitySize { Spacer(minLength: 8) }
                Text(l10n.text("fe.entry.outlookLine", values: ["weeks": formatter.integer(Int(OnboardingDraft.projectionWeeks)),
                                                                "pace": formatter.number(weekly)]))
                    .bakerGroupHeader()
                    .multilineTextAlignment(typeSize.isAccessibilitySize ? .leading : .trailing)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            OutlookLine(falling: projected < current, rising: projected > current, palette: p)
                .frame(height: 88)
                .accessibilityElement()
                .accessibilityLabel(l10n.text("s9.projection"))
                .accessibilityValue(Self.kg(current) + " → " + Self.kg(projected) + " " + kg)
            VStack(spacing: 0) {
                weightRow(l10n.text("fe.entry.today"), spoken: l10n.text("onboarding.currentWeight"), current)
                weightRow(OnboardingPresentation.dateLabel(end), spoken: l10n.text("onboarding.projectedWeight"), projected, last: true)
            }
            .entryGroup()
        }
        .accessibilityIdentifier("native-onboarding-outlook")
    }

    private func weightRow(_ label: String, spoken: String, _ weight: Double, last: Bool = false) -> some View {
        let p = scheme.entryPalette
        let value = Self.kg(weight) + " " + BakerScaleUnit.kilograms.symbol
        return EntryRow(label: label, last: last) {
            Text(value).bakerType(EntryType.rowValue).monospacedDigit().foregroundStyle(p.ink.color).fixedSize()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken + ", " + label + ", " + value)
    }

    /// Weights carry one decimal, as About you's scale shows them ("76.0").
    static func kg(_ weight: Double) -> String {
        weight.formatted(.number.locale(Locale(identifier: "en_US")).precision(.fractionLength(1)))
    }
}

/// The eight-week line between two rules: today a filled point, the end an open one.
private struct OutlookLine: View {
    let falling: Bool
    let rising: Bool
    let palette: BakerPalette

    var body: some View {
        Canvas { context, size in
            let rule = palette.rule.color
            context.fill(Path(CGRect(x: 0, y: 0, width: size.width, height: 1)), with: .color(rule))
            context.fill(Path(CGRect(x: 0, y: size.height - 1, width: size.width, height: 1)), with: .color(rule))
            // The gallery's 180 × 54 box: points at x 8 and 172, y 14 and 40.
            let high = size.height * 14 / 54, low = size.height * 40 / 54, mid = size.height / 2
            let start = CGPoint(x: size.width * 8 / 180, y: falling ? high : rising ? low : mid)
            let end = CGPoint(x: size.width * 172 / 180, y: falling ? low : rising ? high : mid)
            var line = Path()
            line.move(to: start)
            line.addLine(to: end)
            let ink = palette.ink.color
            // Strokes and points scale with the box, as the SVG's do (1.35, r 2.4 and r 2.6 units).
            let unit = min(size.width / 180, size.height / 54)
            let stroke = 1.35 * unit
            let first = 2.4 * unit, last = 2.6 * unit
            context.stroke(line, with: .color(ink), lineWidth: stroke)
            context.fill(Path(ellipseIn: CGRect(x: start.x - first, y: start.y - first, width: 2 * first, height: 2 * first)), with: .color(ink))
            let ring = Path(ellipseIn: CGRect(x: end.x - last, y: end.y - last, width: 2 * last, height: 2 * last))
            context.fill(ring, with: .color(palette.paper.color))
            context.stroke(ring, with: .color(ink), lineWidth: stroke)
        }
    }
}

// MARK: - 07 · Reference

/// The exact `EnergyGoalTerms`: the target, the 30/40/30 split, and the working behind them.
struct OnboardingReference: View {
    @EnvironmentObject private var environment: BakerAppEnvironment
    @Environment(\.colorScheme) private var scheme
    let l10n: BakerLocalization
    let formatter: NutritionFormatter

    var body: some View {
        let p = scheme.entryPalette
        if let input = environment.onboardingDraft.calorieInput {
            let goals = NutritionGoalCalculator.calculate(input: input)
            VStack(spacing: 16) {
                VStack(spacing: 14) {
                    EntryHero(value: formatter.integer(goals.calorieGoal), number: Double(goals.calorieGoal), unit: l10n.text("fe.entry.kcalDay"))
                    // One line while it fits; at the largest sizes the three stack, each kept whole.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 16) { macros(goals) }
                        VStack(spacing: 4) { macros(goals) }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(l10n.text("s9.macrosSpoken", values: ["protein": formatter.integer(goals.proteinGoal),
                                                                              "carbs": formatter.integer(goals.carbsGoal), "fat": formatter.integer(goals.fatGoal)]))
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("native-onboarding-reference")
            }
            .frame(maxWidth: .infinity, alignment: .center)
            .foregroundStyle(p.ink.color)
        }
    }

    @ViewBuilder private func macros(_ goals: CalorieGoals) -> some View {
        macro(goals.proteinGoal, "P")
        macro(goals.carbsGoal, "C")
        macro(goals.fatGoal, "F")
    }

    private func macro(_ grams: Int, _ letter: String) -> some View {
        let p = scheme.entryPalette
        return (Text(formatter.integer(grams)).foregroundStyle(p.ink2.color)
            + Text("\u{00A0}" + letter).italic().foregroundStyle(p.ink3.color))
            .bakerType(EntryType.macro)
            .monospacedDigit()
            .fixedSize()
    }
}

// MARK: - 08 · Ready

/// Compact optional baker+ card offered once in onboarding without interrupting scanning later.
struct OnboardingPlusCard: View {
    @Environment(\.colorScheme) private var scheme
    let l10n: BakerLocalization
    let onOpen: () -> Void

    var body: some View {
        let p = scheme.entryPalette
        Button(action: onOpen) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(l10n.text("plus.title")).bakerType(BakerType.bodyMedium)
                        .foregroundStyle(p.ink.color)
                    Text(l10n.text("plus.onboardingCardBody")).bakerType(BakerType.foot)
                        .foregroundStyle(p.ink2.color)
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").imageScale(.small)
                    .foregroundStyle(p.ink3.color)
                    .accessibilityHidden(true)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .bakerGroupCard()
            .contentShape(Rectangle())
        }
        .buttonStyle(BakerPressStyle())
        .accessibilityIdentifier("native-onboarding-plus-card")
    }
}

/// Where Skip lands: the canonical mark and Ready. Start opens Today as a pure logger (D1).
struct OnboardingReady: View {
    @Environment(\.colorScheme) private var scheme
    let l10n: BakerLocalization

    var body: some View {
        VStack(spacing: 20) {
            BakerMark(size: 108)
            Text(l10n.text("brand.name")).bakerType(BakerType.large)
            Text(l10n.text("fe.entry.ready"))
                .bakerType(EntryType.ready)
                .foregroundStyle(scheme.entryPalette.ink.color)
                .accessibilityAddTraits(.isHeader)
        }
        .accessibilityElement(children: .contain)
        .frame(maxWidth: .infinity)
        .accessibilityIdentifier("native-onboarding-ready")
    }
}
