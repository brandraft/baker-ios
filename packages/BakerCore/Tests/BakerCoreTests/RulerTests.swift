import XCTest
@testable import BakerCore

/// `BakerScale`'s geometry (C1-DS item 3) and its typed unit (item 4).
final class RulerTests: XCTestCase {
    private let spacing = 12.0
    private typealias Ruler = BakerGeometry.Ruler

    // MARK: Opening offset

    func testOpensOnTheBoundValueAtAnyWidth() {
        // 80 kg on 30…300 kg at 0.1: step 500 sits under the needle, wherever the ruler is first laid out.
        let index = Ruler.index(for: 80, range: 30...300, step: 0.1)
        XCTAssertEqual(index, 500)
        XCTAssertEqual(Ruler.offset(index: index, spacing: spacing), 6000)
        for width in [0.0, 320, 402, 1024] {
            // Tick i is drawn at width / 2 + i * spacing - offset: the needle's x.
            XCTAssertEqual(width / 2 + Double(index) * spacing - Ruler.offset(index: index, spacing: spacing), width / 2)
        }
    }

    func testOpeningKeepsAValueBetweenStepsAndClampsOutsideTheRange() {
        XCTAssertEqual(Ruler.index(for: 113, range: 0...500, step: 5), 23)
        XCTAssertEqual(Ruler.index(for: -20, range: 0...500, step: 5), 0)
        XCTAssertEqual(Ruler.index(for: 900, range: 0...500, step: 5), 100)
        XCTAssertEqual(Ruler.index(for: 1, range: 0...0, step: 0), 0)
        XCTAssertEqual(Ruler.count(range: 30...300, step: 0.1), 2700)
    }

    func testOnlyTheTicksOnScreenAreDrawn() {
        let visible = Ruler.visible(offset: 6000, width: 402, spacing: spacing, count: 2700)
        XCTAssertEqual(visible, 482...518)
        XCTAssertLessThan(visible!.count, 40)
        XCTAssertEqual(Ruler.visible(offset: 0, width: 402, spacing: spacing, count: 2700)?.lowerBound, 0)
        XCTAssertEqual(Ruler.visible(offset: 32_400, width: 402, spacing: spacing, count: 2700)?.upperBound, 2700)
    }

    // MARK: Snapping

    func testAOneStepDragMovesOneStep() {
        let start = Ruler.offset(index: 145, spacing: spacing)
        let offset = Ruler.dragged(from: start, translation: -12, count: 300, spacing: spacing)
        XCTAssertEqual(Ruler.landing(offset: offset, velocity: 0, count: 300, spacing: spacing), 146)
        let back = Ruler.dragged(from: start, translation: 12, count: 300, spacing: spacing)
        XCTAssertEqual(Ruler.landing(offset: back, velocity: 0, count: 300, spacing: spacing), 144)
    }

    func testASlowDragLandsOnTheStepNearestTheLift() {
        let start = Ruler.offset(index: 50, spacing: spacing)
        for (travel, expected) in [(-300.0, 75), (-305, 75), (-307, 76), (-120, 60), (5, 50), (7, 49)] {
            let offset = Ruler.dragged(from: start, translation: travel, count: 100, spacing: spacing)
            // A finger still drifting at 200 pt/s when it lifts carries nothing past the nearest step.
            XCTAssertEqual(Ruler.landing(offset: offset, velocity: 200, count: 100, spacing: spacing), expected, "\(travel)")
            XCTAssertEqual(Ruler.landing(offset: offset, velocity: -200, count: 100, spacing: spacing), expected, "\(travel)")
        }
    }

    func testAFlickCarriesOnAndStopsAtTheEnds() {
        let start = Ruler.offset(index: 50, spacing: spacing)
        // 1,400 pt/s is 1,000 above the flick speed: about 499 pt, 42 steps further.
        XCTAssertEqual(Ruler.landing(offset: start, velocity: 1400, count: 300, spacing: spacing), 92)
        XCTAssertEqual(Ruler.landing(offset: start, velocity: -1400, count: 300, spacing: spacing), 8)
        // An unhurried drag (XCUITest's slow drag is about 280 pt/s) carries nothing.
        XCTAssertEqual(Ruler.landing(offset: start, velocity: 380, count: 300, spacing: spacing), 50)
        XCTAssertEqual(Ruler.landing(offset: start, velocity: 9000, count: 100, spacing: spacing), 100)
        XCTAssertEqual(Ruler.landing(offset: start, velocity: -9000, count: 100, spacing: spacing), 0)
    }

