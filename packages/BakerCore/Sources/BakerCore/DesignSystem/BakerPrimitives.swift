import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// What a ruler weighs in: the symbol a readout prints, the words VoiceOver says, and how many
/// fraction digits a value needs at a given step.
public enum BakerScaleUnit: Hashable, Sendable {
    case grams, millilitres, kilograms, pounds, centimetres, kcal, reps, minutes, seconds, kilogramsPerWeek
    /// A food's own portion, such as "1 cup": printed as its label, spoken as the Portion sheet reads
    /// a serving ("1.5 × 1 cup").
    case portion(String)

    /// The symbol a readout prints beside the value ("kg").
    public var symbol: String {
        let l10n = BakerLocalization()
        switch self {
        case .grams: return l10n.text("scale.grams")
        case .millilitres: return l10n.text("scale.millilitres")
        case .kilograms: return l10n.text("scale.kilograms")
        case .pounds: return l10n.text("scale.pounds")
        case .centimetres: return l10n.text("scale.centimetres")
        case .kcal: return l10n.text("scale.kcal")
        case .reps: return l10n.text("scale.reps")
        case .minutes: return l10n.text("scale.minutes")
        case .seconds: return l10n.text("scale.seconds")
        case .kilogramsPerWeek: return l10n.text("scale.kilogramsPerWeek")
        case .portion(let label): return label
        }
    }

    /// The fraction digits a value needs at `step`: 0 for 1 or 5, 1 for 0.5 or 0.1, 2 for 0.05.
    public static func fractionDigits(step: Double) -> Int {
        guard step > 0, step.isFinite else { return 0 }
        for digits in 0...3 {
            let scaled = step * pow(10, Double(digits))
            if abs(scaled - scaled.rounded()) < 1e-9 { return digits }
        }
        return 3
    }

    /// The value as VoiceOver reads it: "74.5 kilograms", "1 kilogram", "0.5 kilograms a week".
    /// At most the step's fraction digits; a trailing zero is not read.
    public func spoken(_ value: Double, step: Double) -> String {
        let digits = Self.fractionDigits(step: step)
        let number = value.formatted(.number.locale(Locale(identifier: "en_US")).grouping(.never)
            .precision(.fractionLength(0...digits)))
        let one = value.rounded(toPlaces: digits) == 1
        let l10n = BakerLocalization()
        let word: String
        switch self {
        case .grams: word = l10n.text(one ? "scale.word.gram" : "scale.word.grams")
        case .millilitres: word = l10n.text(one ? "scale.word.millilitre" : "scale.word.millilitres")
        case .kilograms: word = l10n.text(one ? "scale.word.kilogram" : "scale.word.kilograms")
        case .pounds: word = l10n.text(one ? "scale.word.pound" : "scale.word.pounds")
        case .centimetres: word = l10n.text(one ? "scale.word.centimetre" : "scale.word.centimetres")
        case .kcal: word = l10n.text(one ? "scale.word.calorie" : "scale.word.calories")
        case .reps: word = l10n.text(one ? "scale.word.rep" : "scale.word.reps")
        case .minutes: word = l10n.text(one ? "scale.word.minute" : "scale.word.minutes")
        case .seconds: word = l10n.text(one ? "scale.word.second" : "scale.word.seconds")
        case .kilogramsPerWeek: word = l10n.text(one ? "scale.word.kilogramPerWeek" : "scale.word.kilogramsPerWeek")
        case .portion(let label):
            // As the Portion sheet reads it: "1 cup", "1.5 × 1 cup".
            return FoodServingText.serving(label: label, quantity: value.rounded(toPlaces: digits))
        }
        return l10n.text("scale.spoken", values: ["value": number, "unit": word])
    }
}

private extension Double {
    func rounded(toPlaces digits: Int) -> Double {
        let scale = pow(10, Double(digits))
        return (self * scale).rounded() / scale
    }
}

