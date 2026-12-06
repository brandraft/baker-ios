import SwiftUI

/// Welcome (01), the locked composition: the mark at W/3 centred on the golden horizon (0.382 H),
/// `baker` on the equator, and Begin, inset by 16 pt, centred at 8/9 H. No chrome, line, chips or
/// Restore (Restore lives only in Settings › Backups). Tapping the mark descends into its
/// bottom-right square, one generation deeper each time.
struct NativeWelcomeV2: View {
    @Environment(\.accessibilityReduceMotion) private var systemReduced
    /// DEBUG `-reduceMotion` plays the Reduce Motion path for proofs without changing the simulator.
    private var reduced: Bool { systemReduced || (DevRouteGate.isEnabled && CommandLine.arguments.contains("-reduceMotion")) }
    let l10n: BakerLocalization
    let onStart: () -> Void

    /// The wordmark's size and tracking, as fractions of the width (gallery `14.2cqw`, `-0.015em`).
    private static let wordmarkWidth = 0.142
    @State private var motion = WelcomeMarkMotion()

    var body: some View {
        GeometryReader { proxy in
            TimelineView(.animation(paused: motion.moment == .still)) { timeline in
                composition(size: proxy.size, date: timeline.date)
            }
        }
        .ignoresSafeArea()
        .bakerPaperGround()
        .toolbar(.hidden, for: .navigationBar)
        .onAppear { motion.enter(reduced: reduced) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("native-root-auth-Welcome")
    }

    private func composition(size: CGSize, date: Date) -> some View {
        let width = size.width
        let height = size.height
        let wordmark = width * Self.wordmarkWidth
        // Under Reduce Motion the entrance is the mark's cross-fade alone; the words are there at once.
        let entrance = motion.moment == .entrance && !reduced ? BakerWelcomeMotion.entrance(at: date.timeIntervalSince(motion.start)) : nil
        return ZStack(alignment: .topLeading) {
            WelcomeMark(side: width / 3, tiles: reduced ? nil : motion.tiles(at: date), generation: motion.shownGeneration(at: date))
                .opacity(motion.opacity(at: date))
                .contentShape(Rectangle())
                .onTapGesture { motion.descend(reduced: reduced) }
                .accessibilityHidden(true)
                .position(x: width / 2, y: height * 0.382)
            Text(l10n.text("brand.name"))
                .bakerType(BakerTypeToken(face: .serif, size: wordmark, weight: 400, textStyle: .largeTitle, tracking: -0.015 * wordmark))
                .dynamicTypeSize(.large)  // A logotype sized by the width; it does not scale with text.
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(BakerSemanticColor.primaryLabel.color)
                .opacity(entrance?.wordmark ?? 1)
                .accessibilityAddTraits(.isHeader)
                // The gallery's 0.88 em line box sits 34 % above the equator, so the glyphs' centre
                // falls 0.141 em below it.
                .position(x: width / 2, y: height / 2 + 0.141 * wordmark)
            BakerPrimaryButton(l10n.text("s9.begin")) {
                BakerHaptic.light.fire()
                onStart()
            }
            .frame(width: max(0, width - 2 * BakerSpacing.screen))
            .opacity(entrance?.button ?? 1)
            .accessibilityIdentifier("native-welcome-start")
            .position(x: width / 2, y: height * 8 / 9)
        }
    }
}

/// Which moment the mark is in and when it began; each frame is drawn from the time since then.
/// Reduce Motion replaces both moments with the 200 ms cross-fade: 100 ms out, the swap, 100 ms
/// in. The entrance cross-fades from the bare paper.
@MainActor @Observable
final class WelcomeMarkMotion {
    enum Moment: Equatable { case entrance, descent, crossFade, still }

    /// Welcome opens mid-entrance, so its first frame is already the entrance's first frame.
    private(set) var moment = Moment.entrance
    private(set) var start = Date.now
    private(set) var generation = 0
    /// The generation the cross-fade leaves, or nil when it fades in from the bare paper.
    private var fadingFrom: Int?
    private var entered = false
    private var run = 0

