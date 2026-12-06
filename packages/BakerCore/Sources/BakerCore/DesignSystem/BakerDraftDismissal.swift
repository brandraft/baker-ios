#if os(iOS)
import SwiftUI
import UIKit

/// Intercepts the native sheet dismissal gesture while any page in the sheet's stack holds a
/// draft. A page covered by a pushed page still counts: swiping the sheet away loses it too.
struct BakerDraftDismissal: UIViewRepresentable {
    let isDirty: Bool
    let isBusy: Bool
    let title: String
    let message: String
    let onDiscard: (() -> Void)?
    func makeCoordinator() -> Registration { Registration() }
    func makeUIView(context: Context) -> AnchorView {
        let view = AnchorView()
        view.registration = context.coordinator
        return view
    }
    func updateUIView(_ view: AnchorView, context: Context) {
        context.coordinator.title = title
        context.coordinator.onDiscard = onDiscard
        context.coordinator.message = message
        context.coordinator.state = (isDirty, isBusy)
        DispatchQueue.main.async { view.attach() }
    }
    static func dismantleUIView(_ view: AnchorView, coordinator: Registration) {
        coordinator.sheet?.remove(coordinator)
    }

    /// One page's draft state, held until SwiftUI removes the page.
    @MainActor final class Registration {
        var title = ""
        var message = ""
        var onDiscard: (() -> Void)?
        var state = (dirty: false, busy: false) { didSet { sheet?.refresh() } }
        weak var sheet: SheetGuard?
    }

    /// Finds the page's sheet once it is in a window. A covered page keeps its sheet.
    final class AnchorView: UIView {
        weak var registration: Registration?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            DispatchQueue.main.async { self.attach() }
        }
        func attach() {
            guard let registration, registration.sheet == nil, window != nil else { return }
            var responder: UIResponder? = next
            while responder != nil && !(responder is UIViewController) { responder = responder?.next }
            var ancestor = responder as? UIViewController
            while let current = ancestor {
                if current.parent == nil, current.presentingViewController != nil, let presentation = current.presentationController {
                    SheetGuard.for(presentation).add(registration)
                    return
                }
                ancestor = current.parent
            }
        }
    }

    /// Owns one sheet's dismissal while any registered page is dirty or busy, and forwards the
    /// platform delegate's callbacks so SwiftUI's sheet binding stays in sync.
    @MainActor final class SheetGuard: NSObject, UIAdaptivePresentationControllerDelegate {
        nonisolated(unsafe) private static var key: UInt8 = 0
        static func `for`(_ presentation: UIPresentationController) -> SheetGuard {
            if let existing = objc_getAssociatedObject(presentation, &key) as? SheetGuard { return existing }
            let created = SheetGuard(presentation: presentation)
            objc_setAssociatedObject(presentation, &key, created, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            return created
        }

        private weak var presentation: UIPresentationController?
        private weak var originalDelegate: (any UIAdaptivePresentationControllerDelegate)?
        private var pages: [Registration] = []
        private var isDirty: Bool { pages.contains { $0.state.dirty } }
        private var isBusy: Bool { pages.contains { $0.state.busy } }

        private init(presentation: UIPresentationController) { self.presentation = presentation }

        func add(_ page: Registration) {
            page.sheet = self
            if !pages.contains(where: { $0 === page }) { pages.append(page) }
            refresh()
        }
        func remove(_ page: Registration) {
            pages.removeAll { $0 === page }
            page.sheet = nil
            refresh()
        }
        func refresh() {
            guard let presentation else { return }
            if presentation.delegate !== self {
                originalDelegate = presentation.delegate
                presentation.delegate = self
            }
        }

        // Anything this guard doesn't handle goes to the platform delegate, so SwiftUI keeps
        // its own presentation behaviour (detents, adaptive styles, interactiveDismissDisabled).
        override func responds(to selector: Selector!) -> Bool {
            super.responds(to: selector) || (originalDelegate?.responds(to: selector) ?? false)
        }
        override func forwardingTarget(for selector: Selector!) -> Any? {
            originalDelegate?.responds(to: selector) == true ? originalDelegate : super.forwardingTarget(for: selector)
        }
        func presentationControllerShouldDismiss(_ presentationController: UIPresentationController) -> Bool {
            guard !isDirty, !isBusy else { return false }
            return originalDelegate?.presentationControllerShouldDismiss?(presentationController) ?? true
        }

        func presentationControllerDidAttemptToDismiss(_ presentationController: UIPresentationController) {
            guard let page = pages.last(where: { $0.state.dirty }), !isBusy else {
                if !isBusy { originalDelegate?.presentationControllerDidAttemptToDismiss?(presentationController) }
                return
            }
            let presented = presentationController.presentedViewController
            guard presented.presentedViewController == nil else { return }
            let l10n = BakerLocalization()
            let alert = UIAlertController(title: page.title, message: page.message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: l10n.text("common.keepEditing"), style: .cancel))
            alert.addAction(UIAlertAction(title: l10n.text("common.discard"), style: .destructive) { [weak self] _ in
                if let cancel = self?.pages.compactMap(\.onDiscard).first {
                    cancel()
                    return
                }
                let original = self?.originalDelegate
                presented.dismiss(animated: true) {
                    original?.presentationControllerDidDismiss?(presentationController)
                }
            })
            presented.present(alert, animated: true)
        }
        func presentationControllerWillDismiss(_ presentationController: UIPresentationController) {
            originalDelegate?.presentationControllerWillDismiss?(presentationController)
        }
        func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
            originalDelegate?.presentationControllerDidDismiss?(presentationController)
        }
    }
}
#endif
