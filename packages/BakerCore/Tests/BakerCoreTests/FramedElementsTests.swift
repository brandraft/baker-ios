import CoreText
import XCTest
@testable import BakerCore

final class FramedElementsTests: XCTestCase {
    func testZeroSingleAndPairedSeats() {
        func tiles(_ p: Double, _ c: Double, _ f: Double) -> [BakerMacroTile] {
            BakerFramedGeometry.macroRects(protein: p, carbs: c, fat: f)
        }
        XCTAssertEqual(tiles(-1, 0, 0), [])
        for (index, grams) in [[1, 0, 0], [0, 1, 0], [0, 0, 1]].enumerated() {
            XCTAssertEqual(tiles(Double(grams[0]), Double(grams[1]), Double(grams[2])),
                           [.init(BakerMacro.allCases[index], 0, 0, 100, 100)])
        }
        let skyr = tiles(10, 4, 0)
        XCTAssertEqual(skyr.map(\.macro), [.protein, .carbs])
        XCTAssertEqual(skyr[0].rect.width, 96.4 * 10 / 14, accuracy: 1e-12)
        XCTAssertEqual(skyr[1].rect.minX - skyr[0].rect.maxX, 3.6, accuracy: 1e-12)
        let pf = tiles(9, 0, 4)
        XCTAssertEqual(pf.map(\.macro), [.protein, .fat])
        XCTAssertEqual(pf[1].rect.minX, 51.8, accuracy: 1e-12)
        XCTAssertEqual(pf[1].rect.width, 48.2, accuracy: 1e-12)
        let cf = tiles(0, 9, 4)
        XCTAssertEqual(cf.map(\.macro), [.carbs, .fat])
        XCTAssertEqual(cf[0].rect.height, 48.2, accuracy: 1e-12)
        XCTAssertEqual(cf[1].rect.minY, 51.8, accuracy: 1e-12)
        XCTAssertEqual(tiles(1e-12, 10, 10)[0].rect.width, 1.5)
        XCTAssertEqual(tiles(10, 1e-12, 10)[1].rect.height, 1.5)
        XCTAssertEqual(tiles(10, 1e-12, 0)[1].rect.width, 1.5, accuracy: 1e-12)
    }

    func testUnclampedEnergySharesAndCanonicalMark() {
        XCTAssertEqual(BakerFramedGeometry.canonical, [
            .init(.protein, 0, 0, 60, 100), .init(.carbs, 63.6, 0, 36.4, 60), .init(.fat, 63.6, 63.6, 36.4, 36.4)
        ])
        for p in stride(from: 4.0, through: 40, by: 2) {
            for c in stride(from: 4.0, through: 40, by: 2) {
                for f in stride(from: 2.0, through: 20, by: 2) {
                    let tiles = BakerFramedGeometry.macroRects(protein: p, carbs: c, fat: f)
                    let areas = tiles.map { $0.rect.width * $0.rect.height }
                    let energy = [p * 4, c * 4, f * 9]
                    for (area, kcal) in zip(areas, energy) {
                        let actual = area / areas.reduce(0, +)
                        let expected = kcal / energy.reduce(0, +)
                        XCTAssertLessThan(abs(actual / expected - 1), 1e-9)
                    }
                }
            }
        }
    }

    func testCenteredFieldAndSetHeights() {
        XCTAssertEqual(BakerFramedGeometry.topInset(field: 800, content: 200), 300)
        // The golden horizon is 0.382 of the screen, not of the field. iPhone 17 Pro: 874 pt screen,
        // a field from 116 pt under the inline bar to the dock at 782 pt, 96 pt of content.
        let inset = BakerFramedGeometry.topInset(field: 666, content: 96, golden: true, fieldTop: 116, screen: 874)
        XCTAssertEqual(116 + inset + 48, 0.382 * 874, accuracy: 1e-9)
        XCTAssertEqual(inset, 0.382 * 874 - 116 - 48, accuracy: 1e-9)
        // Clamped to the field: never above its top, never past its bottom.
        XCTAssertEqual(BakerFramedGeometry.topInset(field: 300, content: 96, golden: true, fieldTop: 400, screen: 874), 0)
        XCTAssertEqual(BakerFramedGeometry.topInset(field: 200, content: 96, golden: true, fieldTop: -400, screen: 874), 104)
        XCTAssertEqual(BakerFramedGeometry.topInset(field: 100, content: 400, golden: true, fieldTop: 116, screen: 874), 0)
        // Without a screen height the field stands in for it (the round-1 behaviour), and
        // `fieldTop` is ignored: it is a screen coordinate with nothing to measure against.
        XCTAssertEqual(BakerFramedGeometry.topInset(field: 800, content: 200, golden: true), 205.6, accuracy: 1e-9)
        XCTAssertEqual(BakerFramedGeometry.topInset(field: 800, content: 200, golden: true, fieldTop: 116), 205.6, accuracy: 1e-9)
        for (load, height) in [(30.0, 0.66), (32, 0.78), (34, 0.90)] {
            XCTAssertEqual(BakerFramedGeometry.monolithFraction(load: load, range: 30...34), height, accuracy: 1e-12)
        }
        XCTAssertEqual(BakerFramedGeometry.monolithFraction(load: 0, range: 0...0), 0.78)
    }

