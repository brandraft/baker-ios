import SwiftUI
import BakerNutrition

// The capture surface's dark chrome (prototype `.log-cam`) and its Label mode: the glass, the
// reticle, the OLED ground, the error shake, and the label read on this iPhone.

/// DEBUG screenshot and UI-test routes: the simulator has no camera, so the capture surface draws
/// a fixture frame instead of the live camera. `-state permission-denied` or `-state error`
/// selects the denied camera and the error rows.
enum NativeScannerFixture {
    static var isActive: Bool { DevRouteGate.isEnabled && CommandLine.arguments.contains("-devScreen") }
    static var state: String? {
        guard isActive, let index = CommandLine.arguments.firstIndex(of: "-state"),
              CommandLine.arguments.indices.contains(index + 1) else { return nil }
        return CommandLine.arguments[index + 1]
    }
}

// MARK: - Cover chrome

/// `.glass-d`: the dark glass of camera controls, the same in both appearances.
struct NativeCoverGlass: ViewModifier {
    var cornerRadius: CGFloat
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .foregroundStyle(BakerColors.coverDark.ink.color)
            .background { NativeCameraGlass(shape: shape) }
            .environment(\.colorScheme, .dark)
    }
}

extension View {
    func nativeCoverGlass(cornerRadius: CGFloat = 999) -> some View { modifier(NativeCoverGlass(cornerRadius: cornerRadius)) }
}

/// The capture aperture stays in place when the camera recognizes a label.
struct NativeCoverReticle: View {
    let locked: Bool

    var body: some View {
        RoundedRectangle(cornerRadius: 6)
            .strokeBorder(locked ? BakerColors.coverDark.ink.color : BakerColors.coverDark.ruleStrong.color, lineWidth: 1)
        .accessibilityHidden(true)
    }
}

/// The OLED ground when no live frame is drawn.
struct NativeCoverGround: View {
    var body: some View {
        BakerColors.coverDark.paper.color
            .ignoresSafeArea()
            .accessibilityHidden(true)
    }
}

/// The "Error" row of the motion table: one 3 pt horizontal shake over 300 ms with the
/// warning haptic. Under Reduce Motion nothing moves; the haptic still tells.
struct NativeErrorShake: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let trigger: Int
    let feedback: Bool

    func body(content: Content) -> some View {
        let amplitude: CGFloat = reduceMotion ? 0 : 3
        return content
            .sensoryFeedback(.warning, trigger: trigger) { _, new in feedback && new > 0 }
            .keyframeAnimator(initialValue: CGFloat.zero, trigger: trigger) { view, offset in
                view.offset(x: offset)
            } keyframes: { _ in
                LinearKeyframe(-amplitude, duration: 0.1)
                LinearKeyframe(amplitude, duration: 0.1)
                LinearKeyframe(0, duration: 0.1)
            }
    }
}

extension View {
    func nativeErrorShake(_ trigger: Int, feedback: Bool = true) -> some View {
        modifier(NativeErrorShake(trigger: trigger, feedback: feedback))
    }
}

/// Type that the S1 table lacks but these screens set: the describe box (21/1.42 New York),
/// the review quote, the found card's calories, and the monospaced barcode digits.
enum NativeLogType {
    static let describe = BakerTypeToken(face: .serif, size: 21, weight: 400, textStyle: .title3)
    static let said = BakerTypeToken(face: .serif, size: 17, weight: 400, textStyle: .body)
    static let saidSmall = BakerTypeToken(face: .serif, size: 16, weight: 400, textStyle: .callout)
    static let kcalSmall = BakerTypeToken(face: .serif, size: 17, weight: 600, textStyle: .body)
    static let kcalLarge = BakerTypeToken(face: .serif, size: 22, weight: 600, textStyle: .title2)
    static let pill = BakerTypeToken(face: .sans, size: 14, weight: 500, textStyle: .subheadline)
    static let label = BakerTypeToken(face: .sans, size: 15, weight: 500, textStyle: .subheadline)
}

