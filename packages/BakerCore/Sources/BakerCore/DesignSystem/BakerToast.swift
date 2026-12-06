import Foundation
import Observation
#if canImport(SwiftUI)
import SwiftUI
#endif
#if canImport(UIKit)
import UIKit
#endif

@MainActor @Observable public final class BakerToastState {
    public struct Toast: Identifiable {
        public let id = UUID()
        public let message: String
        public let systemImage: String?
        public let undoTitle: String?
        public let accessibilityIdentifier: String?
        fileprivate let undo: (() -> Void)?
    }

    public private(set) var current: Toast?
    @ObservationIgnored private var dismissTask: Task<Void, Never>?

    public init() {}

    public func post(_ message: String, systemImage: String? = nil, undoTitle: String? = nil,
                     accessibilityIdentifier: String? = nil, duration: Duration? = nil, undo: (() -> Void)? = nil) {
        dismissTask?.cancel()
        let toast = Toast(message: message, systemImage: systemImage,
                          undoTitle: undoTitle ?? (undo == nil ? nil : BakerLocalization().text("log.undo")),
                          accessibilityIdentifier: accessibilityIdentifier, undo: undo)
        current = toast
        let id = toast.id
        #if canImport(UIKit)
        let voiceOver = UIAccessibility.isVoiceOverRunning
        UIAccessibility.post(notification: .announcement, argument: message)
        #else
        let voiceOver = false
        #endif
        let delay = duration ?? .seconds(BakerMotion.toastDuration(voiceOver: voiceOver))
        dismissTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, self?.current?.id == id else { return }
            self?.dismiss()
        }
    }

    public func dismiss() {
        dismissTask?.cancel()
        dismissTask = nil
        current = nil
    }

    public func undo(id: UUID) {
        guard let toast = current, toast.id == id, let undo = toast.undo else { return }
        dismiss()
        undo()
    }
}

#if canImport(SwiftUI)
@MainActor public struct BakerToastHost: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    private let state: BakerToastState
    public init(state: BakerToastState) { self.state = state }

    public var body: some View {
        Group {
            if let toast = state.current {
                let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
                layout {
                    HStack {
                        if let glyph = toast.systemImage { Image(systemName: glyph).accessibilityHidden(true) }
                        Text(toast.message).fixedSize(horizontal: false, vertical: true)
                            .bakerIdentifier(toast.accessibilityIdentifier)
                    }
                    if let title = toast.undoTitle, toast.undo != nil {
                        Button { state.undo(id: toast.id) } label: {
                            Text(title).frame(minWidth: 44, minHeight: 44)
                        }
                            .bakerIdentifier(toast.accessibilityIdentifier.map { $0 + "-undo" })
                    }
                }
                .bakerType(BakerType.body).padding(.vertical, 6).padding(.horizontal, 16)
                .frame(minHeight: 44).bakerGroupCard()
                .padding(.horizontal, 16)
                .transition(BakerMotion.resolvedTransition(.move(edge: .bottom).combined(with: .opacity), reduceMotion: reduceMotion))
            }
        }
        .animation(BakerMotion.resolved(BakerMotion.reveal, reduceMotion: reduceMotion), value: state.current?.id)
    }
}
#endif
