import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

public enum BakerAppearance: String, Sendable {
    case light
    case dark
}

public struct BakerColorToken: Equatable, Sendable {
    public let hex: String

    public init(_ hex: String) {
        self.hex = hex
    }

    public var color: Color {
        Color(hex: hex)
    }
}

/// Framed Elements surfaces and ink. Legacy macro roles retain their original pigments until their screens migrate.
public struct BakerPalette: Equatable, Sendable {
    public let background: BakerColorToken
    public let surface: BakerColorToken
    public let surfaceElevated: BakerColorToken
    public let surfaceMuted: BakerColorToken
    public let textPrimary: BakerColorToken
    public let textSecondary: BakerColorToken
    public let textTertiary: BakerColorToken
    public let border: BakerColorToken
    public let hairline: BakerColorToken
    public let ring: BakerColorToken
    public let accent: BakerColorToken
    public let accentPressed: BakerColorToken
    public let accentSoft: BakerColorToken
    public let accentTrack: BakerColorToken
    public let onAccent: BakerColorToken
    public let success: BakerColorToken
    public let warning: BakerColorToken
    public let error: BakerColorToken
    public let macroProtein: BakerColorToken
    public let macroCarbs: BakerColorToken
    public let macroFat: BakerColorToken
    public let fill: BakerColorToken
    public let fill2: BakerColorToken
    public let glass: BakerColorToken
    public let glassStrong: BakerColorToken
    public let glassLine: BakerColorToken
    public let glassEdge: BakerColorToken
}

public extension BakerPalette {
    var paper: BakerColorToken { background }
    var paper2: BakerColorToken { surfaceMuted }
    var surfaceCard: BakerColorToken { surface }
    var ink: BakerColorToken { textPrimary }
    var ink2: BakerColorToken { textSecondary }
    var ink3: BakerColorToken { textTertiary }
    var rule: BakerColorToken { hairline }
    var ruleStrong: BakerColorToken { ring }
    var segmentTrack: BakerColorToken { self == BakerColors.dark ? paper2 : BakerColorToken("#E8E8E6") }
    var segmentThumb: BakerColorToken { self == BakerColors.dark ? BakerColorToken("#37373A") : surfaceCard }
    var pendingSet: BakerColorToken { paper2 }
}

public enum BakerColors {
    /// Camera and OCR covers always use OLED Dark, independent of the sheet appearance.
    public static var coverDark: BakerPalette { dark }
    public static let light = BakerPalette(
        background: "#F5F5F4",
        surface: "#FFFFFF",
        surfaceElevated: "#FFFFFF",
        surfaceMuted: "#ECECEA",
        textPrimary: "#111113",
        textSecondary: "#525256",
        textTertiary: "#646469",
        border: "#11111314",
        hairline: "#11111314",
        ring: "#11111329",
        accent: "#111113",
        accentPressed: "#5C5C60",
        accentSoft: "#ECECEA",
        accentTrack: "#ECECEA",
        onAccent: "#FFFFFF",
        success: "#111113",
        warning: "#111113",
        error: "#111113",
        macroProtein: "#3D63B8",
        macroCarbs: "#AD7514",
        macroFat: "#AE4C7A",
        fill: "#ECECEA",
        fill2: "#11111314",
        glass: "#FFFFFF",
        glassStrong: "#FFFFFF",
        glassLine: "#11111314",
        glassEdge: "#11111329"
    )

