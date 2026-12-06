import BakerLedger
import SwiftUI

// MARK: - FE-Train: Framed Elements pieces shared by the training hub, routines, library, history and chart

/// Type roles shared across training screens.
enum TrainingType {
    static let meta = BakerType.foot
    /// `.r-v`: an Instrument Serif value in a ledger column.
    static let value = BakerTypeToken(face: .serif, size: 27, weight: 400, textStyle: .title2)
    /// `.cal-r`: the history row's date and name.
    static let strip = BakerTypeToken(face: .sans, size: 16, weight: 400, textStyle: .callout)
}

extension View {
    func trainingMargins() -> some View { padding(.horizontal, BakerSpacing.screen) }
}

struct TrainingFramedGroup<Content: View>: View {
    /// A long list (the chart's ledger) builds its rows lazily.
    var lazy = false
    @ViewBuilder let content: () -> Content
    var body: some View {
        Group {
            if lazy { LazyVStack(alignment: .leading, spacing: 0) { content() } } else { VStack(alignment: .leading, spacing: 0) { content() } }
        }
            .frame(maxWidth: .infinity, alignment: .leading)
            .bakerGroupCard()
    }
}

/// The rule between rows of a framed group, inset to the row text on both sides.
struct TrainingFramedDivider: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Rectangle().fill(trainingPalette(scheme).rule.color).frame(height: 0.5)
            .padding(.horizontal, 16).accessibilityHidden(true)
    }
}

/// A compact group row: label leading, metadata trailing. At accessibility sizes the metadata
/// goes under the label so names never truncate.
struct TrainingFramedRow<Leading: View, Trailing: View>: View {
    var minHeight: CGFloat = 44
    /// Whether the trailing side moves under the leading one at accessibility sizes; a chevron stays beside it.
    var stacks = true
    @ViewBuilder let leading: () -> Leading
    @ViewBuilder let trailing: () -> Trailing
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let layout = type.isAccessibilitySize && stacks
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(alignment: .center, spacing: 8))
        layout {
            leading().frame(maxWidth: .infinity, alignment: .leading)
            trailing()
        }
        .foregroundStyle(trainingPalette(scheme).ink.color)
        .padding(.horizontal, 16).padding(.vertical, 8)
        .frame(minHeight: minHeight)
        .contentShape(Rectangle())
    }
}

/// Motion for a layout change: none at all under Reduce Motion, so geometry swaps in place and nothing slides.
func trainingLayoutMotion(_ animation: Animation, reduceMotion: Bool) -> Animation? {
    reduceMotion ? nil : animation
}

/// A name with its metadata beside it ("Upper A  8 Oct"); at accessibility sizes the metadata goes under it.
struct TrainingNameMeta<Meta: View>: View {
    let name: String
    @ViewBuilder let meta: () -> Meta
    @Environment(\.dynamicTypeSize) private var type
    var body: some View {
        let layout = type.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 6))
        layout {
            Text(name).bakerType(BakerType.body).fixedSize(horizontal: false, vertical: true)
            meta()
        }
    }
}

/// Secondary metadata in a given ink.
struct TrainingMeta: View {
    let text: String
    var ink = 2
    @Environment(\.colorScheme) private var scheme
    init(_ text: String, ink: Int = 2) { self.text = text; self.ink = ink }
    var body: some View {
        let p = trainingPalette(scheme)
        Text(text).bakerType(TrainingType.meta).monospacedDigit()
            .foregroundStyle(ink == 3 ? p.ink3.color : ink == 1 ? p.ink.color : p.ink2.color)
    }
}

/// The gallery's chevron at metadata size.
struct TrainingChevron: View {
    var open = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        Image(systemName: "chevron.right").font(.system(size: 15, weight: .light))
            .foregroundStyle(trainingPalette(scheme).ink2.color)
            .rotationEffect(.degrees(open && !reduceMotion ? 90 : 0))
            .animation(BakerMotion.resolved(BakerMotion.snap, reduceMotion: reduceMotion), value: open)
            .accessibilityHidden(true)
    }
}

/// A compact bordered capsule action (Option A — idiomatic iOS Liquid Glass pill).
struct TrainingInlineLink: View {
    enum Sign { case plus, none }
    let title: String
    var sign = Sign.none
    let action: () -> Void
    var body: some View {
        BakerActionButton(
            title,
            role: .secondary,
            size: .compact,
            systemImage: sign == .plus ? "plus" : nil,
            action: action
        )
    }
}