    func testDraggingPastAnEndResists() {
        XCTAssertEqual(Ruler.dragged(from: 0, translation: 100, count: 10, spacing: spacing), -35, accuracy: 0.0001)
        XCTAssertEqual(Ruler.dragged(from: 120, translation: -100, count: 10, spacing: spacing), 155, accuracy: 0.0001)
        XCTAssertEqual(Ruler.landing(offset: -35, velocity: 0, count: 10, spacing: spacing), 0)
        XCTAssertEqual(Ruler.landing(offset: 155, velocity: 0, count: 10, spacing: spacing), 10)
    }

    // MARK: Glide

    /// The offsets a glide shows at 60 frames a second until it is done.
    private func frames(_ glide: Ruler.Glide) -> [Double] {
        var out: [Double] = []
        var t = 0.0
        while !glide.isDone(at: t), out.count < 600 { out.append(glide.offset(at: t)); t += 1.0 / 60 }
        out.append(glide.target)
        return out
    }

    func testAFlickGlidesFromTheLiftToItsLandingWritingEveryStepItPasses() {
        let start = Ruler.offset(index: 50, spacing: spacing)
        let glide = Ruler.Glide(from: start, velocity: 700, count: 300, spacing: spacing)
        XCTAssertEqual(glide.landing, Ruler.landing(offset: start, velocity: 700, count: 300, spacing: spacing))
        XCTAssertEqual(glide.landing, 62)
        // It leaves at the lift's speed and slows down.
        let first = (glide.offset(at: 0.001) - start) / 0.001
        XCTAssertEqual(first, 700, accuracy: 2)
        let path = frames(glide)
        XCTAssertLessThan(path.count, 150, "done in under 2.5 s")
        let moves = zip(path, path.dropFirst()).map { $1 - $0 }
        XCTAssertTrue(moves.allSatisfy { $0 >= 0 }, "never turns back")
        let gliding = moves.dropLast()
        XCTAssertTrue(zip(gliding, gliding.dropFirst()).allSatisfy { $1 <= $0 + 1e-9 }, "never speeds up")
        XCTAssertLessThan(moves.last ?? 0, Ruler.Glide.arrival * 1.2, "the last frame snaps less than a third of a point onto the step")
        XCTAssertTrue(path.allSatisfy { $0 <= glide.target + 1e-9 }, "never passes the landing")
        // Each frame writes the step under the needle; at this speed no frame skips one.
        let steps = path.map { Ruler.step(at: $0, count: 300, spacing: spacing) }
        XCTAssertEqual(steps.first, 50)
        XCTAssertEqual(steps.last, 62)
        XCTAssertEqual(Array(Set(steps)).sorted(), Array(50...62))
    }

    func testASlowLiftSettlesOntoTheNearestStepInAFewFrames() {
        let glide = Ruler.Glide(from: 605, velocity: 120, count: 300, spacing: spacing)
        XCTAssertEqual(glide.landing, 50)
        XCTAssertEqual(glide.timeConstant, Ruler.Glide.settle)
        XCTAssertLessThan(frames(glide).count, 15)
        // Back past an end, it settles onto the end.
        let past = Ruler.Glide(from: -35, velocity: -2000, count: 10, spacing: spacing)
        XCTAssertEqual(past.target, 0)
        XCTAssertTrue(frames(past).allSatisfy { $0 <= 0 })
    }

    func testATouchStopsAGlideWhereItIsAndTheNextDragStartsThere() {
        let start = Ruler.offset(index: 50, spacing: spacing)
        let glide = Ruler.Glide(from: start, velocity: 1400, count: 300, spacing: spacing)
        let caught = glide.offset(at: 0.2)
        XCTAssertGreaterThan(caught, start)
        XCTAssertLessThan(caught, glide.target)
        // The value is the step under the needle there, not the landing.
        let shown = Ruler.step(at: caught, count: 300, spacing: spacing)
        XCTAssertLessThan(shown, glide.landing)
        // A drag from the caught offset moves from there, one to one.
        XCTAssertEqual(Ruler.dragged(from: caught, translation: -24, count: 300, spacing: spacing), caught + 24, accuracy: 1e-9)
        // Lifted without dragging, it settles onto the step it shows.
        XCTAssertEqual(Ruler.Glide(from: caught, velocity: 0, count: 300, spacing: spacing).landing, shown)
    }

    // MARK: Unit

