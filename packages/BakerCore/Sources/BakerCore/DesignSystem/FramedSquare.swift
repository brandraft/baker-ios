import SwiftUI

/// Kitchen Mineral pigments belong only inside this square. Use one data or brand square per screen.
public struct BakerMacroSquare: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduced
    private let tiles: [BakerMacroTile]
    private let label: String
    private var seamColor: Color?
    private let undo: Bool
    private var generation = 0
    /// Exact inputs. Under Reduce Motion any change, even below the label's whole grams, fades.
    private let identity: String

    public init(protein: Double, carbs: Double, fat: Double, undo: Bool = false, seamColor: Color? = nil) {
        tiles = BakerFramedGeometry.macroRects(protein: protein, carbs: carbs, fat: fat)
        func grams(_ value: Double) -> String { max(0, value).formatted(.number.precision(.fractionLength(0))) }
        label = BakerLocalization().text("fe.macroGrams", values: ["p": grams(protein), "c": grams(carbs), "f": grams(fat)])
        self.seamColor = seamColor
        self.undo = undo
        identity = [protein, carbs, fat].map { String($0) }.joined(separator: "|")
    }

    private init(generation: Int) {
        tiles = BakerFramedGeometry.canonical
        label = BakerLocalization().text("brand.name")
        undo = false
        self.generation = generation
        identity = "canonical|" + String(generation)
    }
    public static var canonical: Self { Self(generation: 0) }

    /// The brand mark one generation deeper in Welcome's fractal descent. Each generation turns the
    /// three Kitchen Mineral pigments one seat, as the gallery's `currentFractalPalette` does: at
    /// generation 1 the seats [P, C, F] take [F, P, C]. The descent rotates colour without any
    /// caller naming a pigment. Generation 0 is `canonical`; the cycle repeats every 3.
    public static func canonical(generation: Int) -> Self { Self(generation: generation) }

    public var body: some View {
        if !tiles.isEmpty {
            ZStack(alignment: .topLeading) {
                seamColor ?? BakerColors.palette(for: scheme == .dark ? .dark : .light).paper.color
                ForEach(BakerMacro.allCases, id: \.self) { macro in
                    let seat = tiles.first { $0.macro == macro }?.rect ?? collapsed(macro)
                    MacroPlane(seat: seat).fill(pigment(seated(macro)))
                }
            }
            // Replace the entire plate on reduced motion so geometry swaps while the ink fades.
            .id(reduced ? identity : "")
            .transition(.opacity)
            .aspectRatio(1, contentMode: .fit)
            .animation(reduced ? BakerMotion.reducedFade : (undo ? BakerMotion.undoReflow : BakerMotion.saveReflow), value: tiles)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityAddTraits(.isImage)
        }
    }

    private func collapsed(_ macro: BakerMacro) -> CGRect {
        switch macro {
        case .protein: CGRect(x: 0, y: 0, width: 0, height: 100)
        case .carbs: CGRect(x: 100, y: 0, width: 0, height: 0)
        case .fat: CGRect(x: 100, y: 100, width: 0, height: 0)
        }
    }

    /// The pigment drawn in a seat after `generation` turns.
    private func seated(_ macro: BakerMacro) -> BakerMacro {
        let all = BakerMacro.allCases
        let index = all.firstIndex(of: macro) ?? 0
        return all[((index - generation) % all.count + all.count) % all.count]
    }

    private func pigment(_ macro: BakerMacro) -> Color {
        switch macro {
        case .protein: Color(hex: scheme == .dark ? "E87458" : "C4492D")
        case .carbs: Color(hex: scheme == .dark ? "EBC05B" : "C99020")
        case .fat: Color(hex: scheme == .dark ? "6FAF84" : "3A5F46")
        }
    }
}

private struct MacroPlane: Shape {
    var seat: CGRect
    var animatableData: AnimatablePair<CGPoint.AnimatableData, CGSize.AnimatableData> {
        get { .init(seat.origin.animatableData, seat.size.animatableData) }
        set { seat.origin.animatableData = newValue.first; seat.size.animatableData = newValue.second }
    }
    func path(in rect: CGRect) -> Path {
        Path(seat.applying(CGAffineTransform(scaleX: rect.width / 100, y: rect.height / 100)))
    }
}

extension BakerMacroSquare {
    /// The pigment in each seat [P, C, F], for tests.
    func seatPigments() -> [BakerMacro] { BakerMacro.allCases.map(seated) }
}
