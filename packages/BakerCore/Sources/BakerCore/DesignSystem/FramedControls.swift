import SwiftUI

private extension ColorScheme {
    var paperPalette: BakerPalette { self == .dark ? BakerColors.dark : BakerColors.light }
}

/// Group position controls the outer corners while native List owns row interaction.
public enum BakerGroupPosition: Sendable {
    case only, first, middle, last

    fileprivate var corners: RectangleCornerRadii {
        let top: CGFloat = self == .first || self == .only ? 16 : 0
        let bottom: CGFloat = self == .last || self == .only ? 16 : 0
        return RectangleCornerRadii(topLeading: top, bottomLeading: bottom, bottomTrailing: bottom, topTrailing: top)
    }
}

public extension View {
    /// Grouped List with symmetric native scroll margins. Drawing the row ground separately
    /// keeps the 16 pt corners even when iOS changes the default inset-grouped section shape.
    func bakerGroupedList() -> some View {
        #if os(iOS)
        listStyle(.grouped).contentMargins(.horizontal, BakerSpacing.grid, for: .scrollContent)
            .scrollContentBackground(.hidden).bakerPaperGround()
            .listSectionSpacing(.compact)
        #else
        listStyle(.inset).scrollContentBackground(.hidden).bakerPaperGround()
        #endif
    }

    func bakerGroupedRow(_ position: BakerGroupPosition = .only) -> some View {
        let shape = UnevenRoundedRectangle(cornerRadii: position.corners, style: .continuous)
        return listRowBackground(shape.fill(BakerSemanticColor.secondaryGroupedPage.color)
            .overlay {
                shape.strokeBorder(BakerSemanticColor.separator.color, lineWidth: 0.5)
                    .padding(.top, position == .middle || position == .last ? -1 : 0)
                    .padding(.bottom, position == .middle || position == .first ? -1 : 0)
                    .clipped()
            })
            .listSectionSeparator(.hidden)
            .listRowSeparatorTint(BakerSemanticColor.separator.color)
            .bakerType(BakerType.body)
    }

    /// Secondary metadata for native List sections.
    func bakerGroupHeader() -> some View {
        bakerType(BakerType.metadataItalic).foregroundStyle(BakerSemanticColor.tertiaryLabel.color)
    }

    func bakerGroupCard() -> some View {
        modifier(BakerGroupCardStyle())
    }
}

private struct BakerGroupCardStyle: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        content.clipShape(shape)
            .background {
                shape.fill(BakerSemanticColor.secondaryGroupedPage.color)
                    .shadow(color: .black.opacity(scheme == .light ? 0.03 : 0), radius: 3, y: 1)
            }
            .overlay { shape.strokeBorder(BakerSemanticColor.separator.color, lineWidth: 0.5) }
    }
}

public struct BakerSectionHeader<Trailing: View>: View {
    private let title: String
    @Environment(\.dynamicTypeSize) private var size
    private let trailing: Trailing

    public init(_ title: String, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.trailing = trailing()
    }

    public init(_ title: String) where Trailing == EmptyView {
        self.init(title) { EmptyView() }
    }

    public var body: some View {
        let stacked = size.isAccessibilitySize && Trailing.self != EmptyView.self
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout())
        layout {
            Text(title.uppercased()).bakerType(BakerType.cap.tracked(0.9))
                .foregroundStyle(BakerSemanticColor.tertiaryLabel.color)
                .accessibilityLabel(title)
                .accessibilityAddTraits(.isHeader)
            if !stacked { Spacer(minLength: 8) }
            trailing
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
    }
}

public struct BakerSegmentedControl<Value: Hashable & Sendable>: View {
    @Binding private var selection: Value
    private let values: [Value]
    private let title: (Value) -> String
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var size
    private var appearance: BakerAppearance?

    public init(_ values: [Value], selection: Binding<Value>, title: @escaping (Value) -> String) {
        self.values = values
        self._selection = selection
        self.title = title
    }

    /// A nil appearance follows the environment's colour scheme. Pass one only to pin a palette.
    public init(options: [BakerSegmentedOption<Value>], value: Binding<Value>, appearance: BakerAppearance? = nil) {
        self.init(options.map(\.value), selection: value) { selected in
            options.first { $0.value == selected }?.label ?? ""
        }
        self.appearance = appearance
    }