/// The prototype's ruler (`core.js` `ruler`): ticks pass under the crust needle and the value snaps to
/// the step. The ticks are drawn, only those on screen, so a 2,701-step ruler costs what a 40-step one
/// does. Their offset comes from the bound value, so the ruler opens on it wherever it is placed, pushed
/// or in a sheet. A drag moves the ticks with the finger from touch-down and lands on the step nearest
/// where the finger lifts; a flick glides on, frame by frame, writing each step it passes, and a touch
/// stops it where it is (`BakerGeometry.Ruler`).
public struct BakerScale: View {
    public init(value: Binding<Double>, range: ClosedRange<Double>, step: Double, major: Int, label: String, unit: BakerScaleUnit,
                ghost: Double? = nil) {
        self._value = value
        self.range = range
        self.step = step
        self.major = major
        self.label = label
        self.unit = unit
        self.ghost = ghost
    }

    /// Spacing between ticks, in points (`RULER_PX`).
    public static let tickSpacing: CGFloat = 12
    /// Tick numerals: 12 pt with their baseline at y 58 (`core.js` `<text y="58" font-size="12">`).
    static let numeralSize: CGFloat = 12
    static let numeralBaseline: CGFloat = 58
    /// A text box's top sits one ascender above its baseline.
    static var numeralTop: CGFloat {
        #if canImport(UIKit)
        BakerGeometry.textTop(baseline: numeralBaseline, ascender: UIFont.systemFont(ofSize: numeralSize).ascender)
        #else
        BakerGeometry.textTop(baseline: numeralBaseline, ascender: NSFont.systemFont(ofSize: numeralSize).ascender)
        #endif
    }

    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let major: Int
    let label: String
    let unit: BakerScaleUnit
    /// A dashed tick that stays where an earlier estimate was, such as the model's grams.
    let ghost: Double?
    /// The drag's and the glide's state. A reference, so every pan callback and glide frame reads what
    /// the last one wrote, without waiting for SwiftUI to commit state.
    @State private var drag = RulerDrag()
    /// The ticks' offset while a drag or a glide moves them; nil when they rest on the value's step.
    @State private var dragged: CGFloat?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme

    private var count: Int { BakerGeometry.Ruler.count(range: range, step: step) }

    /// The step under the needle for the bound value, kept on the ruler even when the value is outside its range.
    private var selectedIndex: Int { BakerGeometry.Ruler.index(for: value, range: range, step: step) }

    private func select(_ proposed: Double) {
        let next = BakerGeometry.select(proposed, range: range, step: step, major: major)
        guard value != next.value else { return }
        value = next.value
        (next.round ? BakerHaptic.light : .selection).fire()
    }

    /// Writes the step a drag reached. A value between steps (113 g at step 5) keeps its value until a
    /// drag reaches another step. Compared with the step this drag last wrote, not the bound value,
    /// which a parent may hand back a frame late.
    private func select(index: Int) {
        guard index != (drag.index ?? selectedIndex) else { return }
        drag.index = index
        select(range.lowerBound + Double(index) * step)
    }

    /// A touch-down stops a glide where it is on screen; a drag then starts from there.
    private func touched() {
        drag.glider.stop()
    }

    /// A touch that never became a drag lets a glide it caught settle onto the nearest step.
    private func released() {
        guard drag.start == nil, let live = drag.live else { return }
        glide(BakerGeometry.Ruler.Glide(from: Double(live), velocity: 0, count: count, spacing: Double(Self.tickSpacing)))
    }

    private func move(_ translation: CGFloat) {
        let spacing = Double(Self.tickSpacing)
        drag.glider.stop()
        let start = drag.start ?? drag.live ?? CGFloat(BakerGeometry.Ruler.offset(index: selectedIndex, spacing: spacing))
        drag.start = start
        let offset = CGFloat(BakerGeometry.Ruler.dragged(from: Double(start), translation: Double(translation), count: count, spacing: spacing))
        show(offset)
    }