    public static let dark = BakerPalette(
        background: "#000000",
        surface: "#111112",
        surfaceElevated: "#111112",
        surfaceMuted: "#1C1C1E",
        textPrimary: "#F5F5F7",
        textSecondary: "#A1A1A6",
        textTertiary: "#86868B",
        border: "#FFFFFF1A",
        hairline: "#FFFFFF1A",
        ring: "#FFFFFF2E",
        accent: "#F5F5F7",
        accentPressed: "#A1A1A6",
        accentSoft: "#1C1C1E",
        accentTrack: "#1C1C1E",
        onAccent: "#000000",
        success: "#F5F5F7",
        warning: "#F5F5F7",
        error: "#F5F5F7",
        macroProtein: "#87A4F2",
        macroCarbs: "#EEBA5A",
        macroFat: "#E08AB3",
        fill: "#1C1C1E",
        fill2: "#FFFFFF1A",
        glass: "#111112",
        glassStrong: "#111112",
        glassLine: "#FFFFFF1A",
        glassEdge: "#FFFFFF2E"
    )

    public static func palette(for appearance: BakerAppearance) -> BakerPalette {
        appearance == .dark ? dark : light
    }
}

public enum BakerBrand {
    public static var action: Color {
        Color(bakerLightHex: BakerColors.light.accent.hex, darkHex: BakerColors.dark.accent.hex)
    }
}

public enum BakerSemanticColor: String, CaseIterable, Sendable {
    case page
    case groupedPage
    case secondaryGroupedPage
    case tertiaryGroupedPage
    case secondaryFill
    case tertiaryFill
    case separator
    case primaryLabel
    case secondaryLabel
    case tertiaryLabel

    /// Shared surfaces across custom screens and native grouped forms.
    public func surfaceToken(for appearance: BakerAppearance) -> BakerColorToken? {
        let palette = BakerColors.palette(for: appearance)
        switch self {
        case .page, .groupedPage: return palette.background
        case .secondaryGroupedPage: return palette.surfaceElevated
        case .tertiaryGroupedPage: return palette.surface
        default: return nil
        }
    }

    public var color: Color {
        func token(_ palette: BakerPalette) -> BakerColorToken {
            switch self {
            case .page, .groupedPage: palette.background
            case .secondaryGroupedPage: palette.surfaceElevated
            case .tertiaryGroupedPage: palette.surface
            case .secondaryFill: palette.fill2
            case .tertiaryFill: palette.fill
            case .separator: palette.border
            case .primaryLabel: palette.textPrimary
            case .secondaryLabel: palette.textSecondary
            case .tertiaryLabel: palette.textTertiary
            }
        }
        return Color(bakerLightHex: token(BakerColors.light).hex, darkHex: token(BakerColors.dark).hex)
    }
}

public enum BakerSurfaceProminence: String, CaseIterable, Sendable {
    case standard
    case elevated
    case tray

    public var fallbackMaterial: Material {
        switch self {
        case .standard, .tray:
            return .regularMaterial
        case .elevated:
            return .thickMaterial
        }
    }

    public var cornerRadius: CGFloat {
        switch self {
        case .standard:
            return BakerRadius.tile
        case .elevated:
            return BakerRadius.card
        case .tray:
            return BakerRadius.card
        }
    }
}

public extension View {
    func bakerGlassSurface(
        _ prominence: BakerSurfaceProminence = .standard,
        cornerRadius: CGFloat? = nil,
        tint: Color? = nil,
        interactive: Bool = false,
        forceReduceTransparency: Bool = false,
        forceIncreaseContrast: Bool = false
    ) -> some View {
        modifier(BakerGlassSurfaceModifier(
            prominence: prominence,
            cornerRadius: cornerRadius,
            tint: tint,
            interactive: interactive,
            forceReduceTransparency: forceReduceTransparency,
            forceIncreaseContrast: forceIncreaseContrast
        ))
    }
}

