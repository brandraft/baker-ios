import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

public enum BakerHaptic {
    case selection, light, medium, success, warning

    @MainActor public func fire() {
        #if canImport(UIKit)
        switch self {
        case .selection: UISelectionFeedbackGenerator().selectionChanged()
        case .light: UIImpactFeedbackGenerator(style: .light).impactOccurred()
        case .medium: UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        case .success: UINotificationFeedbackGenerator().notificationOccurred(.success)
        case .warning: UINotificationFeedbackGenerator().notificationOccurred(.warning)
        }
        #endif
    }
}

public enum BakerMotion {
    public static let welcomeSubdivision = 1.18
    public static let welcomeFirstCut = 0.16
    public static let welcomeSecondCut = 0.44
    public static let fractalDescent = 0.95
    public static let fractalFadeHalf = reducedFadeDuration / 2
    /// motion.md "Save a meal": the pile reflows over 560 ms; "Undo" plays it back in 360 ms.
    public static let saveReflow = easeOut(duration: 0.560)
    public static let undoReflow = easeOut(duration: 0.360)
    public static let monolithDuration = 0.240
    public static let monolithLock = Animation.timingCurve(0.2, 0.9, 0.25, 1.1, duration: monolithDuration)
    public static let exposureDuration = 2.6
    /// One full inhale and exhale per period, frozen at midpoint under Reduce Motion.
    public static func exposurePhase(elapsed: TimeInterval, reduced: Bool) -> Double {
        reduced ? 0.5 : (1 - cos(elapsed * 2 * .pi / exposureDuration)) / 2
    }

    /// One frame of the exposure breath (gallery `photoBreath`, `veilBreath`, `ruleBreath`).
    public struct ExposureFrame: Equatable, Sendable {
        public let photoScale: Double, veilOpacity: Double, ruleScale: Double, ruleOpacity: Double
    }

    /// The breathing frame for a phase, or the gallery's still frame under Reduce Motion.
    public static func exposureFrame(elapsed: TimeInterval, reduced: Bool) -> ExposureFrame {
        if reduced { return ExposureFrame(photoScale: 1.18, veilOpacity: 0.14, ruleScale: 0.65, ruleOpacity: 0.72) }
        let phase = exposurePhase(elapsed: elapsed, reduced: false)
        return ExposureFrame(photoScale: 1.16 + 0.035 * phase, veilOpacity: 0.08 + 0.16 * phase,
                             ruleScale: 0.28 + 0.72 * phase, ruleOpacity: 0.45 + 0.55 * phase)
    }
    public static let tap = 0.120
    public static let micro = 0.220
    public static let push = 0.440
    public static let sheet = 0.480
    /// How long a load may take before its spinner shows, so a fast load never flashes one.
    public static let loadingDelay = 0.300
    /// One sheet finishing its close before the next opens (Weigh → Choose food), as the prototype's 260 ms.
    public static let sheetHandoff = 0.260
    public static let navigation = Animation.smooth(duration: push)
    public static let snap = snap(duration: micro)

    public static func snap(duration: Double) -> Animation {
        .snappy(duration: duration, extraBounce: 0.12)
    }

    public static func easeOut(duration: Double) -> Animation {
        .timingCurve(0.16, 1, 0.3, 1, duration: duration)
    }

    /// Tap feedback on capsules and prints.
    public static let press: Animation = .snappy(duration: tap)
    /// A card settling onto the pile after a save.
    public static let settle: Animation = snap
    /// Number refresh after a mutation (not the first count-up).
    public static let numberTick: Animation = easeOut(duration: micro)
    /// Sheets and overlays appearing.
    public static let reveal: Animation = easeOut(duration: micro)
    /// A row leaving or coming back in a list: it fades, and the rows and controls below close up or open with it.
    public static let listChange: Animation = easeOut(duration: micro)
    /// Reduce Motion substitute: a short fade.
    public static let reducedFadeDuration = 0.2
    public static let reducedFade: Animation = .easeOut(duration: reducedFadeDuration)
    /// The keyboard's rise: how long to wait before scrolling a focused field above it.
    public static let keyboardRise = 0.350
    /// A toast's time on screen: 2.6 s, or 10 s while VoiceOver runs (the prototype's 2600 ms).
    public static let toastLifetime = 2.6
    public static let toastLifetimeVoiceOver = 10.0

    public static func toastDuration(voiceOver: Bool) -> Double {
        voiceOver ? toastLifetimeVoiceOver : toastLifetime
    }

    public static func resolvedTransition(_ transition: AnyTransition, reduceMotion: Bool) -> AnyTransition {
        reduceMotion ? .opacity : transition
    }

    public static func resolved(_ animation: Animation, reduceMotion: Bool) -> Animation {
        reduceMotion ? reducedFade : animation
    }
}

public struct BakerSaveNotice: View {
    @Environment(\.accessibilityReduceMotion) private var reduced
    let text: String
    let trigger: Int
    @State private var visible = false

    public init(_ text: String, trigger: Int) {
        self.text = text
        self.trigger = trigger
    }

    public var body: some View {
        Text(text)
            .bakerType(BakerType.foot)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(BakerSemanticColor.secondaryGroupedPage.color, in: Capsule())
            .opacity(visible ? 1 : 0)
            .accessibilityHidden(!visible)
            .allowsHitTesting(false)
            .task(id: trigger) {
                guard trigger > 0 else { return }
                let fade = BakerMotion.resolved(BakerMotion.reveal, reduceMotion: reduced)
                withAnimation(fade) { visible = true }
                do { try await Task.sleep(for: .seconds(1.1)) } catch { return }
                withAnimation(fade) { visible = false }
            }
    }
}

private struct BakerNumberTransition: ViewModifier {
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    let value: Double
    let animated: Bool

    func body(content: Content) -> some View {
        content
            .contentTransition(reduceMotion ? .identity : .numericText(value: value))
            .animation(animated && !reduceMotion ? BakerMotion.numberTick : nil, value: value)
    }
}

public extension View {
    func bakerNumberTransition(value: Double, animated: Bool = true) -> some View {
        modifier(BakerNumberTransition(value: value, animated: animated))
    }
}