// MARK: - Label mode (`label`)

/// Vision reads a captured or selected label locally. The user checks its values before applying them.
@MainActor @Observable
final class NativeLabelReadState {
    private(set) var phase: LabelReadPhase = .capture
    private(set) var boxes: [NutrientKey: CGRect] = [:]
    private(set) var captured: UIImage?
    /// A library photo has no preview crop, so it is shown whole; a camera still fills the screen as its preview did.
    private(set) var stillFromLibrary = false
    private(set) var lit: [NutrientKey] = []
    private(set) var shakes = 0
    private var task: Task<Void, Never>?

    var isReading: Bool { task != nil }
    /// The still is on screen over the live camera while it is read or its values show.
    var showsStill: Bool { captured != nil && phase.pausesScanner(hasStill: true) }

    /// DEBUG routes: the fixture label's lines, read as a still's would be.
    func read(lines: [String]) {
        start(fromLibrary: false) { state in
            state.finish(NutritionLabelParser.parse(lines))
        }
    }

    /// The shutter: a still from the running session.
    func read(still: @escaping @MainActor () async -> UIImage?) {
        start(fromLibrary: false) { state in
            await state.recognize(await still())
        }
    }

    /// A library photo.
    func read(image: UIImage?, fromLibrary: Bool) {
        start(fromLibrary: fromLibrary) { state in
            await state.recognize(image)
        }
    }

    /// Back to aiming: no still, nothing lit, no values.
    func reset() {
        cancel()
        phase = .capture
        captured = nil
        stillFromLibrary = false
        lit = []
        boxes = [:]
    }

    func cancel() {
        task?.cancel()
        task = nil
    }

    private func start(fromLibrary: Bool, _ work: @escaping @MainActor (NativeLabelReadState) async -> Void) {
        task?.cancel()
        lit = []
        boxes = [:]
        captured = nil
        stillFromLibrary = fromLibrary
        phase = .reading
        task = Task { @MainActor [weak self] in
            guard let self else { return }
            await work(self)
            if !Task.isCancelled { self.task = nil }
        }
    }

    private func recognize(_ image: UIImage?) async {
        guard !Task.isCancelled else { return }
        captured = image
        var lines: [String] = []
        if let image, let observations = try? await LabelTextRecognizer.observations(from: image) {
            lines = observations.lines
            guard !Task.isCancelled else { return }
            boxes = observations.boxes
        }
        guard !Task.isCancelled else { return }
        finish(NutritionLabelParser.parse(lines))
    }

    /// Show the recognized values together so the user can check them against the label.
    private func finish(_ reading: NutritionLabelReading) {
        phase = .reading
        let next = LabelReadPhase.after(reading)
        guard case .result = next else {
            captured = nil
            stillFromLibrary = false
            phase = .unreadable
            shakes += 1
            return
        }
        lit = LabelReadPhase.highlights(for: reading).filter { captured == nil || boxes[$0] != nil }
        phase = next
    }
}

/// The label aperture, captured image and the regions Vision recognized.
struct NativeLabelModeLayer: View {
    let read: NativeLabelReadState
    let size: CGSize

