import SwiftUI
import CoreText
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

public extension EnvironmentValues {
    @Entry var bakerFontPreference: FontPreference = .editorial
}

public extension TextSizePreference {
    #if canImport(UIKit)
    var contentSizeCategory: UIContentSizeCategory? {
        switch self {
        case .system: nil
        case .small: .small
        case .standard: .large
        case .large: .extraLarge
        case .extraLarge: .extraExtraLarge
        }
    }
    #endif

    var dynamicTypeSize: DynamicTypeSize? {
        switch self {
        case .system: nil
        case .small: .small
        case .standard: .large
        case .large: .xLarge
        case .extraLarge: .xxLarge
        }
    }
}

public enum BakerFace: Sendable {
    case serif
    case sans
}

public struct BakerTypeToken: Equatable, Sendable {
    public let italic: Bool
    public let face: BakerFace
    public let size: Double
    public let weight: Double // CSS-style 100…900, mapped onto the `wght` axis
    public let textStyle: Font.TextStyle
    public let tracking: Double

    public init(face: BakerFace, size: Double, weight: Double, textStyle: Font.TextStyle, tracking: Double = 0, italic: Bool = false) {
        self.italic = italic
        self.face = face
        self.size = size
        self.weight = weight
        self.textStyle = textStyle
        self.tracking = tracking
    }

    /// The token at its nominal size. It does not follow Dynamic Type; use `.bakerType(_:)` in views.
    @available(*, deprecated, message: "Fixed size; use .bakerType(_:) so the token scales with Dynamic Type.")
    public var font: Font {
        return Font(resolvedFont(at: size)).monospacedDigit()
    }

    /// Explicit axes keep the optical cut tied to the actual scaled point size.
    public func resolvedFont(at points: CGFloat, preference: FontPreference = .editorial) -> CTFont {
        if preference == .system || preference == .rounded || (preference == .editorial && face == .sans) {
            #if canImport(UIKit)
            typealias PlatformFont = UIFont
            #else
            typealias PlatformFont = NSFont
            #endif
            let nativeWeight: PlatformFont.Weight = switch face == .serif ? 600 : weight {
            case ..<250: .light
            case ..<450: .regular
            case ..<550: .medium
            case ..<650: .semibold
            case ..<750: .bold
            default: .heavy
            }
            let font = PlatformFont.systemFont(ofSize: points, weight: nativeWeight)
            if preference == .rounded, let descriptor = font.fontDescriptor.withDesign(.rounded) {
                #if canImport(UIKit)
                return UIFont(descriptor: descriptor, size: points) as CTFont
                #else
                return (NSFont(descriptor: descriptor, size: points) ?? font) as CTFont
                #endif
            }
            return font as CTFont
        }

        let name = face == .serif
            ? (italic ? "InstrumentSerif-Italic" : "InstrumentSerif-Regular")
            : (italic ? "Newsreader16pt-Italic" : "Newsreader16pt-Regular")
        var attributes: [CFString: Any] = [kCTFontNameAttribute: name]
        if face == .sans {
            let axes: [NSNumber: NSNumber] = [0x77676874: NSNumber(value: self.weight),
                                              0x6F70737A: NSNumber(value: Double(min(72, max(6, points))))]
            attributes[kCTFontVariationAttribute] = axes
        }
        return CTFontCreateWithFontDescriptor(CTFontDescriptorCreateWithAttributes(attributes as CFDictionary), points, nil)
    }

    public static func fontWeight(_ weight: Double) -> Font.Weight {
        switch weight {
        case ..<250: return .light
        case ..<450: return .regular
        case ..<550: return .medium
        case ..<650: return .semibold
        case ..<750: return .bold
        default: return .heavy
        }
    }
}

public extension BakerTypeToken {
    /// The same scaled style with its own letter spacing, in points (the prototype's em × size).
    /// `.tracking(_:)` after `.bakerType(_:)` has no effect: the modifier's own tracking wins.
    func tracked(_ points: Double) -> BakerTypeToken {
        BakerTypeToken(face: face, size: size, weight: weight, textStyle: textStyle, tracking: points, italic: italic)
    }

    /// The same scaled style at another CSS weight (100…900).
    func weight(_ weight: Double) -> BakerTypeToken {
        BakerTypeToken(face: face, size: size, weight: weight, textStyle: textStyle, tracking: tracking, italic: italic)
    }

    /// The same style in the bundled italic face (Instrument Serif Italic or Newsreader Italic).
    /// `italic(false)` returns the roman face.
    func italic(_ on: Bool = true) -> BakerTypeToken {
        BakerTypeToken(face: face, size: size, weight: weight, textStyle: textStyle, tracking: tracking, italic: on)
    }

    /// A glyph beside text in this style: its own point size, scaled with the same text style.
    func glyph(_ size: Double, weight: Double) -> BakerTypeToken {
        BakerTypeToken(face: .sans, size: size, weight: weight, textStyle: textStyle)
    }
}

