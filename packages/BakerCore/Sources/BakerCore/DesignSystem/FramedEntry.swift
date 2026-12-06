import CoreGraphics
import Foundation

/// One rectangle of Welcome's moving mark, in the mark's 100 × 100 space. `seat` names the
/// canonical seat whose pigment fills it, so the view paints every tile from the mark itself
/// (`BakerMacroSquare.canonical(generation:)`) and no pigment leaves the macro square view.
public struct BakerMarkTile: Equatable, Sendable {
    public enum Seat: Sendable, CaseIterable {
        case left, topRight, bottomRight

        /// The seat's rectangle in the canonical mark.
        public var rect: CGRect {
            switch self {
            case .left: CGRect(x: 0, y: 0, width: 60, height: 100)
            case .topRight: CGRect(x: 63.6, y: 0, width: 36.4, height: 60)
            case .bottomRight: CGRect(x: 63.6, y: 63.6, width: 36.4, height: 36.4)
            }
        }
    }

    public let rect: CGRect
    public let seat: Seat
    public var opacity = 1.0
}

/// design.md §9 moment 1, frame by frame, as the gallery's Welcome draws it. Timings are
/// `BakerMotion`'s; the eases and the words' fade windows are the gallery's keyframes.
public enum BakerWelcomeMotion {
    static let seam = 3.6

    public struct EntranceFrame: Equatable, Sendable {
        public let tiles: [BakerMarkTile]
        public let wordmark: Double
        public let button: Double
    }

    /// The entrance at `t` seconds: one full square fades in, then splits into the golden tiles at
    /// the first and second cuts (exponential ease-out); the wordmark and Begin fade in after.
    public static func entrance(at t: Double) -> EntranceFrame {
        let fadeIn = quartOut(t / 0.20)
        let cut1 = expoOut((t - BakerMotion.welcomeFirstCut) / 0.56)
        let cut2 = expoOut((t - BakerMotion.welcomeSecondCut) / 0.56)
        let leftWidth = 100 - 40 * cut1
        let rightX = leftWidth + seam * cut1
        let rightWidth = max(0, 100 - rightX)
        let topHeight = 100 - 40 * cut2
        let bottomY = topHeight + seam * cut2
        var tiles = [BakerMarkTile(rect: CGRect(x: 0, y: 0, width: leftWidth, height: 100), seat: .left, opacity: fadeIn)]
        if cut1 > 0.01 { tiles.append(.init(rect: CGRect(x: rightX, y: 0, width: rightWidth, height: topHeight), seat: .topRight)) }
        if cut2 > 0.01 { tiles.append(.init(rect: CGRect(x: rightX, y: bottomY, width: rightWidth, height: max(0, 100 - bottomY)), seat: .bottomRight)) }
        return EntranceFrame(tiles: tiles.filter(\.visible), wordmark: quartOut((t - 0.50) / 0.42), button: quartOut((t - 0.64) / 0.40))
    }

    /// The descent at `t` seconds, seats named in the generation being left: a log-scale zoom
    /// (36.4 → 100, anchored at the bottom-right corner, constant 3.6 seam) into the bottom-right
    /// square while it subdivides. At the end the frame is the canonical mark one generation on.
    public static func descent(at t: Double) -> [BakerMarkTile] {
        let p = clamp(t / BakerMotion.fractalDescent)
        let sub1 = expoOut(p / 0.46)
        let sub2 = expoOut((p - 0.16) / 0.46)
        let zoom = quartInOut((p - 0.14) / 0.86)
        let child = 36.4 * pow(100 / 36.4, zoom)
        let childOrigin = 100 - child
        let parent = 100 * child / 36.4
        let parentOrigin = 100 - parent
        let parentEnd = childOrigin - seam
        let split = (child - seam) * 60 / 96.4
        let childLeft = child - (child - split) * sub1
        let rightX = childOrigin + childLeft + seam * sub1
        let rightWidth = max(0, 100 - rightX)
        let topHeight = child - (child - split) * sub2
        let bottomY = childOrigin + topHeight + seam * sub2
        var tiles: [BakerMarkTile] = []
        if parentEnd > 0 {
            tiles.append(.init(rect: CGRect(x: parentOrigin, y: parentOrigin, width: parentEnd - parentOrigin, height: parent), seat: .left))
            tiles.append(.init(rect: CGRect(x: childOrigin, y: parentOrigin, width: 100 - childOrigin, height: parentEnd - parentOrigin), seat: .topRight))
        }
        tiles.append(.init(rect: CGRect(x: childOrigin, y: childOrigin, width: childLeft, height: child), seat: .bottomRight))
        if sub1 > 0.01 { tiles.append(.init(rect: CGRect(x: rightX, y: childOrigin, width: rightWidth, height: topHeight), seat: .left)) }
        if sub2 > 0.01 { tiles.append(.init(rect: CGRect(x: rightX, y: bottomY, width: rightWidth, height: max(0, 100 - bottomY)), seat: .topRight)) }
        return tiles.filter(\.visible)
    }

    private static func clamp(_ value: Double) -> Double { min(1, max(0, value)) }
    private static func expoOut(_ value: Double) -> Double { let t = clamp(value); return t >= 1 ? 1 : 1 - pow(2, -10 * t) }
    private static func quartOut(_ value: Double) -> Double { 1 - pow(1 - clamp(value), 4) }
    private static func quartInOut(_ value: Double) -> Double {
        let t = clamp(value)
        return t < 0.5 ? 8 * pow(t, 4) : 1 - pow(-2 * t + 2, 4) / 2
    }
}

private extension BakerMarkTile {
    var visible: Bool { rect.width > 0.05 && rect.height > 0.05 && opacity > 0 }
}