    public var body: some View {
        let palette = appearance.map(BakerColors.palette(for:)) ?? scheme.paperPalette
        if size.isAccessibilitySize {
            VStack(spacing: 2) {
                ForEach(values, id: \.self) { value in
                    Button {
                        BakerHaptic.selection.fire()
                        selection = value
                    } label: {
                        Text(title(value)).bakerType(value == selection ? BakerType.bodyMedium : BakerType.body)
                            .foregroundStyle(value == selection ? palette.ink.color : palette.ink.color.opacity(0.82))
                            .padding(6)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(value == selection ? palette.segmentThumb.color : .clear, in: Capsule())
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(value == selection ? .isSelected : [])
                }
            }
            .padding(3)
            .background(palette.segmentTrack.color, in: RoundedRectangle(cornerRadius: 16))
        } else {
            Picker(selection: $selection) {
                ForEach(values, id: \.self) { value in Text(title(value)).tag(value) }
            } label: { EmptyView() }
            .pickerStyle(.segmented)
            .environment(\.colorScheme, appearance.map { $0 == .dark ? .dark : .light } ?? scheme)
        }
    }
}

public struct BakerSearchField: View {
    private let prompt: String
    private let identifier: String?
    @Binding private var text: String
    @FocusState private var ownFocus: Bool
    private let external: FocusState<Bool>.Binding?
    @Environment(\.colorScheme) private var scheme
    public init(_ prompt: String, text: Binding<String>, identifier: String? = nil) {
        self.prompt = prompt; _text = text; external = nil; self.identifier = identifier
    }

    /// Hands keyboard focus to the caller, to focus on appear or dismiss the keyboard.
    public init(_ prompt: String, text: Binding<String>, focused: FocusState<Bool>.Binding, identifier: String? = nil) {
        self.prompt = prompt; _text = text; external = focused; self.identifier = identifier
    }

    public var body: some View {
        let p = scheme.paperPalette
        let focus = external ?? $ownFocus
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").fontWeight(.light).foregroundStyle(p.ink2.color).accessibilityHidden(true)
            field(focus: focus, palette: p)
            if !text.isEmpty {
                Button {
                    BakerHaptic.selection.fire()
                    text = ""
                    focus.wrappedValue = true
                } label: {
                    Image(systemName: "xmark.circle").frame(minWidth: 44, minHeight: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(BakerLocalization.shared.text("fe.clear"))
            }
        }
        .foregroundStyle(p.ink.color)
        .padding(.horizontal, 12).frame(minHeight: 44)
        .background(p.surfaceCard.color, in: RoundedRectangle(cornerRadius: BakerFieldMetrics.radius))
        .overlay { RoundedRectangle(cornerRadius: BakerFieldMetrics.radius).strokeBorder(p.rule.color, lineWidth: 1) }
    }

    @ViewBuilder
    private func field(focus: FocusState<Bool>.Binding, palette p: BakerPalette) -> some View {
        let base = TextField(prompt, text: $text, prompt: Text(prompt).foregroundColor(p.ink3.color))
            .textFieldStyle(.plain)
            .focused(focus)
            .bakerType(BakerType.body)
            .submitLabel(.search)
            .autocorrectionDisabled()
            .accessibilityLabel(prompt)
        #if os(iOS)
        let configured = base.textInputAutocapitalization(.never)
        #else
        let configured = base
        #endif
        if let identifier {
            configured.accessibilityIdentifier(identifier)
        } else {
            configured
        }
    }
}

public enum BakerFieldMetrics {
    public static let radius: CGFloat = 10
    public static let pillHeight: CGFloat = 50
}

public struct BakerPrimaryButton: View {
    @Environment(\.colorScheme) private var scheme
    private let title: String
    private let reason: String?
    private let held: Bool
    private let loading: Bool
    private let action: () -> Void
    /// `loading` shows a spinner in the pill and holds the button; VoiceOver reads "Saving...".
    /// `held` draws the held pill when the title already says why (no reason line under it).
    public init(_ title: String, heldReason: String? = nil, held: Bool = false, loading: Bool = false, action: @escaping () -> Void) {
        self.title = title; reason = heldReason; self.held = held || heldReason != nil; self.loading = loading; self.action = action
    }
    public var body: some View {
        let p = scheme.paperPalette
        VStack(spacing: 4) {
            BakerActionButton(title, role: .primary, size: .regular, loading: loading, loadingTitle: nil,
                              disabled: held, action: action)
                .accessibilityLabel(loading ? BakerLocalization().text("scan.saving") : title)
                .accessibilityHint(reason ?? "")
            if let reason {
                Text(reason).bakerType(BakerType.metadataItalic).foregroundStyle(p.ink2.color)
                    .multilineTextAlignment(.center)
            }
        }
    }
}

/// The gallery's `.pill.outline`: the secondary choice beside a primary pill
/// (Sign out, Use Apple Intelligence, Log manually).
public struct BakerOutlineButton: View {
    private let title: String
    private let action: () -> Void
    public init(_ title: String, action: @escaping () -> Void) { self.title = title; self.action = action }
    public var body: some View {
        BakerActionButton(title, role: .secondary, size: .regular, action: action)
    }
}

public struct BakerSwitchStyle: ToggleStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        Toggle(isOn: configuration.$isOn) { configuration.label }
            .toggleStyle(.switch)
            .tint(nil)
    }
}