    func testFractionDigitsFollowTheStep() {
        XCTAssertEqual(BakerScaleUnit.fractionDigits(step: 5), 0)
        XCTAssertEqual(BakerScaleUnit.fractionDigits(step: 1), 0)
        XCTAssertEqual(BakerScaleUnit.fractionDigits(step: 0.5), 1)
        XCTAssertEqual(BakerScaleUnit.fractionDigits(step: 0.1), 1)
        XCTAssertEqual(BakerScaleUnit.fractionDigits(step: 0.05), 2)
        XCTAssertEqual(BakerScaleUnit.fractionDigits(step: 0), 0)
    }

    func testEveryUnitPrintsItsSymbol() {
        let symbols: [(BakerScaleUnit, String)] = [
            (.grams, "g"), (.millilitres, "ml"), (.kilograms, "kg"), (.pounds, "lb"), (.centimetres, "cm"), (.kcal, "kcal"),
            (.reps, "reps"), (.minutes, "min"), (.seconds, "sec"), (.kilogramsPerWeek, "kg a week"), (.portion("slice"), "slice"),
        ]
        for (unit, symbol) in symbols { XCTAssertEqual(unit.symbol, symbol) }
    }

    func testEveryUnitSpeaksItsWords() {
        let spoken: [(BakerScaleUnit, Double, Double, String)] = [
            (.grams, 113, 5, "113 grams"),
            (.grams, 1, 1, "1 gram"),
            (.millilitres, 250, 5, "250 millilitres"),
            (.kilograms, 74.5, 0.1, "74.5 kilograms"),
            (.kilograms, 80, 0.1, "80 kilograms"),
            (.kilograms, 1, 0.5, "1 kilogram"),
            (.pounds, 135, 2.5, "135 pounds"),
            (.centimetres, 175, 1, "175 centimetres"),
            (.kcal, 1850, 10, "1850 calories"),
            (.reps, 8, 1, "8 reps"),
            (.reps, 1, 1, "1 rep"),
            (.minutes, 30, 1, "30 minutes"),
            (.seconds, 45, 5, "45 seconds"),
            (.kilogramsPerWeek, 0.75, 0.01, "0.75 kilograms a week"),
            (.kilogramsPerWeek, 1, 0.01, "1 kilogram a week"),
        ]
        for (unit, value, step, expected) in spoken { XCTAssertEqual(unit.spoken(value, step: step), expected) }
    }

    func testPortionsSpeakAsThePortionSheetReadsAServing() {
        let cup = BakerScaleUnit.portion("1 cup")
        XCTAssertEqual(cup.spoken(1, step: 0.25), "1 cup")
        XCTAssertEqual(cup.spoken(1.5, step: 0.25), FoodServingText.serving(label: "1 cup", quantity: 1.5))
        XCTAssertEqual(cup.spoken(1.5, step: 0.25), "1.5 × 1 cup")
        XCTAssertEqual(BakerScaleUnit.portion("1 medium").spoken(2, step: 0.5), "2 × 1 medium")
    }

    func testSpokenValuesRoundToTheStepsDigits() {
        // A binding that carries float noise (35 + 100 × 0.1) still reads cleanly.
        XCTAssertEqual(BakerScaleUnit.kilograms.spoken(35 + 100 * 0.1, step: 0.1), "45 kilograms")
        XCTAssertEqual(BakerScaleUnit.kilograms.spoken(72.46, step: 0.1), "72.5 kilograms")
    }
}

/// Token variants shared by Today, You, Training and Settings (C1-DS items 8 and 9).
final class TypeVariantTests: XCTestCase {
    func testVariantsKeepTheTokenAndChangeOneThing() {
        let tracked = BakerType.heroCompact.tracked(-1.68)
        XCTAssertEqual(tracked.size, 48)
        XCTAssertEqual(tracked.weight, 400)
        XCTAssertEqual(tracked.tracking, -1.68)
        let semibold = BakerType.sub.tracked(0.5).weight(600)
        XCTAssertEqual(semibold.weight, 600)
        XCTAssertEqual(semibold.tracking, 0.5)
        XCTAssertEqual(semibold.textStyle, .subheadline)
        let glyph = BakerType.title3.glyph(20, weight: 500)
        XCTAssertEqual(glyph.face, .sans)
        XCTAssertEqual(glyph.size, 20)
        XCTAssertEqual(glyph.textStyle, .title3)
        XCTAssertEqual(glyph.tracking, 0)
    }
}
