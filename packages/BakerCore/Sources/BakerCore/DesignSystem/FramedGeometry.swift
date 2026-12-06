import Foundation

/// Tile coordinates are in a 100-unit square. Missing seats have no pigment.
public struct BakerMacroTile: Equatable, Sendable {
    public let macro: BakerMacro
    public let rect: CGRect

    public init(_ macro: BakerMacro, _ x: Double, _ y: Double, _ width: Double, _ height: Double) {
        self.macro = macro
        rect = CGRect(x: x, y: y, width: width, height: height)
    }
}

public enum BakerFramedGeometry {
    public static let seam = 3.6
    public static let canonical = [
        BakerMacroTile(.protein, 0, 0, 60, 100),
        BakerMacroTile(.carbs, 63.6, 0, 36.4, 60),
        BakerMacroTile(.fat, 63.6, 63.6, 36.4, 36.4)
    ]

    /// Positive energy shares keep fixed seats. Only trace shares hit the 1.5-unit guard.
    public static func macroRects(protein: Double, carbs: Double, fat: Double) -> [BakerMacroTile] {
        let grams = [protein, carbs, fat].map { $0.isFinite ? max(0, $0) : 0 }
        guard let largest = grams.max(), largest > 0 else { return [] }
        let p = grams[0] / largest * 4
        let c = grams[1] / largest * 4
        let f = grams[2] / largest * 9
        let available = 100 - seam
        func guarded(_ v: Double) -> Double { min(available - 1.5, max(1.5, v)) }
        if p == 0 && (c == 0 || f == 0) { return [.init(c > 0 ? .carbs : .fat, 0, 0, 100, 100)] }
        if c + f == 0 { return [.init(.protein, 0, 0, 100, 100)] }
        if p == 0 {
            let h = guarded(available * c / (c + f))
            return [.init(.carbs, 0, 0, 100, h), .init(.fat, 0, h + seam, 100, available - h)]
        }
        let share = p / (p + c + f)
        if c == 0 || f == 0 {
            let w = guarded(available * share)
            return [.init(.protein, 0, 0, w, 100), .init(c > 0 ? .carbs : .fat, w + seam, 0, available - w, 100)]
        }
        let w = guarded(available * available * share / (100 - seam * share))
        let h = guarded(available * c / (c + f))
        return [.init(.protein, 0, 0, w, 100), .init(.carbs, w + seam, 0, available - w, h),
                .init(.fat, w + seam, h + seam, available - w, available - h)]
    }

    /// Top inset in the available field. Tall content starts at the scrolling origin.
    /// Centered content sits in the middle of the field. The golden anchor is measured from the
    /// screen (design.md §5): `0.382 · screen − fieldTop − content / 2`, where `fieldTop` is the
    /// field's top edge in screen coordinates. Without a screen height the field stands in for it
    /// and `fieldTop` is ignored, since it only means something against the screen.
    /// Either way the result is clamped to `[0, field − content]`.
    public static func topInset(field: CGFloat, content: CGFloat, golden: Bool = false,
                                fieldTop: CGFloat = 0, screen: CGFloat? = nil) -> CGFloat {
        let anchor = golden ? screen.map { 0.382 * $0 - fieldTop } ?? 0.382 * field : field * 0.5
        return max(0, min(field - content, anchor - content / 2))
    }

    /// Gallery loads 30, 32, 34 occupy 66%, 78%, 90%. Equal loads share the middle height.
    public static func monolithFraction(load: Double, range: ClosedRange<Double>) -> CGFloat {
        let span = range.upperBound - range.lowerBound
        guard span > 0 else { return 0.78 }
        return 0.66 + 0.24 * min(1, max(0, (load - range.lowerBound) / span))
    }
}

/// Licence files arrive hard-wrapped at about 70 columns. On a phone those breaks land mid-line,
/// so the display joins each paragraph's lines. Blank lines and short all-caps headings
/// (PREAMBLE, DEFINITIONS) keep their own lines. A `-----` rule is wider than a phone line, so it
/// becomes a paragraph break; runs of blank lines collapse to one.
public enum BakerLicenceText {
    public static func unwrapped(_ text: String) -> String {
        func isRule(_ line: String) -> Bool { !line.isEmpty && line.allSatisfy { $0 == "-" } }
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .map { isRule($0) ? "" : $0 }
        var result = ""
        var previous: String?
        var heading = false
        for line in lines {
            if let last = previous {
                if line.isEmpty && last.isEmpty { continue }
                result += !line.isEmpty && !last.isEmpty && !heading ? " " : "\n"
                heading = last.isEmpty && line.count <= 32 && line.contains(where: \.isLetter) && line == line.uppercased()
            }
            result += line
            previous = line
        }
        return result.trimmingCharacters(in: .newlines)
    }
}