    func testFractalGenerationsTurnPigmentsLikeTheGallery() {
        // Gallery `currentFractalPalette`: s = (3 − cycle % 3) % 3.
        let expected: [[BakerMacro]] = [[.protein, .carbs, .fat], [.fat, .protein, .carbs],
                                        [.carbs, .fat, .protein], [.protein, .carbs, .fat]]
        for (generation, pigments) in expected.enumerated() {
            XCTAssertEqual(BakerMacroSquare.canonical(generation: generation).seatPigments(), pigments, "generation \(generation)")
        }
        XCTAssertEqual(BakerMacroSquare.canonical.seatPigments(), expected[0])
    }

    func testLicenceTextJoinsHardWrappedParagraphs() {
        let text = "Copyright 2020 Someone\n\nThis Font Software is licensed\nunder the OFL. \n\n-----\nSIL OPEN FONT LICENSE\n-----\n\nPREAMBLE\nThe goals are\nto share.\n\nDISCLAIMER\nTHE FONT SOFTWARE IS\nPROVIDED AS IS."
        XCTAssertEqual(BakerLicenceText.unwrapped(text), "Copyright 2020 Someone\n\nThis Font Software is licensed under the OFL.\n\nSIL OPEN FONT LICENSE\n\nPREAMBLE\nThe goals are to share.\n\nDISCLAIMER\nTHE FONT SOFTWARE IS PROVIDED AS IS.")
    }

    func testAppFontManifestResolvesBothFamiliesAndAxes() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        let app = root.appendingPathComponent("app/App")
        let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: app.appendingPathComponent("Info.plist")), format: nil) as? [String: Any]
        let paths = try XCTUnwrap(plist?["UIAppFonts"] as? [String])
        XCTAssertEqual(paths.count, 4)
        for path in paths {
            let url = app.appendingPathComponent("Resources").appendingPathComponent(path)
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), path)
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
        for (token, name) in [(BakerType.hero, "Instrument Serif"), (BakerType.displayItalic, "Instrument Serif"),
                              (BakerType.body, "Newsreader"), (BakerType.metadataItalic, "Newsreader")] {
            XCTAssertEqual(CTFontCopyFamilyName(token.resolvedFont(at: 17, preference: .book)) as String, name)
            XCTAssertEqual(CTFontGetSymbolicTraits(token.resolvedFont(at: 17, preference: .book)).contains(.traitItalic), token.italic)
        }
        let editorialHero = BakerType.hero.resolvedFont(at: 17)
        XCTAssertEqual(CTFontCopyFamilyName(editorialHero) as String, "Instrument Serif")
        let system = BakerType.body.resolvedFont(at: 17, preference: .system)
        let rounded = BakerType.body.resolvedFont(at: 17, preference: .rounded)
        XCTAssertEqual(CTFontCopyPostScriptName(BakerType.body.resolvedFont(at: 17)) as String,
                       CTFontCopyPostScriptName(system) as String)
        XCTAssertNotEqual(CTFontCopyPostScriptName(rounded) as String, CTFontCopyPostScriptName(system) as String)
        for preference in [FontPreference.editorial, .system, .rounded] {
            XCTAssertFalse(CTFontGetSymbolicTraits(BakerType.metadataItalic.resolvedFont(at: 17, preference: preference)).contains(.traitItalic))
        }
        for weight in [400.0, 500.0] {
            for size in [9.0, 13, 17, 36] {
                let font = BakerType.body.weight(weight).resolvedFont(at: size, preference: .book)
                let axes = try XCTUnwrap(CTFontCopyVariation(font) as? [NSNumber: NSNumber])
                let definitions = try XCTUnwrap(CTFontCopyVariationAxes(font) as? [[CFString: Any]])
                let weightAxis = try XCTUnwrap(definitions.first { $0[kCTFontVariationAxisIdentifierKey] as? Int == 0x77676874 })
                let defaultWeight = try XCTUnwrap(weightAxis[kCTFontVariationAxisDefaultValueKey] as? Double)
                XCTAssertEqual(axes[0x77676874]?.doubleValue ?? defaultWeight, weight, CTFontCopyPostScriptName(font) as String)
                XCTAssertEqual(axes[0x6F70737A]?.doubleValue, size)
            }
        }
    }
}