public extension ToggleStyle where Self == BakerSwitchStyle {
    static var baker: BakerSwitchStyle { BakerSwitchStyle() }
}

public struct BakerCircleButton: View {
    @Environment(\.colorScheme) private var scheme
    private let title: String, symbol: String
    private let solid: Bool
    private let action: () -> Void
    public init(_ title: String, symbol: String, solid: Bool = false, action: @escaping () -> Void) {
        self.title = title; self.symbol = symbol; self.solid = solid; self.action = action
    }
    public var body: some View {
        let p = scheme.paperPalette
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 22, weight: .light))
                .frame(width: 50, height: 50)
                .foregroundStyle(solid ? p.onAccent.color : p.ink.color)
                .background(solid ? p.ink.color : p.surfaceMuted.color, in: Circle())
                .overlay { Circle().strokeBorder(solid ? .clear : p.rule.color, lineWidth: 1) }
                .contentShape(Circle())
        }.buttonStyle(.plain).accessibilityLabel(title)
    }
}

public struct BakerTextLink: View {
    private let title: String
    private let action: () -> Void
    public init(_ title: String, action: @escaping () -> Void) { self.title = title; self.action = action }
    public var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title)
                Text(verbatim: "›").accessibilityHidden(true)
            }
            .bakerType(BakerType.bodyMedium)
            .foregroundStyle(BakerSemanticColor.primaryLabel.color).frame(minHeight: 44)
        }.buttonStyle(.plain)
    }
}

/// Place in safeAreaInset(edge: .bottom, spacing: 0) to reserve the dock's actual height.
public struct BakerInkDock<Leading: View>: View {
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.colorScheme) private var scheme
    private let leading: Leading
    private let camera: () -> Void, add: () -> Void
    public init(camera: @escaping () -> Void, add: @escaping () -> Void, @ViewBuilder leading: () -> Leading) {
        self.camera = camera; self.add = add; self.leading = leading()
    }
    public var body: some View {
        let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
        VStack(spacing: 12) {
            Rectangle().fill(scheme.paperPalette.rule.color).frame(height: 1)
            layout {
                leading
                if !size.isAccessibilitySize { Spacer(minLength: 8) }
                HStack(spacing: 10) {
                    BakerCircleButton(BakerLocalization().text("fe.camera"), symbol: "camera", action: camera)
                    BakerCircleButton(BakerLocalization().text("fe.add"), symbol: "plus", solid: true, action: add)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, BakerSpacing.grid).padding(.bottom, 6)
        .background(scheme.paperPalette.paper.color)
    }
}

/// Centers short content in its available field. Larger content scrolls from the top.
/// `golden: true` puts the composition's centre at 0.382 of the screen height (design.md §5),
/// measured from the field's position on screen, so the bar above it doesn't shift the horizon.
/// Use `golden` only on a full-screen root (Today Empty, Welcome): in a sheet or popover the
/// global origin isn't the screen's. The content stays hidden until the window height is known,
/// so its first visible frame is already on the horizon.
public struct BakerCenterField<Content: View>: View {
    private let golden: Bool
    private let content: Content
    @State private var screen: CGFloat?
    public init(golden: Bool = false, @ViewBuilder content: () -> Content) {
        self.golden = golden; self.content = content()
    }
    public var body: some View {
        GeometryReader { proxy in
            let top = proxy.frame(in: .global).minY
            ScrollView {
                CenterLayout(height: proxy.size.height, golden: golden, fieldTop: top, screen: screen) { VStack { content } }
                    .frame(maxWidth: .infinity)
                    .opacity(waiting ? 0 : 1)
            }.scrollBounceBehavior(.basedOnSize)
        }
        #if canImport(UIKit)
        .background { if golden { WindowHeightReader { height in if screen != height { screen = height } } } }
        #endif
    }
    private var waiting: Bool {
        #if canImport(UIKit)
        golden && screen == nil
        #else
        false
        #endif
    }
    private struct CenterLayout: Layout {
        let height: CGFloat, golden: Bool, fieldTop: CGFloat, screen: CGFloat?
        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            let size = subviews.first?.sizeThatFits(.init(width: proposal.width, height: nil)) ?? .zero
            return .init(width: proposal.width ?? size.width, height: max(height, size.height))
        }
        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            guard let view = subviews.first else { return }
            let p = ProposedViewSize(width: bounds.width, height: nil)
            let y = BakerFramedGeometry.topInset(field: height, content: view.sizeThatFits(p).height, golden: golden,
                                                 fieldTop: fieldTop, screen: screen)
            view.place(at: CGPoint(x: bounds.midX, y: bounds.minY + y), anchor: .top, proposal: p)
        }
    }
}