/// A section heading with an optional trailing action.
/// At accessibility sizes the action goes under the label, so neither word breaks.
struct TrainingSectionHeader<Action: View>: View {
    let title: String
    @ViewBuilder var action: () -> Action
    @Environment(\.dynamicTypeSize) private var type
    var body: some View {
        // The label and its action share a baseline; without an action the label sits just over its group.
        let layout = type.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(alignment: .lastTextBaseline, spacing: 8))
        layout {
            Text(title.uppercased()).bakerType(BakerType.cap.tracked(0.9))
                .foregroundStyle(BakerSemanticColor.tertiaryLabel.color)
                .accessibilityLabel(title).accessibilityAddTraits(.isHeader)
            if !type.isAccessibilitySize { Spacer(minLength: 8) }
            action()
        }
        .padding(.horizontal, 2).padding(.top, 4).padding(.bottom, 2)
    }
}
extension TrainingSectionHeader where Action == EmptyView {
    init(title: String) { self.init(title: title) { EmptyView() } }
}

/// Only an empty page centers its content between the navigation bar and footer.
struct TrainingCenteredPage<Content: View, Bottom: View>: View {
    let title: String
    var empty = false
    @ViewBuilder let content: () -> Content
    @ViewBuilder let bottom: () -> Bottom
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Group {
            if empty { BakerCenterField { page } } else { ScrollView { page } }
        }
        .scrollDismissesKeyboard(.interactively)
        // An empty bottom inset collapses the field to zero height. A page without a pill gets no inset, and a page
        // whose pill comes and goes (the hub while selecting) keeps a real zero-height view in it.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if Bottom.self != EmptyView.self {
                VStack(spacing: 0) {
                    Color.clear.frame(height: 0)
                    bottom()
                        .anchorPreference(key: TodayDockBounds.self, value: .bounds) { $0 }
                        .trainingMargins().padding(.top, 8).padding(.bottom, 20)
                }
            }
        }
        .foregroundStyle(trainingPalette(scheme).ink.color)
        .tint(trainingPalette(scheme).ink.color)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .bakerPaperGround()
    }
    private var page: some View {
        VStack(alignment: .leading, spacing: 0) { content() }
            .frame(maxWidth: .infinity, alignment: .leading)
            .trainingMargins().padding(.vertical, 14)
    }
}
extension TrainingCenteredPage where Bottom == EmptyView {
    init(title: String, empty: Bool = false, @ViewBuilder content: @escaping () -> Content) {
        self.init(title: title, empty: empty, content: content) { EmptyView() }
    }
}

/// `.cal-r`: date, a monochrome volume strip, the session's name and a chevron.
struct TrainingVolumeStripRow: View {
    let date: String
    let name: String
    let fraction: Double
    let latest: Bool
    /// While selecting: whether this session is chosen, shown in place of the chevron.
    var selected: Bool?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var type
    @ScaledMetric(relativeTo: .callout) private var dateWidth: CGFloat = 64
    /// One track width for every row, so a strip's length reads as volume, not as room left by the name.
    private let trackWidth: CGFloat = 120
    var body: some View {
        let p = trainingPalette(scheme)
        let token = latest ? TrainingType.strip.weight(500) : TrainingType.strip
        Group {
            // From xxxLarge the scaled date leaves the name too little room beside the fixed track, so the row stacks.
            if type >= .xxxLarge {
                // Stacked: date and name over a full-width track (the same width on every row), the mark beside them.
                HStack(alignment: .center, spacing: 8) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(date).bakerType(token)
                        Text(name).bakerType(token).fixedSize(horizontal: false, vertical: true)
                        strip(p).frame(maxWidth: .infinity)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    mark(p)
                }
                .padding(.vertical, 10)
            } else {
                HStack(alignment: .center, spacing: 8) {
                    Text(date).bakerType(token).lineLimit(1).frame(width: dateWidth, alignment: .leading)
                    strip(p).frame(width: trackWidth)
                    // A long generated name ("Incline dumbbell press + 4") wraps inside the field.
                    Text(name).bakerType(token).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    mark(p)
                }
                .padding(.vertical, 4)
            }
        }
        .monospacedDigit()
        .foregroundStyle(latest ? p.ink.color : p.ink2.color)
        .frame(minHeight: 44).contentShape(Rectangle())
    }
    @ViewBuilder private func mark(_ p: BakerPalette) -> some View {
        if let selected {
            Image(systemName: selected ? "checkmark.circle.fill" : "circle").font(.system(size: 20, weight: .light))
                .foregroundStyle(selected ? p.ink.color : p.ink3.color).accessibilityHidden(true)
        } else {
            TrainingChevron()
        }
    }
    private func strip(_ p: BakerPalette) -> some View {
        // No GeometryReader: the fill scales from the leading edge, so the row measures like plain text.
        Rectangle().fill(p.paper2.color)
            .overlay {
                Rectangle().fill(p.ink.color.opacity(latest ? 1 : 0.3))
                    .scaleEffect(x: min(1, max(0, fraction)), y: 1, anchor: .leading)
            }
            .frame(height: 8)
            .accessibilityHidden(true)
    }
}