    /// Puts the ticks at `offset` and writes the step under the needle, with its haptic: every frame of
    /// a drag or a glide, as the prototype's scroll handler (`mountRuler`) writes every step it reaches.
    private func show(_ offset: CGFloat) {
        var still = Transaction()
        still.disablesAnimations = true
        drag.live = offset
        withTransaction(still) { dragged = offset }
        select(index: BakerGeometry.Ruler.step(at: Double(offset), count: count, spacing: Double(Self.tickSpacing)))
    }

    private func lift(velocity: CGFloat) {
        guard drag.start != nil, let live = drag.live else { drag.start = nil; drag.index = nil; return }
        drag.start = nil
        glide(BakerGeometry.Ruler.Glide(from: Double(live), velocity: Double(-velocity), count: count, spacing: Double(Self.tickSpacing)))
    }

    /// Runs a glide frame by frame from the lift to its landing; under Reduce Motion it lands at once.
    private func glide(_ glide: BakerGeometry.Ruler.Glide) {
        guard !reduceMotion else { return rest(on: glide.landing) }
        drag.glider.run(glide) { offset, done in
            if done { rest(on: glide.landing) } else { show(offset) }
        }
    }

    /// The ruler left the screen (a sheet closed, a screen popped or covered, a row collapsed): a glide
    /// stops where it is without writing again, so the last step written stays, and nothing lands after
    /// a Save has read the value.
    private func left() {
        drag.glider.stop()
        dragged = nil
        drag.start = nil
        drag.live = nil
        drag.index = nil
    }

    private func rest(on index: Int) {
        drag.glider.stop()
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) {
            select(index: index)
            dragged = nil
        }
        drag.live = nil
        drag.index = nil
    }

    public var body: some View {
        let p = scheme == .dark ? BakerColors.dark : BakerColors.light
        let resting = CGFloat(BakerGeometry.Ruler.offset(index: selectedIndex, spacing: Double(Self.tickSpacing)))
        RulerTicks(offset: dragged ?? resting, count: count, major: major, lower: range.lowerBound, step: step,
                   ghost: ghost.flatMap { range.contains($0) && step > 0 ? ($0 - range.lowerBound) / step : nil },
                   ink: p.textPrimary.color, ghostInk: p.textSecondary.color, sparkleInk: p.textTertiary.color)
            // A value changed from outside (VoiceOver, a typed weight) moves the ticks to it.
            .transaction(value: selectedIndex) { transaction in
                if transaction.animation == nil, dragged == nil, !reduceMotion { transaction.animation = BakerMotion.snap }
            }
            // An alpha mask, so the edges fade into whatever ground the ruler sits on; no `--ruler-bg` is needed.
            .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.22),
                                        .init(color: .black, location: 0.78), .init(color: .clear, location: 1)],
                                 startPoint: .leading, endPoint: .trailing))
            .overlay(alignment: .top) {
                Rectangle().fill(p.ink.color)
                    .frame(width: 1.5, height: 46).allowsHitTesting(false)
            }
            .overlay { BakerRulerPan(touched: touched, released: released, changed: move, ended: lift) }
            .onDisappear(perform: left)
            .frame(height: 70)
            .accessibilityElement()
            .accessibilityLabel(label)
            .accessibilityValue(unit.spoken(value, step: step))
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: select(value + step)
                case .decrement: select(value - step)
                @unknown default: break
                }
            }
    }
}

/// A drag's and a glide's state, kept outside SwiftUI's state so every callback reads the latest.
private final class RulerDrag {
    /// Where the ticks were when the drag began; nil between drags.
    var start: CGFloat?
    /// The ticks' offset on screen while a drag or a glide moves them; nil at rest.
    var live: CGFloat?
    /// The step this drag or glide last wrote.
    var index: Int?
    @MainActor lazy var glider = RulerGlider()
}