private struct BakerGlassSurfaceModifier: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var environmentReduceTransparency
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    let prominence: BakerSurfaceProminence
    let cornerRadius: CGFloat?
    let tint: Color?
    let interactive: Bool
    let forceReduceTransparency: Bool
    let forceIncreaseContrast: Bool

    func body(content: Content) -> some View {
        let radius = cornerRadius ?? prominence.cornerRadius
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let reduceTransparency = environmentReduceTransparency || forceReduceTransparency
        let increaseContrast = colorSchemeContrast == .increased || forceIncreaseContrast

        let palette = colorScheme == .dark ? BakerColors.dark : BakerColors.light
        if reduceTransparency || increaseContrast {
            content
                .background(tint ?? palette.surfaceElevated.color, in: shape)
                .overlay { shape.strokeBorder(palette.textTertiary.color, lineWidth: increaseContrast ? 1.2 : 0.5).allowsHitTesting(false) }
        } else if #available(iOS 26.0, macOS 26.0, tvOS 26.0, watchOS 26.0, *), interactive {
            content.glassEffect(.regular.tint(tint ?? palette.glass.color).interactive(), in: shape)
        } else {
            content
                .background(tint ?? (prominence == .elevated ? palette.glassStrong.color : palette.glass.color), in: shape)
                .background(.ultraThinMaterial, in: shape)
                .overlay {
                    shape.strokeBorder(palette.glassLine.color, lineWidth: 0.5)
                        .overlay { shape.stroke(palette.glassEdge.color, lineWidth: 0.5) }
                        .allowsHitTesting(false)
                }
                .bakerShadow(.card, scheme: colorScheme)
        }
    }
}

public enum BakerSpacing {
    public static let grid: CGFloat = 16
    public static let screen = grid
    public static let minimumTarget: CGFloat = 44
    public static let xs: CGFloat = 4
    public static let sm: CGFloat = 8
    public static let md: CGFloat = 12
    public static let base: CGFloat = 16
    public static let lg: CGFloat = 24
    public static let xl: CGFloat = 32
    public static let xxl: CGFloat = 48
    public static let xxxl: CGFloat = 64
}

public enum BakerRadius {
    public static let field: CGFloat = 14
    public static let thumbnail: CGFloat = 14
    public static let tile: CGFloat = 18
    public static let card: CGFloat = 24
    public static let sm = thumbnail
    public static let md = thumbnail
    public static let lg = tile
    public static let xl = card
    public static let xxl = card
    public static let full: CGFloat = 9999
}

public extension Color {
    init(hex: String) {
        let rgba = BakerRGBA(hex: hex)

        self.init(.sRGB, red: rgba.red, green: rgba.green, blue: rgba.blue, opacity: rgba.opacity)
    }

    init(bakerLightHex lightHex: String, darkHex: String) {
        #if canImport(UIKit)
        self.init(uiColor: UIColor { traits in
            UIColor(bakerHex: traits.userInterfaceStyle == .dark ? darkHex : lightHex)
        })
        #elseif canImport(AppKit)
        self.init(nsColor: NSColor(name: nil) { appearance in
            let bestMatch = appearance.bestMatch(from: [.darkAqua, .aqua])
            return NSColor(bakerHex: bestMatch == .darkAqua ? darkHex : lightHex)
        })
        #else
        self.init(hex: lightHex)
        #endif
    }
}

private struct BakerRGBA {
    let red: Double
    let green: Double
    let blue: Double
    let opacity: Double

    init(hex: String) {
        let normalized = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var value: UInt64 = 0
        Scanner(string: normalized).scanHexInt64(&value)

        switch normalized.count {
        case 6:
            red = Double((value & 0xFF0000) >> 16) / 255
            green = Double((value & 0x00FF00) >> 8) / 255
            blue = Double(value & 0x0000FF) / 255
            opacity = 1
        case 8:
            red = Double((value & 0xFF000000) >> 24) / 255
            green = Double((value & 0x00FF0000) >> 16) / 255
            blue = Double((value & 0x0000FF00) >> 8) / 255
            opacity = Double(value & 0x000000FF) / 255
        default:
            red = 0
            green = 0
            blue = 0
            opacity = 1
        }
    }
}