/// A saved movement as the receipt prints it: "30/32/32/34 × 8", "3 × 80 × 8", "45 × 12/12/11", "3 × 60 s".
func trainingReceiptLine(_ movement: TrainingMovement, unit: TrainingWeightUnit) -> String {
    let sets = movement.sets
    guard let first = sets.first else { return "" }
    let count = sets.count
    func same<T: Equatable>(_ key: KeyPath<TrainingSet, T>) -> Bool { sets.allSatisfy { $0[keyPath: key] == first[keyPath: key] } }
    let seconds = trainingText("secondsShort", ["value": first.seconds])
    switch movement.exercise.mode {
    case .timed:
        return same(\.seconds) ? "\(count) × " + seconds
            : sets.map { String($0.seconds) }.joined(separator: "/") + " " + trainingText("secondsSymbol")
    case .bodyweight:
        return same(\.reps) ? "\(count) × \(first.reps)" : sets.map { String($0.reps) }.joined(separator: "/")
    case .weighted, .assisted:
        let load = { (set: TrainingSet) in TrainingFormat.number(unit.displayed(set.weightKg)) }
        // Sets without a load read as reps alone ("3 × 8", "12/12/10"), never "3 × 0 × 8".
        if sets.allSatisfy({ $0.weightKg <= 0 }) {
            return same(\.reps) ? "\(count) × \(first.reps)" : sets.map { String($0.reps) }.joined(separator: "/")
        }
        if same(\.weightKg) && same(\.reps) { return "\(count) × " + load(first) + " × \(first.reps)" }
        if same(\.reps) { return sets.map(load).joined(separator: "/") + " × \(first.reps)" }
        if same(\.weightKg) { return load(first) + " × " + sets.map { String($0.reps) }.joined(separator: "/") }
        return sets.map { load($0) + " × \($0.reps)" }.joined(separator: " · ")
    }
}

/// A prescription as the routine pages print it: "4 × 8", "3 × 60 s"; `tight` gives the editor's "4×8".
func trainingCompactPrescription(_ movement: TrainingMovement, tight: Bool = false) -> String {
    let work = movement.sets.first { $0.kind != .warmup } ?? movement.sets.first
    let times = tight ? "×" : " × "
    guard let work else { return "0" }
    let count = "\(movement.sets.count)" + times
    switch movement.exercise.mode {
    case .timed: return count + trainingText("secondsShort", ["value": work.seconds])
    case .bodyweight, .weighted, .assisted: return count + "\(work.reps)"
    }
}

/// Superset positions in a list of movements: "A1", "A2", then "B1"… for each contiguous group.
func trainingSupersetLabels(_ movements: [TrainingMovement]) -> [String: String] {
    var labels: [String: String] = [:]
    var letter = 0
    var index = 0
    while index < movements.count {
        guard let group = movements[index].supersetID else { index += 1; continue }
        var end = index
        while end + 1 < movements.count && movements[end + 1].supersetID == group { end += 1 }
        if end > index {
            let name = String(UnicodeScalar(UInt8(65 + letter % 26)))
            for (offset, i) in (index...end).enumerated() { labels[movements[i].id] = name + String(offset + 1) }
            letter += 1
        }
        index = end + 1
    }
    return labels
}

/// The ink rule that binds a superset's rows on their leading edge.
struct TrainingSupersetRule: ViewModifier {
    let on: Bool
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        content
            .padding(.leading, on ? 10 : 0)
            .overlay(alignment: .leading) {
                if on { Rectangle().fill(trainingPalette(scheme).ink.color).frame(width: 2).accessibilityHidden(true) }
            }
    }
}

/// The weekday-free short date the training pages print: "Today", "3 Dec".
func trainingShortDate(_ date: Date, today: Date) -> String {
    Calendar.current.isDate(date, inSameDayAs: today) ? trainingText("today") : TrainingFormat.dayMonth(date)
}

extension View {
    /// Sheets don't inherit the root's dev text-size override, so scripted accessibility captures re-apply it here.
    /// Debug builds only; a release sheet keeps the system size.
    @ViewBuilder func trainingDevSheetType() -> some View {
        #if DEBUG
        if let size = trainingDevTypeSize { dynamicTypeSize(size) } else { self }
        #else
        self
        #endif
    }
}

#if DEBUG
private let trainingDevTypeSize = DevAccessibilityOptions.parse(CommandLine.arguments).dynamicTypeSize
#endif
