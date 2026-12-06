#if os(iOS)
import SwiftUI
import UIKit

public extension View {
    /// Dismisses the active software keyboard (including `.numberPad`/`.decimalPad`) when tapping
    /// outside text inputs and controls, without blocking button or row taps.
    func bakerDismissKeyboardOnTap() -> some View {
        background(BakerKeyboardDismissTap().frame(width: 0, height: 0).allowsHitTesting(false).accessibilityHidden(true))
    }

    func bakerFormSheetChrome(title: String, cancelTitle: String = BakerLocalization().text("common.cancel"),
                              saveTitle: String = BakerLocalization().text("common.save"), canSave: Bool = true,
                              saving: Bool = false, isDirty: Bool = false,
                              discardTitle: String = BakerLocalization().text("common.discardChanges"),
                              discardMessage: String = BakerLocalization().text("common.discardMessage"),
                              saveIdentifier: String? = nil, cancelIdentifier: String? = nil,
                              isModal: Bool = true, onCancel: (() -> Void)? = nil,
                              onSave: @escaping () -> Void) -> some View {
        modifier(BakerSheetChrome(title: title, cancelTitle: isModal ? cancelTitle : nil,
                                  confirmationTitle: saveTitle, confirmationIdentifier: saveIdentifier,
                                  canConfirm: canSave, saving: saving, isDirty: isDirty, discardTitle: discardTitle,
                                  discardMessage: discardMessage, cancelIdentifier: cancelIdentifier,
                                  onCancel: onCancel, onConfirm: onSave))
    }

    func bakerFlowSheetChrome(title: String, cancelTitle: String = BakerLocalization().text("common.cancel"),
                              isDirty: Bool = false, saving: Bool = false,
                              discardTitle: String = BakerLocalization().text("common.discardChanges"),
                              discardMessage: String = BakerLocalization().text("common.discardMessage"),
                              cancelIdentifier: String? = nil, onCancel: (() -> Void)? = nil) -> some View {
        modifier(BakerSheetChrome(title: title, cancelTitle: cancelTitle, saving: saving, isDirty: isDirty,
                                  discardTitle: discardTitle, discardMessage: discardMessage,
                                  cancelIdentifier: cancelIdentifier, onCancel: onCancel))
    }

    func bakerReadOnlySheetChrome(title: String, doneTitle: String = BakerLocalization().text("common.done"),
                                  doneIdentifier: String? = nil, onDone: (() -> Void)? = nil) -> some View {
        modifier(BakerSheetChrome(title: title, confirmationTitle: doneTitle,
                                  confirmationIdentifier: doneIdentifier, onConfirm: onDone))
    }
}

private struct BakerSheetChrome: ViewModifier {
    @Environment(\.dismiss) var dismiss
    @State var confirming = false
    let title: String
    var cancelTitle: String?
    var confirmationTitle: String?
    var confirmationIdentifier: String?
    var canConfirm = true
    var saving = false
    var isDirty = false
    var discardTitle = ""
    var discardMessage = ""
    var cancelIdentifier: String?
    var onCancel: (() -> Void)?
    var onConfirm: (() -> Void)?

    func body(content: Content) -> some View {
        content.navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .bakerPaperGround()
            .scrollDismissesKeyboard(.interactively)
            .scrollBounceBehavior(.always)
            .bakerDismissKeyboardOnTap()
            .interactiveDismissDisabled(isDirty || saving)
            .background {
                // The guard implements interactive dismissal protection across the sheet's
                // navigation stack and receives the attempted swipe to present the discard prompt.
                BakerDraftDismissal(isDirty: isDirty, isBusy: saving, title: discardTitle, message: discardMessage,
                                    onDiscard: cancelTitle == nil ? nil : onCancel)
                    .frame(width: 0, height: 0).allowsHitTesting(false).accessibilityHidden(true)
            }
            .toolbar {
                if let cancelTitle {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(cancelTitle) {
                            if isDirty { confirming = true } else { cancel() }
                        }
                        .disabled(saving).bakerIdentifier(cancelIdentifier)
                        .confirmationDialog(discardTitle, isPresented: $confirming, titleVisibility: .visible) {
                            Button(BakerLocalization().text("common.discard"), role: .destructive, action: cancel)
                            Button(BakerLocalization().text("common.keepEditing"), role: .cancel) {}
                        } message: { Text(discardMessage) }
                    }
                }
                if let confirmationTitle {
                    ToolbarItem(placement: .confirmationAction) {
                        Button {
                            if let onConfirm { onConfirm() } else { dismiss() }
                        } label: {
                            if saving { ProgressView().controlSize(.small) } else { Text(confirmationTitle) }
                        }
                        .accessibilityLabel(confirmationTitle)
                        .disabled(!canConfirm || saving)
                        .bakerIdentifier(confirmationIdentifier)
                    }
                }
            }
    }

    private func cancel() {
        if let onCancel { onCancel() } else { dismiss() }
    }
}

/// Installs a non-canceling tap recognizer on the nearest presented/hosting view controller's view
/// so tapping anywhere outside text inputs or interactive controls resigns first responder cleanly
/// (especially for `.numberPad` / `.decimalPad` which have no Return/Done key).
private struct BakerKeyboardDismissTap: UIViewRepresentable {
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> Anchor {
        let anchor = Anchor()
        anchor.coordinator = context.coordinator
        anchor.isUserInteractionEnabled = false
        anchor.isAccessibilityElement = false
        return anchor
    }
    func updateUIView(_ view: Anchor, context: Context) {}
    static func dismantleUIView(_ view: Anchor, coordinator: Coordinator) {
        coordinator.tap.view?.removeGestureRecognizer(coordinator.tap)
    }

    final class Anchor: UIView {
        weak var coordinator: Coordinator?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil, let coordinator, coordinator.tap.view == nil, let host = targetView else { return }
            host.addGestureRecognizer(coordinator.tap)
        }
        private var targetView: UIView? {
            var responder: UIResponder? = self
            while let next = responder?.next {
                if let vc = next as? UIViewController, vc.parent == nil || vc.navigationController != nil {
                    return vc.view
                }
                responder = next
            }
            return nil
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        let tap = UITapGestureRecognizer()
        override init() {
            super.init()
            tap.cancelsTouchesInView = false
            tap.delegate = self
            tap.addTarget(self, action: #selector(dismissKeyboard))
        }
        @objc func dismissKeyboard() {
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            var current = touch.view
            while let view = current {
                if view is UITextField || view is UITextView || view is UIControl { return false }
                current = view.superview
            }
            return true
        }
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            true
        }
    }
}
#endif