#if canImport(UIKit)
/// Reports the hosting window's height: the "screen" of the golden horizon, also in split view.
private struct WindowHeightReader: UIViewRepresentable {
    let report: (CGFloat) -> Void
    func makeUIView(context: Context) -> Probe { Probe(report: report) }
    func updateUIView(_ view: Probe, context: Context) { view.report = report }

    final class Probe: UIView {
        var report: (CGFloat) -> Void
        init(report: @escaping (CGFloat) -> Void) {
            self.report = report
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            isAccessibilityElement = false
        }
        required init?(coder: NSCoder) { nil }
        override func didMoveToWindow() { super.didMoveToWindow(); send() }
        override func layoutSubviews() { super.layoutSubviews(); send() }
        private func send() {
            guard let height = window?.bounds.height else { return }
            DispatchQueue.main.async { [report] in report(height) }
        }
    }
}
#endif

public enum BakerSetState: String, Sendable { case completed, active, pending }

/// Supply the range of loads for this exercise and one common plot height for every set.
public struct BakerSetMonolith: View {
    public let load: Double, range: ClosedRange<Double>, state: BakerSetState, label: String
    public let height: CGFloat
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduced
    public init(load: Double, range: ClosedRange<Double>, state: BakerSetState, label: String, height: CGFloat = 92) {
        self.load = load; self.range = range; self.state = state; self.label = label; self.height = height
    }
    public var body: some View {
        let p = scheme.paperPalette
        VStack(spacing: 6) {
            Rectangle()
                .fill(state == .completed ? p.ink.color : state == .pending ? p.pendingSet.color : p.paper.color)
                .overlay { Rectangle().strokeBorder(state == .active ? p.ink.color : .clear, lineWidth: 1) }
                .frame(height: height * BakerFramedGeometry.monolithFraction(load: load, range: range))
                .offset(y: !reduced && state == .active ? -2 : 0)
                .frame(height: height, alignment: .bottom)
            Text(label).bakerType(state == .active ? BakerType.metadataItalic : BakerType.metadata)
                .foregroundStyle(state == .active ? p.ink.color : p.ink3.color)
        }
        .animation(BakerMotion.resolved(BakerMotion.monolithLock, reduceMotion: reduced), value: state)
        .accessibilityElement(children: .ignore).accessibilityLabel(label)
        .accessibilityValue(BakerLocalization().text("fe." + state.rawValue))
    }
}

