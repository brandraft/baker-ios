import SwiftUI
import UIKit

struct NativeModeSwipeArea: UIViewRepresentable {
    let enabled: Bool
    let onSwipe: (CGSize) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onSwipe: onSwipe) }

    func makeUIView(context: Context) -> Anchor {
        let anchor = Anchor()
        anchor.coordinator = context.coordinator
        anchor.isUserInteractionEnabled = false
        anchor.isAccessibilityElement = false
        return anchor
    }

    func updateUIView(_ anchor: Anchor, context: Context) {
        context.coordinator.onSwipe = onSwipe
        context.coordinator.pan.isEnabled = enabled
    }

    static func dismantleUIView(_ anchor: Anchor, coordinator: Coordinator) {
        coordinator.pan.view?.removeGestureRecognizer(coordinator.pan)
    }

    /// An empty view behind the cover that hangs the recognizer on the cover's root view once it
    /// is in a window.
    final class Anchor: UIView {
        weak var coordinator: Coordinator?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil, let coordinator, coordinator.pan.view == nil, let host = coverRoot else { return }
            host.addGestureRecognizer(coordinator.pan)
        }

        /// The view of the presented controller this anchor lives in (the cover), so sheets
        /// presented over the cover, with their own views, never see the swipe.
        private var coverRoot: UIView? {
            var responder: UIResponder? = self
            var fallback: UIView? = superview
            while let next = responder?.next {
                if let controller = next as? UIViewController, controller.presentingViewController != nil, controller.parent == nil {
                    return controller.view
                }
                if let view = next as? UIView, !(view is UIWindow) { fallback = view }
                responder = next
            }
            return fallback
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var onSwipe: (CGSize) -> Void
        let pan = UIPanGestureRecognizer()

        init(onSwipe: @escaping (CGSize) -> Void) {
            self.onSwipe = onSwipe
            super.init()
            pan.addTarget(self, action: #selector(panned(_:)))
            pan.delegate = self
        }

        @objc func panned(_ pan: UIPanGestureRecognizer) {
            guard pan.state == .ended else { return }
            let translation = pan.translation(in: pan.view)
            onSwipe(CGSize(width: translation.x, height: translation.y))
        }

        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            guard let pan = gesture as? UIPanGestureRecognizer else { return false }
            let velocity = pan.velocity(in: pan.view)
            let translation = pan.translation(in: pan.view)
            let move = velocity == .zero ? translation : velocity
            // Any drag more sideways than down is this pan's, so it never falls through to the
            // zoom's dismiss; whether it changes the mode is decided on release, by
            // `CaptureSurfaceState.swipeTarget` (44 pt, 1.5× sideways). Nothing moves during the
            // drag, so a drag that doesn't qualify simply leaves the mode as it was.
            return abs(move.x) > abs(move.y)
        }

        /// Other pans (the transition's dismiss, the cover's own) wait for this one to fail; taps,
        /// presses and the buttons' own recognizers don't.
        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other !== gesture && other is UIPanGestureRecognizer
        }
    }
}

/// One mode's layer over the viewfinder: shown while its mode is active, faded (and, without
/// Reduce Motion, scaled to 0.97) otherwise. DEBUG routes carry a test-visible mark on the layer
/// that is on screen.
struct NativeModeLayerVisibility: ViewModifier {
    let mode: CaptureMode
    let active: CaptureMode
    let reduceMotion: Bool
    let marked: Bool

    func body(content: Content) -> some View {
        let on = mode == active
        content
            .opacity(on ? 1 : 0)
            .scaleEffect(on || reduceMotion ? 1 : 0.97)
            .accessibilityHidden(true)
            .overlay(alignment: .center) {
                if marked, on {
                    Color.clear.frame(width: 2, height: 2)
                        .accessibilityElement()
                        .accessibilityLabel(Text(verbatim: mode.rawValue))
                        .accessibilityIdentifier("native-camera-layer-\(mode.rawValue)")
                }
            }
    }
}

extension View {
    func modeLayer(_ mode: CaptureMode, active: CaptureMode, reduceMotion: Bool, marked: Bool) -> some View {
        modifier(NativeModeLayerVisibility(mode: mode, active: active, reduceMotion: reduceMotion, marked: marked))
    }
}

extension NativeCameraCaptureState {
    var isReadyLike: Bool {
        switch self {
        case .cameraReady, .capturing:
            return true
        case .permissionUnknown, .permissionDenied, .restricted, .cameraUnavailable, .failed:
            return false
        }
    }

    var requiresSettingsAction: Bool {
        switch self {
        case .permissionDenied, .restricted:
            return true
        case .permissionUnknown, .cameraUnavailable, .cameraReady, .capturing, .failed:
            return false
        }
    }
}

enum NativeCameraInk {
    static let primary = BakerColors.coverDark.ink.color
    static let secondary = BakerColors.coverDark.ink2.color
    static let glass = BakerColors.coverDark.paper2.color
    static let glassLine = BakerColors.coverDark.ruleStrong.color
}

/// Opaque controls keep their contrast over any camera frame.
struct NativeCameraGlass<S: InsettableShape>: View {
    let shape: S

    var body: some View {
        shape.fill(NativeCameraInk.glass)
            .overlay { shape.strokeBorder(NativeCameraInk.glassLine, lineWidth: 1) }
    }
}

/// A round glass control over a photo.
struct NativeCameraGlassButton: View {
    let systemImage: String
    let label: String
    var diameter: CGFloat = 44
    var highlighted = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(highlighted ? BakerColors.light.textPrimary.color : NativeCameraInk.primary)
                .frame(width: diameter, height: diameter)
                .background {
                    if highlighted { Circle().fill(NativeCameraInk.primary.opacity(0.92)) } else { NativeCameraGlass(shape: Circle()) }
                }
                .contentShape(Circle())
        }
        .buttonStyle(BakerPressStyle())
        .accessibilityLabel(label)
        // The glyph stays sized to its 44-pt circle; at accessibility sizes a long press shows it large.
        .accessibilityShowsLargeContentViewer {
            Image(systemName: systemImage)
            Text(label)
        }
    }
}

/// The shutter's disc scales in while pressed.
struct NativeShutterStyle: ButtonStyle {
    let active: Bool
    let reduceMotion: Bool

    func makeBody(configuration: Configuration) -> some View {
        ZStack {
            Circle().fill(NativeCameraInk.primary.opacity(active ? 1 : 0.15))
                .frame(width: 60, height: 60)
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.88 : 1)
            configuration.label
        }
        .animation(BakerMotion.resolved(BakerMotion.press, reduceMotion: reduceMotion), value: configuration.isPressed)
    }
}

/// Hosts the session's one preview layer (`NativeCaptureSession.previewLayer`).
