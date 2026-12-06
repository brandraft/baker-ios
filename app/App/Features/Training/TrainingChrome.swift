import BakerLedger
import SwiftUI
import UIKit

func trainingText(_ key: String, _ values: [String: CustomStringConvertible] = [:]) -> String { BakerLocalization().text("training." + key, values: values) }
/// A Training toast's time on screen: Today's rule, with the VoiceOver lifetime while VoiceOver runs or, in dev
/// builds, with `-longToasts` (UI tests that read the screen before they tap Undo).
@MainActor func trainingToastLifetime() -> Double {
    BakerMotion.toastDuration(voiceOver: UIAccessibility.isVoiceOverRunning
        || (DevRouteGate.isEnabled && CommandLine.arguments.contains("-longToasts")))
}
/// Where a page scrolls after a change, so logging continues from there.
struct TrainingLanding: Equatable {
    let id: String
    let anchor: UnitPoint
    /// Landing on the same place twice still scrolls.
    let token = UUID()
}
struct TrainingFailure: View {
    let model: TrainingModel
    var body: some View {
        if let error = model.errorKey {
            VStack(alignment: .leading, spacing: 8) {
                Text(BakerLocalization().text(error)).bakerType(BakerType.secondary)
                if !model.loaded { Button(trainingText("retry")) { Task { await model.load() } } }
            }.padding().accessibilityIdentifier("training-error")
        }
    }
}
extension View {
    /// Confirm before deleting selected items.
    func trainingDeleteSelection(selecting: Binding<Bool>, selection: Binding<Set<String>>, countKey: String,
                                 delete: @escaping (Set<String>) async -> Bool) -> some View {
        modifier(TrainingDeleteSelection(selecting: selecting, selection: selection, countKey: countKey, delete: delete))
    }
}

private struct TrainingDeleteSelection: ViewModifier {
    @Binding var selecting: Bool
    @Binding var selection: Set<String>
    let countKey: String
    let delete: (Set<String>) async -> Bool
    @State private var confirming = false
    func body(content: Content) -> some View {
        let l10n = BakerLocalization()
        content
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if selecting {
                    BakerActionButton(l10n.text(countKey, values: ["count": selection.count]), role: .destructive, disabled: selection.isEmpty) { confirming = true }
                        .trainingMargins().padding(.vertical, 8)
                        .accessibilityIdentifier("training-delete-selected")
                }
            }
            .confirmationDialog(l10n.text("training.deleteSelectedQuestion", values: ["count": selection.count]),
                                isPresented: $confirming, titleVisibility: .visible) {
                Button(trainingText("delete"), role: .destructive) {
                    Task {
                        if await delete(selection) {
                            BakerHaptic.warning.fire()
                            selection = []
                            selecting = false
                        }
                    }
                }
                .accessibilityIdentifier("training-delete-selected-confirm")
            }
    }
}

// MARK: - Shared chrome for the training home, routines, library, exercise, history and receipt

func trainingPalette(_ scheme: ColorScheme) -> BakerPalette { scheme == .dark ? BakerColors.dark : BakerColors.light }
func trainingS8(_ key: String, _ values: [String: CustomStringConvertible] = [:]) -> String {
    BakerLocalization().text("training.s8." + key, values: values)
}
/// Matched navigation for exercise and routine names.
struct TrainingZoomNamespace: EnvironmentKey { static let defaultValue: Namespace.ID? = nil }
extension EnvironmentValues {
    var trainingZoom: Namespace.ID? {
        get { self[TrainingZoomNamespace.self] }
        set { self[TrainingZoomNamespace.self] = newValue }
    }
}
extension View {
    @ViewBuilder func trainingZoomSource(_ id: String, in namespace: Namespace.ID?) -> some View {
        if #available(iOS 18.0, *), let namespace { matchedTransitionSource(id: id, in: namespace) } else { self }
    }
    @ViewBuilder func trainingZoomDestination(_ id: String, in namespace: Namespace.ID?) -> some View {
        if #available(iOS 18.0, *), let namespace { navigationTransition(.zoom(sourceID: id, in: namespace)) } else { self }
    }
}

/// A tappable group row darkens to paper-2 while pressed.
struct TrainingRowStyle: ButtonStyle {
    @Environment(\.colorScheme) private var scheme
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .background(configuration.isPressed ? trainingPalette(scheme).paper2.color : .clear)
    }
}

// MARK: Toast

/// One toast at a time at the bottom of the training stack: what happened, and Undo while it can.
@MainActor @Observable final class TrainingToasts {
    let state = BakerToastState()
    var current: BakerToastState.Toast? { state.current }

    func show(_ text: String, undo: (() async -> Void)? = nil) {
        let action: (() -> Void)? = undo.map { undo in
            { BakerHaptic.light.fire(); Task { await undo() } }
        }
        state.post(text, undoTitle: trainingText("undo"), accessibilityIdentifier: "training-toast",
                   duration: .seconds(trainingToastLifetime()), undo: action)
    }

    func dismiss(_ toast: BakerToastState.Toast) {
        if current?.id == toast.id { state.dismiss() }
    }
}
private struct TrainingToastsKey: EnvironmentKey { static let defaultValue: TrainingToasts? = nil }
extension EnvironmentValues {
    var trainingToasts: TrainingToasts? {
        get { self[TrainingToastsKey.self] }
        set { self[TrainingToastsKey.self] = newValue }
    }
}
