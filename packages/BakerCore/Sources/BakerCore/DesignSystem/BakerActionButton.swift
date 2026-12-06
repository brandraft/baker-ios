#if canImport(SwiftUI)
import SwiftUI

public struct BakerActionButton: View {
    public enum Role { case primary, secondary, destructive }
    public enum Size { case regular, compact }

    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    private let title: String
    private let role: Role
    private let size: Size
    private let systemImage: String?
    private let loading: Bool
    private let loadingTitle: String?
    private let disabled: Bool
    private let tapHaptic: BakerHaptic?
    private let action: () -> Void

    public init(_ title: String, role: Role = .primary, size: Size = .regular,
                systemImage: String? = nil, loading: Bool = false, loadingTitle: String? = nil,
                disabled: Bool = false, tapHaptic: BakerHaptic? = .light, action: @escaping () -> Void) {
        self.title = title
        self.role = role
        self.size = size
        self.systemImage = systemImage
        self.loading = loading
        self.loadingTitle = loadingTitle
        self.disabled = disabled
        self.tapHaptic = tapHaptic
        self.action = action
    }

    public var body: some View {
        let palette = scheme == .dark ? BakerColors.dark : BakerColors.light
        let foreground = role == .primary ? palette.onAccent.color : role == .destructive ? Color.red : palette.ink.color
        let label = HStack(spacing: size == .compact ? 6 : 8) {
            if loading { ProgressView().controlSize(.small).tint(foreground) }
            else if let systemImage {
                Image(systemName: systemImage)
                    .font(size == .compact ? .footnote.weight(.semibold) : .body.weight(.medium))
                    .accessibilityHidden(true)
            }
            Text(loading ? loadingTitle ?? title : title)
                .bakerType(size == .compact ? BakerType.sub.weight(600) : BakerType.button)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(foreground)
        .padding(.vertical, size == .compact ? 6 : 8)
        .padding(.horizontal, size == .compact ? 14 : 20)
        .frame(maxWidth: size == .regular ? .infinity : nil, minHeight: size == .regular ? 50 : 34)

        Button(role: role == .destructive ? .destructive : nil) {
            guard !loading else { return }
            tapHaptic?.fire()
            action()
        } label: {
            styled(label, palette: palette)
                .frame(minHeight: size == .regular ? 50 : 44)
                .contentShape(Capsule())
        }
        .buttonStyle(BakerPressStyle())
        .opacity(enabled && !disabled ? 1 : 0.45)
        .disabled(disabled)
        .allowsHitTesting(!loading)
    }

    @ViewBuilder
    private func styled<Label: View>(_ label: Label, palette: BakerPalette) -> some View {
        let destructiveTint = Color.red.opacity(scheme == .dark ? 0.14 : 0.10)
        let destructiveStroke = Color.red.opacity(scheme == .dark ? 0.42 : 0.32)
        if role == .primary {
            label.background(palette.ink.color, in: Capsule())
        } else if reduceTransparency || contrast == .increased {
            label
                .background(role == .destructive ? destructiveTint : palette.surfaceMuted.color, in: Capsule())
                .overlay {
                    Capsule().strokeBorder(role == .destructive ? destructiveStroke : palette.ruleStrong.color,
                                           lineWidth: contrast == .increased ? 1.2 : 0.5)
                }
        } else if #available(iOS 26.0, macOS 26.0, tvOS 26.0, watchOS 26.0, *) {
            label
                .glassEffect(.regular.tint(role == .destructive ? destructiveTint : palette.surfaceMuted.color).interactive(), in: Capsule())
                .overlay {
                    if role == .destructive {
                        Capsule().strokeBorder(destructiveStroke, lineWidth: 0.5).allowsHitTesting(false)
                    }
                }
        } else {
            label
                .background(role == .destructive ? destructiveTint : palette.surfaceMuted.color, in: Capsule())
                .overlay {
                    Capsule().strokeBorder(role == .destructive ? destructiveStroke : palette.rule.color, lineWidth: 0.5)
                }
        }
    }
}

extension View {
    @ViewBuilder func bakerIdentifier(_ identifier: String?) -> some View {
        if let identifier { accessibilityIdentifier(identifier) } else { self }
    }
}

public struct BakerEmptyStateView: View {
    private let title: String
    private let message: String
    private let systemImage: String
    private let actionTitle: String?
    private let actionSystemImage: String?
    private let actionIdentifier: String?
    private let action: (() -> Void)?

    public init(title: String, message: String, systemImage: String = "doc.text.magnifyingglass",
                actionTitle: String? = nil, actionSystemImage: String? = nil,
                actionIdentifier: String? = nil, action: (() -> Void)? = nil) {
        self.title = title
        self.message = message
        self.systemImage = systemImage
        self.actionTitle = actionTitle
        self.actionSystemImage = actionSystemImage
        self.actionIdentifier = actionIdentifier
        self.action = action
    }

    public var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: systemImage)
        } description: {
            Text(message)
        } actions: {
            if let actionTitle, let action {
                BakerActionButton(actionTitle, size: .compact, systemImage: actionSystemImage, action: action)
                    .bakerIdentifier(actionIdentifier)
            }
        }
        .frame(maxWidth: .infinity)
        .bakerPaperGround()
    }
}
#endif