#if canImport(UIKit)
private extension UIColor {
    convenience init(bakerHex hex: String) {
        let rgba = BakerRGBA(hex: hex)
        self.init(
            red: CGFloat(rgba.red),
            green: CGFloat(rgba.green),
            blue: CGFloat(rgba.blue),
            alpha: CGFloat(rgba.opacity)
        )
    }
}
#elseif canImport(AppKit)
private extension NSColor {
    convenience init(bakerHex hex: String) {
        let rgba = BakerRGBA(hex: hex)
        self.init(
            calibratedRed: CGFloat(rgba.red),
            green: CGFloat(rgba.green),
            blue: CGFloat(rgba.blue),
            alpha: CGFloat(rgba.opacity)
        )
    }
}
#endif

private extension BakerPalette {
    init(
        background: String,
        surface: String,
        surfaceElevated: String,
        surfaceMuted: String,
        textPrimary: String,
        textSecondary: String,
        textTertiary: String,
        border: String,
        hairline: String,
        ring: String,
        accent: String,
        accentPressed: String,
        accentSoft: String,
        accentTrack: String,
        onAccent: String,
        success: String,
        warning: String,
        error: String,
        macroProtein: String,
        macroCarbs: String,
        macroFat: String,
        fill: String,
        fill2: String,
        glass: String,
        glassStrong: String,
        glassLine: String,
        glassEdge: String
    ) {
        self.init(
            background: BakerColorToken(background),
            surface: BakerColorToken(surface),
            surfaceElevated: BakerColorToken(surfaceElevated),
            surfaceMuted: BakerColorToken(surfaceMuted),
            textPrimary: BakerColorToken(textPrimary),
            textSecondary: BakerColorToken(textSecondary),
            textTertiary: BakerColorToken(textTertiary),
            border: BakerColorToken(border),
            hairline: BakerColorToken(hairline),
            ring: BakerColorToken(ring),
            accent: BakerColorToken(accent),
            accentPressed: BakerColorToken(accentPressed),
            accentSoft: BakerColorToken(accentSoft),
            accentTrack: BakerColorToken(accentTrack),
            onAccent: BakerColorToken(onAccent),
            success: BakerColorToken(success),
            warning: BakerColorToken(warning),
            error: BakerColorToken(error),
            macroProtein: BakerColorToken(macroProtein),
            macroCarbs: BakerColorToken(macroCarbs),
            macroFat: BakerColorToken(macroFat),
            fill: BakerColorToken(fill),
            fill2: BakerColorToken(fill2),
            glass: BakerColorToken(glass),
            glassStrong: BakerColorToken(glassStrong),
            glassLine: BakerColorToken(glassLine),
            glassEdge: BakerColorToken(glassEdge)
        )
    }
}

public enum BakerShadow { case card, elevated }

public extension View {
    @ViewBuilder func bakerShadow(_ style: BakerShadow, scheme: ColorScheme) -> some View {
        let brown = Color(red: 60/255, green: 35/255, blue: 15/255)
        switch (scheme, style) {
        case (.dark, .card):
            shadow(color: .black.opacity(0.3), radius: 1, y: 1)
        case (.dark, .elevated):
            shadow(color: .black.opacity(0.35), radius: 4, y: 2)
                .shadow(color: .black.opacity(0.45), radius: 20, y: 16)
        case (_, .card):
            shadow(color: brown.opacity(0.04), radius: 0.5, y: 1)
                .shadow(color: brown.opacity(0.05), radius: 4, y: 2)
        case (_, .elevated):
            shadow(color: brown.opacity(0.06), radius: 3, y: 2)
                .shadow(color: brown.opacity(0.12), radius: 18, y: 14)
        }
    }
}

private struct BakerShadowModifier: ViewModifier {
    @Environment(\.colorScheme) var scheme
    let style: BakerShadow

    func body(content: Content) -> some View {
        content.bakerShadow(style, scheme: scheme)
    }
}

public extension View {
    func bakerShadow(_ style: BakerShadow) -> some View {
        modifier(BakerShadowModifier(style: style))
    }
}