    /// Plays once per Welcome, so a Back from About you finds it still.
    func enter(reduced: Bool) {
        guard !entered else { return }
        entered = true
        if reduced {
            fadingFrom = nil
            play(.crossFade, seconds: 2 * BakerMotion.fractalFadeHalf)
        } else {
            play(.entrance, seconds: BakerMotion.welcomeSubdivision)
        }
    }

    /// A tap on the mark: one generation deeper. Tapping mid-animation commits any in-flight
    /// descent step and starts the next generation immediately.
    func descend(reduced: Bool) {
        if reduced {
            fadingFrom = generation
            generation += 1
            play(.crossFade, seconds: 2 * BakerMotion.fractalFadeHalf)
        } else {
            if moment == .descent { generation += 1 }
            play(.descent, seconds: BakerMotion.fractalDescent) { self.generation += 1 }
        }
    }

    /// The cross-fade's opacity: out over the first half, in over the second; 1 otherwise.
    func opacity(at date: Date) -> Double {
        guard moment == .crossFade else { return 1 }
        let half = BakerMotion.fractalFadeHalf
        let t = max(0, date.timeIntervalSince(start))
        if t < half { return fadingFrom == nil ? 0 : 1 - Self.easeOut(t / half) }
        return Self.easeIn(min(1, (t - half) / half))
    }

    /// The generation on screen: the old one until the cross-fade's midpoint, then the new one.
    func shownGeneration(at date: Date) -> Int {
        guard moment == .crossFade, let from = fadingFrom,
              date.timeIntervalSince(start) < BakerMotion.fractalFadeHalf else { return generation }
        return from
    }

    private static func easeOut(_ x: Double) -> Double { 1 - (1 - x) * (1 - x) }
    private static func easeIn(_ x: Double) -> Double { x * x }

    /// The moving mark's tiles, or nil at rest.
    func tiles(at date: Date) -> [BakerMarkTile]? {
        let elapsed = max(0, date.timeIntervalSince(start))
        switch moment {
        case .entrance: return BakerWelcomeMotion.entrance(at: elapsed).tiles
        case .descent: return BakerWelcomeMotion.descent(at: elapsed)
        case .crossFade, .still: return nil
        }
    }

    private func play(_ next: Moment, seconds: Double, then finish: @escaping @MainActor () -> Void = {}) {
        run += 1
        let current = run
        moment = next
        start = .now
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(seconds))
            guard current == run else { return }
            finish()
            moment = .still
        }
    }
}

/// The brand mark. At rest it is the canonical mark itself; in motion each tile is painted from
/// that mark (its seat's pigment mapped onto the tile and clipped to it), so the pigments still
/// come only from `BakerMacroSquare`.
private struct WelcomeMark: View {
    let side: CGFloat
    let tiles: [BakerMarkTile]?
    let generation: Int

    var body: some View {
        if let tiles {
            Canvas { canvas, size in
                guard let mark = canvas.resolveSymbol(id: 0) else { return }
                let scale = size.width / 100
                for tile in tiles {
                    var layer = canvas
                    layer.opacity = tile.opacity
                    let target = CGRect(x: tile.rect.minX * scale, y: tile.rect.minY * scale,
                                        width: tile.rect.width * scale, height: tile.rect.height * scale)
                    layer.clip(to: Path(target))
                    // The seat, inset so no seam paper reaches the clip edge, mapped onto the tile.
                    let seat = tile.seat.rect.insetBy(dx: 2, dy: 2)
                    let sx = tile.rect.width / seat.width
                    let sy = tile.rect.height / seat.height
                    layer.translateBy(x: target.minX - seat.minX * scale * sx, y: target.minY - seat.minY * scale * sy)
                    layer.scaleBy(x: sx, y: sy)
                    layer.draw(mark, in: CGRect(origin: .zero, size: size))
                }
            } symbols: {
                BakerMacroSquare.canonical(generation: generation).frame(width: side, height: side).tag(0)
            }
            .frame(width: side, height: side)
        } else {
            BakerMark(size: side, generation: generation)
        }
    }
}