/// The ticks, numerals and ghost at one offset. Animatable, so a settle or an outside change slides them.
private struct RulerTicks: View, Animatable {
    @Environment(\.bakerFontPreference) private var preference
    var offset: CGFloat
    let count: Int
    let major: Int
    let lower: Double
    let step: Double
    /// The ghost's position in steps, when it is on the ruler.
    let ghost: Double?
    let ink: Color
    let ghostInk: Color
    let sparkleInk: Color

    var animatableData: CGFloat {
        get { offset }
        set { offset = newValue }
    }

    var body: some View {
        Canvas { context, size in
            let spacing = BakerScale.tickSpacing
            // Tick i is the centre of the needle when the offset is i steps (`BakerGeometry.Ruler`).
            func x(_ position: Double) -> CGFloat { size.width / 2 + CGFloat(position) * spacing - offset }
            guard let ticks = BakerGeometry.Ruler.visible(offset: Double(offset), width: Double(size.width),
                                                         spacing: Double(spacing), count: count) else { return }
            for tick in ticks {
                let kind = BakerGeometry.tick(tick, major: major)
                let big = kind == .major
                let top: CGFloat = big ? 6 : kind == .mid ? 14 : 20
                let width: CGFloat = big ? 1 : 0.5
                context.fill(Path(CGRect(x: x(Double(tick)) - width / 2, y: top, width: width, height: 40 - top)),
                             with: .color(ink.opacity(big ? 0.9 : 0.38)))
                if big {
                    // The prototype's 12 pt numerals have their baseline at y 58, below the 46 pt needle.
                    // They stay compact at every text size; the readout above the ruler scales.
                    let numeral = context.resolve(Text((lower + Double(tick) * step).formatted())
                        .font(Font(BakerType.metadata.resolvedFont(at: BakerScale.numeralSize, preference: preference))).monospacedDigit()
                        .foregroundStyle(ghostInk))
                    // Whole or not at all: a numeral that would cross the ruler's edge is left out, and one
                    // arriving fades in over 12 pt, so the ends never show a cut "00" or "2,".
                    let half = numeral.measure(in: size).width / 2
                    let room = min(x(Double(tick)) - half, size.width - x(Double(tick)) - half)
                    if room > 0 {
                        var faded = context
                        faded.opacity = min(1, room / 12)
                        faded.draw(numeral, at: CGPoint(x: x(Double(tick)), y: BakerScale.numeralTop), anchor: .top)
                    }
                }
            }
            if let ghost {
                // On the ticks' own axis, so it moves with them.
                var line = Path()
                line.move(to: CGPoint(x: x(ghost), y: 4))
                line.addLine(to: CGPoint(x: x(ghost), y: 40))
                context.stroke(line, with: .color(ghostInk), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [3, 3]))
                let sparkle = context.resolve(Text(Image(systemName: "sparkle")).font(.system(size: 8, weight: .bold)).foregroundStyle(sparkleInk))
                context.draw(sparkle, at: CGPoint(x: x(ghost), y: 41), anchor: .top)
            }
        }
        .accessibilityHidden(true)
    }
}

#if canImport(UIKit)
/// A horizontal pan over the ruler. It begins only for a sideways drag, so a vertical drag that starts
/// on the ruler still scrolls the page, and it reports the finger's travel from touch-down: the ticks
/// stay under the finger even though the pan is recognised a few points in. It also reports the
/// touch-down itself, which stops a glide, and a touch that lifts without dragging.
private struct BakerRulerPan: UIViewRepresentable {
    let touched: () -> Void
    let released: () -> Void
    let changed: (CGFloat) -> Void
    let ended: (CGFloat) -> Void