/// Clipped photographic field with the breathing hairline below it (gallery screen 43).
/// The photo fills the caller's frame, so `Color.clear.aspectRatio(1, contentMode: .fit)
/// .overlay { BakerExposureBreath(image:) }` gives a square photo. The 72 pt rule hangs 22 pt
/// below that frame without taking layout space: leave at least 24 pt under it.
/// On screen 43 host it under cover-dark: `.environment(\.colorScheme, .dark)`, so a light-mode
/// launch still gets the Parchment rule and rule-s strokes.
/// A still exposure under Reduce Motion costs no animation ticks.
public struct BakerExposureBreath: View {
    /// Space between the photo's bottom edge and the rule.
    public static let ruleGap: CGFloat = 22
    private let image: Image
    @State private var start = Date()
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.colorScheme) private var scheme
    public init(image: Image) { self.image = image }
    public var body: some View {
        let p = scheme.paperPalette
        TimelineView(.animation(paused: reduced)) { tick in
            let frame = BakerMotion.exposureFrame(elapsed: tick.date.timeIntervalSince(start), reduced: reduced)
            GeometryReader { proxy in
                image.resizable().scaledToFill().frame(width: proxy.size.width, height: proxy.size.height)
                    .scaleEffect(frame.photoScale)
                    .frame(width: proxy.size.width, height: proxy.size.height).clipped()
                    .overlay(BakerColors.coverDark.paper.color.opacity(frame.veilOpacity))
            }
            .clipShape(RoundedRectangle(cornerRadius: 6.5))
            .overlay { RoundedRectangle(cornerRadius: 6.5).strokeBorder(p.ruleStrong.color, lineWidth: 1) }
            .overlay(alignment: .bottom) {
                // A 72 pt rule-s track; the ink fill breathes in width and opacity.
                Rectangle().fill(p.ruleStrong.color)
                    .overlay {
                        Rectangle().fill(p.ink.color)
                            .scaleEffect(x: frame.ruleScale, y: 1).opacity(frame.ruleOpacity)
                    }
                    .frame(width: 72, height: 2).clipped()
                    .offset(y: Self.ruleGap + 2)
            }
        }.accessibilityHidden(true)
    }
}

public extension View {
    /// Apply above the bottom safe-area inset. Change notice to a fresh ID on each save.
    /// `actionTitle` defaults to Undo. Pass another title ("Go") for a destination, or nil for a
    /// notice with no button; `undo` then runs only for a titled action.
    /// The toast doesn't speak: the caller posts the VoiceOver announcement for the save.
    func bakerUndoToast(notice: Binding<UUID?>, covered: Bool, message: String,
                        actionTitle: String? = BakerLocalization().text("s3.undo"),
                        undo: @escaping () -> Void) -> some View {
        modifier(FramedToast(notice: notice, covered: covered, message: message, actionTitle: actionTitle, undo: undo))
    }
}

private struct FramedToast: ViewModifier {
    @Binding var notice: UUID?
    let covered: Bool, message: String, actionTitle: String?, undo: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.dynamicTypeSize) private var size
    @State private var previous: UUID?
    @State private var remaining: Duration = .zero
    @State private var started: ContinuousClock.Instant?
    private struct ClockKey: Equatable { let id: UUID?; let covered: Bool }

    func body(content: Content) -> some View {
        content.overlay(alignment: .bottom) {
            if notice != nil && !covered {
                let p = scheme.paperPalette
                let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 6))
                layout {
                    Text(message).bakerType(BakerType.body).frame(minHeight: 44)
                    if let actionTitle {
                        if !size.isAccessibilitySize { Text(verbatim: "·").accessibilityHidden(true) }
                        Button(actionTitle) {
                            BakerHaptic.light.fire()
                            notice = nil
                            undo()
                        }.buttonStyle(.plain).bakerType(BakerType.bodyMedium).frame(minHeight: 44)
                    }
                }
                .padding(.horizontal, 18).padding(.vertical, 2)
                .foregroundStyle(p.paper.color).background(p.ink.color, in: Capsule())
                .padding(.horizontal, 12).padding(.bottom, 8)
                .transition(.opacity)
            }
        }
        .animation(BakerMotion.resolved(BakerMotion.reveal, reduceMotion: reduced), value: notice)
        .task(id: ClockKey(id: notice, covered: covered)) {
            let now = ContinuousClock.now
            if previous != notice {
                previous = notice
                remaining = .seconds(BakerMotion.toastDuration(voiceOver: voiceOver))
            } else if let started {
                remaining -= started.duration(to: now)
            }
            started = nil
            guard let current = notice, !covered else { return }
            started = now
            do { try await Task.sleep(for: max(.zero, remaining)) } catch { return }
            if notice == current { notice = nil }
        }
    }
}

#if canImport(UIKit)
import UIKit