public enum BakerType {
    public static let hero = BakerTypeToken(face: .serif, size: 76, weight: 400, textStyle: .largeTitle)
    public static let heroCompact = BakerTypeToken(face: .serif, size: 48, weight: 400, textStyle: .largeTitle)
    public static let large = BakerTypeToken(face: .serif, size: 34, weight: 400, textStyle: .largeTitle)
    public static let title = BakerTypeToken(face: .serif, size: 26, weight: 400, textStyle: .title)
    public static let title3 = BakerTypeToken(face: .serif, size: 20, weight: 400, textStyle: .title3)
    public static let head = BakerTypeToken(face: .sans, size: 17, weight: 600, textStyle: .headline)
    public static let body = BakerTypeToken(face: .sans, size: 17, weight: 400, textStyle: .body)
    public static let callout = BakerTypeToken(face: .sans, size: 16, weight: 400, textStyle: .callout)
    public static let sub = BakerTypeToken(face: .sans, size: 15, weight: 400, textStyle: .subheadline)
    public static let foot = BakerTypeToken(face: .sans, size: 13, weight: 400, textStyle: .footnote)
    public static let cap = BakerTypeToken(face: .sans, size: 12, weight: 600, textStyle: .caption)
    public static let displayItalic = BakerTypeToken(face: .serif, size: 34, weight: 400, textStyle: .largeTitle, italic: true)
    public static let navigation = head
    public static let section = head
    public static let bodyMedium = body.weight(500)
    public static let metadata = BakerTypeToken(face: .sans, size: 13.5, weight: 400, textStyle: .callout)
    public static let metadataItalic = metadata.italic()
    public static let pill = BakerTypeToken(face: .sans, size: 16, weight: 600, textStyle: .body)
    public static let loggedEnergy = BakerTypeToken(face: .serif, size: 60, weight: 400, textStyle: .largeTitle)
    public static let day = BakerTypeToken(face: .serif, size: 24, weight: 400, textStyle: .title)
    public static let total = large
    public static let titleOnPhoto = title
    public static let numeral = title3
    public static let bodyStrong = head
    public static let secondary = sub
    public static let caption = cap
    public static let button = head
}

public extension View {
    /// Apply the token’s scaled font and tracking.
    func bakerType(_ token: BakerTypeToken) -> some View {
        modifier(BakerTypeModifier(token: token))
    }
}

private struct BakerTypeModifier: ViewModifier {
    let token: BakerTypeToken

    @Environment(\.bakerFontPreference) private var preference
    @ScaledMetric private var pointSize: CGFloat

    init(token: BakerTypeToken) {
        self.token = token
        _pointSize = ScaledMetric(wrappedValue: token.size, relativeTo: token.textStyle)
    }

    func body(content: Content) -> some View {
        content
            .font(Font(token.resolvedFont(at: pointSize, preference: preference)).monospacedDigit())
            .tracking(token.tracking + (token.face == .serif && preference == .system ? -0.02 * pointSize : 0))
            .textCase(nil)
    }
}

public extension View {
    func bakerPaperGround() -> some View {
        background(BakerSemanticColor.page.color.ignoresSafeArea())
    }
}

/// The canonical mark shares the data square's pigments and fixed paper seam.
public struct BakerMark: View {
    public let size: CGFloat
    public let generation: Int
    /// `generation` turns the pigments for Welcome's fractal descent; see `BakerMacroSquare.canonical(generation:)`.
    public init(size: CGFloat, generation: Int = 0) {
        self.size = size; self.generation = generation
    }

    public var body: some View {
        BakerMacroSquare.canonical(generation: generation)
            .frame(width: size, height: size)
            .accessibilityLabel(BakerLocalization().text("brand.name"))
    }
}

// MARK: - Caption

public struct BakerCaption: View {
    @Environment(\.colorScheme) private var colorScheme
    private let text: String
    public init(_ text: String) {
        self.text = text
    }
    public var body: some View {
        Text(text)
            .bakerType(BakerType.cap)
            .foregroundStyle((colorScheme == .dark ? BakerColors.dark.textSecondary : BakerColors.light.textTertiary).color)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Hero number

// MARK: - Macro bars

// MARK: - Capsule buttons

public enum BakerCapsuleRole: Sendable { case primary, paper, destructive }

/// A native capsule for primary, secondary and destructive actions.
public struct BakerCapsuleButton: View {
    private let button: BakerActionButton

    public init(_ title: String, systemImage: String? = nil, role: BakerCapsuleRole = .primary, fullWidth: Bool = true, loading: Bool = false, action: @escaping () -> Void) {
        let actionRole: BakerActionButton.Role = switch role {
        case .primary: .primary
        case .paper: .secondary
        case .destructive: .destructive
        }
        button = BakerActionButton(title, role: actionRole, size: fullWidth ? .regular : .compact,
                                   systemImage: systemImage, loading: loading,
                                   loadingTitle: nil, tapHaptic: nil, action: action)
    }

    public var body: some View { button }
}

/// Press feedback shared by v2 controls: a 2% scale with the quick spring.
public struct BakerPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(minWidth: BakerSpacing.minimumTarget, minHeight: BakerSpacing.minimumTarget)
            .contentShape(Rectangle())
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
            .opacity(configuration.isPressed ? 0.92 : 1)
            .animation(BakerMotion.resolved(BakerMotion.press, reduceMotion: reduceMotion), value: configuration.isPressed)
    }
}

// MARK: - Mono header line

private struct BakerCardGroundModifier: ViewModifier {
    let cornerRadius: CGFloat
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content.background(BakerSemanticColor.secondaryGroupedPage.color, in: shape)
            .bakerShadow(.card)
    }
}

public extension View {
    func bakerCardGround(cornerRadius: CGFloat) -> some View {
        modifier(BakerCardGroundModifier(cornerRadius: cornerRadius))
    }
}