    /// The leading strip, in points, where a back swipe starts instead of a ruler drag.
    static let backSwipeEdge: CGFloat = 24

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        view.isAccessibilityElement = false
        view.accessibilityElementsHidden = true
        let pan = TouchDownPan(target: context.coordinator, action: #selector(Coordinator.pan(_:)))
        // One finger: a second one would move the touch centroid and jump the ticks.
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        pan.touchedDown = { [weak coordinator = context.coordinator] in coordinator?.touchedDown() }
        pan.finished = { [weak coordinator = context.coordinator] in coordinator?.finished() }
        view.addGestureRecognizer(pan)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.parent = self
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: BakerRulerPan
        /// Whether the current touch became a drag.
        private var dragging = false
        init(_ parent: BakerRulerPan) { self.parent = parent }

        func touchedDown() {
            dragging = false
            parent.touched()
        }

        /// The recogniser resets after every touch: one that never became a drag (a tap, or a vertical
        /// drag the page took) releases a glide it caught.
        func finished() {
            if !dragging { parent.released() }
            dragging = false
        }

        @objc func pan(_ recognizer: TouchDownPan) {
            let travel = recognizer.location(in: recognizer.view).x - recognizer.origin.x
            switch recognizer.state {
            case .began:
                dragging = true
                parent.changed(travel)
            case .changed: parent.changed(travel)
            case .ended:
                parent.changed(travel)
                // UIKit keeps the last moving velocity through a pause; a finger held still lifts at rest.
                parent.ended(recognizer.heldStill ? 0 : recognizer.velocity(in: recognizer.view).x)
            case .cancelled, .failed: parent.ended(0)
            default: break
            }
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            // Measured from touch-down: a slow drag reaches here with a zero `translation`, because UIKit
            // starts that from where the finger crossed its slop.
            guard let pan = gestureRecognizer as? TouchDownPan else { return true }
            let location = pan.location(in: pan.view)
            return abs(location.x - pan.origin.x) > abs(location.y - pan.origin.y)
        }

        /// The back swipe wins at the leading edge. A touch that starts in the edge strip of a screen that
        /// can go back is not the ruler's at all: the navigation controller's edge swipe (a private class,
        /// not a `UIScreenEdgePanGestureRecognizer`) gives up on a touch a sideways pan also tracks, so a
        /// failure requirement alone does not hold. The strip lies in the ruler's faded edge.
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard let window = gestureRecognizer.view?.window,
                  navigations(above: gestureRecognizer.view).contains(where: { $0.viewControllers.count > 1 }) else { return true }
            let x = touch.location(in: window).x
            let leading = window.effectiveUserInterfaceLayoutDirection == .rightToLeft ? window.bounds.width - x : x
            return leading > BakerRulerPan.backSwipeEdge
        }

        /// Any other edge swipe wins too: the ruler waits for it, and it fails at once away from its edge.
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRequireFailureOf otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            otherGestureRecognizer is UIScreenEdgePanGestureRecognizer
        }

        /// A page or sheet that scrolls waits for the ruler: a sideways drag is the ruler's, and the
        /// ruler gives up at once on a vertical drag, so the page still scrolls from it. On iOS 26 the
        /// content back swipe waits for it too, as UIKit's header asks of a view that pans sideways.
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            if otherGestureRecognizer.view is UIScrollView { return true }
            if #available(iOS 26.0, *) {
                return navigations(above: gestureRecognizer.view).contains { $0.interactiveContentPopGestureRecognizer === otherGestureRecognizer }
            }
            return false
        }

        /// Found on every touch, so a ruler pushed after it was built still finds its navigation controller.
        /// Only those whose view holds the ruler: a presented sheet's responder chain runs on to the
        /// controller that presented it, whose back swipe can't start over the sheet.
        private func navigations(above view: UIView?) -> [UINavigationController] {
            guard let view else { return [] }
            var found: [UINavigationController] = []
            var responder: UIResponder? = view
            while let current = responder {
                if let navigation = current as? UINavigationController, view.isDescendant(of: navigation.view) { found.append(navigation) }
                responder = current.next
            }
            return found
        }
    }
}