@MainActor public enum BakerNavigation {
    /// Update future and visible controls without rebuilding the navigation stack.
    public static func install(fontPreference: FontPreference = .editorial, textSizePreference: TextSizePreference = .system) {
        let ink = UIColor(BakerSemanticColor.primaryLabel.color)
        let bar = UINavigationBarAppearance()
        bar.configureWithTransparentBackground()
        bar.backgroundColor = UIColor(BakerSemanticColor.page.color)
        bar.shadowColor = .clear
        bar.titleTextAttributes = [.font: scaled(BakerType.navigation, .headline, cap: barCap, preference: fontPreference, textSize: textSizePreference), .foregroundColor: ink]
        bar.largeTitleTextAttributes = [.font: scaled(BakerType.large, .largeTitle, cap: nil, preference: fontPreference, textSize: textSizePreference), .foregroundColor: ink]
        let attributes: [NSAttributedString.Key: Any] = [.font: scaled(BakerType.body, .body, cap: barCap, preference: fontPreference, textSize: textSizePreference),
                                                         .foregroundColor: UIColor(BakerSemanticColor.secondaryLabel.color)]
        bar.buttonAppearance.normal.titleTextAttributes = attributes
        let confirmation: [NSAttributedString.Key: Any] = [
            .font: scaled(BakerType.bodyMedium, .body, cap: barCap, preference: fontPreference, textSize: textSizePreference),
            .foregroundColor: UIColor.label
        ]
        bar.doneButtonAppearance.normal.titleTextAttributes = confirmation
        bar.doneButtonAppearance.highlighted.titleTextAttributes = confirmation
        var disabledConfirmation = confirmation
        disabledConfirmation[.foregroundColor] = UIColor.tertiaryLabel
        bar.doneButtonAppearance.disabled.titleTextAttributes = disabledConfirmation
        bar.backButtonAppearance.normal.titleTextAttributes = attributes
        let back = UIImage(systemName: "chevron.backward", withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .light))
        bar.setBackIndicatorImage(back, transitionMaskImage: back)
        func applyBar(_ navigationBar: UINavigationBar) {
            navigationBar.standardAppearance = bar
            navigationBar.compactAppearance = bar
            navigationBar.scrollEdgeAppearance = bar
            navigationBar.compactScrollEdgeAppearance = bar
            navigationBar.tintColor = ink
        }
        func segmentColor(_ key: KeyPath<BakerPalette, BakerColorToken>) -> UIColor {
            UIColor(Color(bakerLightHex: BakerColors.light[keyPath: key].hex, darkHex: BakerColors.dark[keyPath: key].hex))
        }
        func applySegments(_ segments: UISegmentedControl) {
            segments.backgroundColor = segmentColor(\.segmentTrack)
            segments.selectedSegmentTintColor = UIColor { traits in
                traits.userInterfaceStyle == .dark
                    ? UIColor(white: 1.0, alpha: 0.24)
                    : UIColor(Color(hex: BakerColors.light.segmentThumb.hex))
            }
            let normalText = UIColor { traits in
                traits.userInterfaceStyle == .dark
                    ? UIColor(white: 1.0, alpha: 0.82)
                    : UIColor(white: 0.0, alpha: 0.72)
            }
            segments.setTitleTextAttributes([.font: scaled(BakerType.body, .body, cap: barCap, preference: fontPreference, textSize: textSizePreference),
                                            .foregroundColor: normalText], for: .normal)
            segments.setTitleTextAttributes([.font: scaled(BakerType.bodyMedium, .body, cap: barCap, preference: fontPreference, textSize: textSizePreference),
                                            .foregroundColor: segmentColor(\.ink)], for: .selected)
        }
        applyBar(UINavigationBar.appearance())
        applySegments(UISegmentedControl.appearance())
        // UIAppearance applies when a view enters a window. Refresh existing controls in place.
        func refresh(_ view: UIView) {
            if let bar = view as? UINavigationBar { applyBar(bar) }
            if let segments = view as? UISegmentedControl {
                applySegments(segments)
            }
            for child in view.subviews { refresh(child) }
        }
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            for window in scene.windows { refresh(window) }
        }
    }

    /// Inline titles, bar buttons and native segments live in fixed-height chrome, so they stop
    /// growing at 22 pt, as the system bars do. Large titles scale freely.
    public static let barCap: CGFloat = 22

    /// UIKit reads these attributes once, at the content size the app launches with.
    /// The font is re-resolved at the scaled size so Newsreader's optical size follows it.
    private static func scaled(_ token: BakerTypeToken, _ style: UIFont.TextStyle, cap: CGFloat?, preference: FontPreference, textSize: TextSizePreference) -> UIFont {
        let metrics = UIFontMetrics(forTextStyle: style)
        let base = token.resolvedFont(at: token.size, preference: preference) as UIFont
        let traits = textSize.contentSizeCategory.map { UITraitCollection(preferredContentSizeCategory: $0) }
        let font = metrics.scaledFont(for: base, compatibleWith: traits)
        return token.resolvedFont(at: min(font.pointSize, cap ?? font.pointSize), preference: preference) as UIFont
    }
}
#endif