    var body: some View {
        ZStack {
            if read.showsStill, let captured = read.captured {
                if read.stillFromLibrary { NativeCoverGround() }
                Image(uiImage: captured).resizable().aspectRatio(contentMode: read.stillFromLibrary ? .fit : .fill)
                    .overlay {
                        GeometryReader { frame in
                            ForEach(read.lit, id: \.self) { key in
                                if let box = read.boxes[key] {
                                    RoundedRectangle(cornerRadius: 3, style: .continuous)  // The prototype's 3 px label-row highlight.
                                        .fill(Color.white.opacity(0.15))
                                        .overlay { RoundedRectangle(cornerRadius: 3, style: .continuous).strokeBorder(Color.white.opacity(0.8), lineWidth: 1) }
                                        .frame(width: box.width * frame.size.width, height: box.height * frame.size.height)
                                        .position(x: box.midX * frame.size.width, y: box.midY * frame.size.height)
                                }
                            }
                        }
                    }
                    .frame(width: size.width, height: size.height).clipped()
                    .accessibilityHidden(true)
            }
            // The reticle frames the camera; a library photo shown whole has nothing to frame.
            if !(read.stillFromLibrary && read.showsStill) {
                NativeCoverReticle(locked: read.phase != .capture && read.phase != .unreadable)
                    .frame(width: size.width * 0.62, height: size.height * 0.88)
                    .position(x: size.width / 2, y: size.height / 2)
            }
        }
        .frame(width: size.width, height: size.height)
        .allowsHitTesting(false)
    }
}

/// Label mode above the strip: the values pill with its ✓, or the unreadable row that shakes.
struct NativeLabelStatus: View {
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let read: NativeLabelReadState
    let l10n: BakerLocalization
    let formatter: NutritionFormatter
    let onUse: (NutritionLabelReading) -> Void

    var body: some View {
        ZStack {
            switch read.phase {
            case .result(let reading):
                valuesPill(reading)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            case .unreadable:
                HStack(spacing: 12) {
                    Image(systemName: "exclamationmark.circle").accessibilityHidden(true)
                    Text(l10n.text("s5.unreadable")).bakerType(BakerType.sub).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 16).frame(minHeight: 52)
                .nativeCoverGlass(cornerRadius: 16)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("native-label-unreadable")
            case .capture, .reading:
                EmptyView()
            }
        }
        .nativeErrorShake(read.shakes)
        .animation(BakerMotion.resolved(.snappy(duration: BakerMotion.push), reduceMotion: reduceMotion), value: read.phase)
    }

    /// The values on one baseline: the calories' numeral, "kcal", and each macro's number, its
    /// glyph centred on the digits (the S5 pill set the macros 2 pt high).
    private func valuesPill(_ reading: NutritionLabelReading) -> some View {
        let value = { (key: NutrientKey) in reading.values[key].map(formatter.number) ?? "–" }
        let announcement = l10n.text("s5.labelValues", values: ["kcal": value(.energy), "p": value(.protein), "c": value(.carbs), "f": value(.fat)])
        let layout = textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        return HStack(spacing: 12) {
            layout {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(value(.energy)).bakerType(NativeLogType.kcalLarge)
                    Text(l10n.text("v2.kcal")).bakerType(BakerType.foot).foregroundStyle(.white.opacity(0.6))
                }
                macro(.protein, value(.protein))
                macro(.carbs, value(.carbs))
                macro(.fat, value(.fat))
            }
            .monospacedDigit()
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(announcement)
            .onAppear { UIAccessibility.post(notification: .announcement, argument: announcement) }
            .accessibilityIdentifier("native-label-values")
            Button {
                onUse(reading)
            } label: {
                Image(systemName: "checkmark").font(.system(.title2, weight: .bold))
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .foregroundStyle(BakerColors.dark.onAccent.color)
                    .frame(width: 52, height: 52)
                    .background(BakerColors.dark.accent.color, in: Circle())
            }
            .buttonStyle(BakerPressStyle())
            .accessibilityLabel(l10n.text("s5.useValues"))
            .accessibilityIdentifier("native-label-use")
        }
        .foregroundStyle(.white)
        .padding(.vertical, 10).padding(.leading, 16).padding(.trailing, 10)
        .nativeCoverGlass(cornerRadius: 28)  // The prototype's 28 px label tray; no shared token.
    }

    private func macro(_ macro: BakerMacro, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(l10n.text(macro.scanLetterKey)).bakerType(BakerType.metadataItalic)
            Text(text).bakerType(BakerType.callout).fontWeight(.semibold)
        }
        .foregroundStyle(BakerColors.coverDark.ink.color)
    }
}