/// A pan that remembers where its first finger went down and whether it paused before lifting.
private final class TouchDownPan: UIPanGestureRecognizer {
    /// A finger still this long before it lifts carries no momentum.
    static let pause: TimeInterval = 0.05
    private(set) var origin: CGPoint = .zero
    private var lastMove: TimeInterval = 0
    private(set) var heldStill = false
    var touchedDown: (() -> Void)?
    var finished: (() -> Void)?
    private var touching = false

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        if state == .possible, !touching, let touch = touches.first {
            origin = touch.location(in: view)
            lastMove = touch.timestamp
            heldStill = false
            touching = true
            touchedDown?()
        }
        super.touchesBegan(touches, with: event)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        if let touch = touches.first { lastMove = touch.timestamp }
        super.touchesMoved(touches, with: event)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        if let touch = touches.first { heldStill = touch.timestamp - lastMove > Self.pause }
        super.touchesEnded(touches, with: event)
    }

    override func reset() {
        super.reset()
        if touching {
            touching = false
            finished?()
        }
    }
}

/// Runs a glide one display frame at a time.
@MainActor
private final class RulerGlider: NSObject {
    private var link: CADisplayLink?
    private var startTime: CFTimeInterval?
    private var glide: BakerGeometry.Ruler.Glide?
    private var frame: ((CGFloat, Bool) -> Void)?

    func run(_ glide: BakerGeometry.Ruler.Glide, frame: @escaping (CGFloat, Bool) -> Void) {
        stop()
        self.glide = glide
        self.frame = frame
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func tick(_ link: CADisplayLink) {
        guard let glide, let frame else { return stop() }
        let start = startTime ?? link.timestamp
        startTime = start
        let elapsed = link.targetTimestamp - start
        let done = glide.isDone(at: elapsed)
        // Stop first, so a frame that starts another glide is not cancelled by this one.
        if done { stop() }
        frame(CGFloat(done ? glide.target : glide.offset(at: elapsed)), done)
    }

    func stop() {
        link?.invalidate()
        link = nil
        startTime = nil
        glide = nil
        frame = nil
    }
}
#else
private struct BakerRulerPan: View {
    let touched: () -> Void
    let released: () -> Void
    let changed: (CGFloat) -> Void
    let ended: (CGFloat) -> Void

    var body: some View {
        Color.clear.contentShape(Rectangle()).gesture(
            DragGesture(minimumDistance: 4)
                .onChanged { changed($0.translation.width) }
                .onEnded { changed($0.translation.width); ended($0.velocity.width) }
        )
    }
}

/// Without a display link the ruler lands at once.
@MainActor
private final class RulerGlider {
    func run(_ glide: BakerGeometry.Ruler.Glide, frame: @escaping (CGFloat, Bool) -> Void) { frame(CGFloat(glide.target), true) }
    func stop() {}
}
#endif

public struct BakerOutbound: View {
    public init(name: String, onDark: Bool = false) {
        self.name = name
        self.onDark = onDark
    }

    let onDark: Bool
    let name: String

    @Environment(\.colorScheme) private var scheme
    public var body: some View {
        let palette = onDark ? BakerColors.coverDark : (scheme == .dark ? BakerColors.dark : BakerColors.light)
        Text(name)
            .bakerType(BakerType.metadata)
            .foregroundStyle(palette.ink2.color)
            .accessibilityLabel(BakerLocalization().text("privacy.outbound", values: ["name": name]))
    }
}

public enum BakerMacro: CaseIterable, Sendable {
    case protein, carbs, fat
    public func color(in palette: BakerPalette) -> Color {
        switch self {
        case .protein: palette.macroProtein.color
        case .carbs: palette.macroCarbs.color
        case .fat: palette.macroFat.color
        }
    }
}

public struct BakerPhoneMark: View {
    public init(label: String? = nil) {
        self.label = label
    }

    let label: String?
    public var body: some View { Image(systemName: "iphone").accessibilityLabel(label ?? BakerLocalization().text("privacy.phone")) }
}

