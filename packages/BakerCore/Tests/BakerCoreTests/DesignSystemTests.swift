import SwiftUI
import XCTest
@testable import BakerCore

final class DesignSystemTests: XCTestCase {
    func testTickClassesRespectOddMajorIntervals() {
        XCTAssertEqual(BakerGeometry.tick(10, major: 10), .major)
        XCTAssertEqual(BakerGeometry.tick(5, major: 10), .mid)
        for index in 1...4 { XCTAssertEqual(BakerGeometry.tick(index, major: 5), .minor) }
        XCTAssertEqual(BakerGeometry.tick(1, major: 2), .mid)
        XCTAssertEqual(BakerGeometry.tick(0, major: 10), .major)
        XCTAssertEqual(BakerGeometry.tick(3, major: 10), .minor)
        XCTAssertEqual(BakerGeometry.tick(15, major: 10), .mid)
        XCTAssertEqual(BakerGeometry.tick(10, major: 5), .major)
        XCTAssertEqual(BakerGeometry.tick(7, major: 5), .minor)
        XCTAssertEqual(BakerGeometry.tick(4, major: 2), .major)
        XCTAssertEqual(BakerGeometry.tick(3, major: 2), .mid)
    }

    func testPageAndGroupedSurfacesUseOnePaletteInBothThemes() {
        for appearance in [BakerAppearance.light, .dark] {
            let palette = BakerColors.palette(for: appearance)
            XCTAssertEqual(BakerSemanticColor.page.surfaceToken(for: appearance), palette.background)
            XCTAssertEqual(BakerSemanticColor.groupedPage.surfaceToken(for: appearance), palette.background)
            XCTAssertEqual(BakerSemanticColor.secondaryGroupedPage.surfaceToken(for: appearance), palette.surfaceElevated)
            XCTAssertEqual(BakerSemanticColor.tertiaryGroupedPage.surfaceToken(for: appearance), palette.surface)
            XCTAssertNil(BakerSemanticColor.primaryLabel.surfaceToken(for: appearance))
        }
    }

    func testConfidenceUsesCoarseLabelsAtBoundaryValues() {
        XCTAssertEqual(ScanConfidenceLevel(confidence: 0.649), .low)
        XCTAssertEqual(ScanConfidenceLevel(confidence: 0.65), .medium)
        XCTAssertEqual(ScanConfidenceLevel(confidence: 0.849), .medium)
        XCTAssertEqual(ScanConfidenceLevel(confidence: 0.85), .high)
        XCTAssertEqual(ScanConfidenceLevel(confidence: 1).localizationKey, "scan.confidenceHigh")
    }

    func testRulerClampsAndRoundsFromLowerBound() {
        let select = { BakerGeometry.select($0, range: 10...50, step: 5, major: 4) }
        XCTAssertEqual(select(19).value, 20)
        XCTAssertFalse(select(19).round)
        XCTAssertTrue(select(31).round)
        XCTAssertEqual(select(-200).value, 10)
        XCTAssertEqual(select(99).value, 50)
    }

    func testSubgramRulerSnapsToFractionalSteps() {
        let selection = BakerGeometry.select(2.26, range: 0...10, step: 0.5, major: 2)
        XCTAssertEqual(selection.value, 2.5)
        XCTAssertFalse(selection.round)
    }

    func testDisplayTokensAndTextSizes() {
        XCTAssertEqual(BakerColors.light.paper.hex, "#F5F5F4")
        XCTAssertEqual(BakerColors.light.surfaceCard.hex, "#FFFFFF")
        XCTAssertEqual(BakerColors.dark.paper.hex, "#000000")
        XCTAssertEqual(BakerColors.dark.surfaceCard.hex, "#111112")
        XCTAssertEqual(BakerColors.light.ink3.hex, "#646469")
        XCTAssertEqual(BakerColors.dark.ink3.hex, "#86868B")
        XCTAssertEqual(BakerSpacing.screen, 16)
        XCTAssertEqual(BakerType.metadata.size, 13.5)
        XCTAssertEqual(BakerType.pill.size, 16)
        XCTAssertEqual(TextSizePreference.allCases.map(\.dynamicTypeSize), [nil, .small, .large, .xLarge, .xxLarge])
    }

    func testPaletteContrast() {
        let light = BakerColors.light
        for background in [light.paper2, light.segmentTrack] {
            XCTAssertGreaterThanOrEqual(contrastRatio(foreground: light.ink3.hex, background: background.hex), 4.60)
        }
        for palette in [BakerColors.light, BakerColors.dark] {
            // Paper text on the ink pill, toast and solid circle.
            XCTAssertGreaterThanOrEqual(contrastRatio(foreground: palette.paper.hex, background: palette.ink.hex), 4.60)
            XCTAssertGreaterThanOrEqual(contrastRatio(foreground: palette.onAccent.hex, background: palette.accent.hex), 4.50)
            for background in [palette.paper2, palette.segmentThumb, palette.segmentTrack] {
                for text in [palette.ink, palette.ink2] {
                    XCTAssertGreaterThanOrEqual(contrastRatio(foreground: text.hex, background: background.hex), 4.60)
                }
            }
            for background in [palette.background, palette.surfaceElevated, palette.surface] {
                for text in [palette.textPrimary, palette.textSecondary, palette.textTertiary] {
                    XCTAssertGreaterThanOrEqual(contrastRatio(foreground: text.hex, background: background.hex), 4.60)
                }
                for mark in [palette.accent, palette.macroProtein, palette.macroCarbs, palette.macroFat] {
                    XCTAssertGreaterThanOrEqual(contrastRatio(foreground: mark.hex, background: background.hex), 3)
                }
            }
        }
    }

    func testReducedMotionResolution() {
        let opacity = String(describing: AnyTransition.opacity)
        let slide = String(describing: AnyTransition.slide)
        XCTAssertNotEqual(opacity, slide)
        XCTAssertEqual(String(describing: BakerMotion.resolvedTransition(.slide, reduceMotion: true)), opacity)
        XCTAssertEqual(String(describing: BakerMotion.resolvedTransition(.slide, reduceMotion: false)), slide)
        XCTAssertEqual(BakerMotion.resolved(BakerMotion.navigation, reduceMotion: true), BakerMotion.reducedFade)
        XCTAssertEqual(BakerMotion.resolved(BakerMotion.snap, reduceMotion: false), BakerMotion.snap)
    }

    func testRulerNumeralsSitOnTheirBaseline() {
        XCTAssertEqual(BakerGeometry.textTop(baseline: 58, ascender: 11.5), 46.5, accuracy: 0.0001)
        XCTAssertGreaterThan(BakerScale.numeralTop, 58 - 13)
        XCTAssertLessThan(BakerScale.numeralTop, 58 - 10)
    }

    private func contrastRatio(foreground: String, background: String) -> Double {
        let rgb = rgbComponents(String(foreground.prefix(7)))
        let bg = rgbComponents(background)
        let alpha = foreground.count == 9 ? Double(Int(foreground.suffix(2), radix: 16)!) / 255 : 1
        func blend(_ f: Double, _ b: Double) -> Double { linearized(f * alpha + b * (1 - alpha)) }
        let luminance = 0.2126 * blend(rgb.red, bg.red) + 0.7152 * blend(rgb.green, bg.green) + 0.0722 * blend(rgb.blue, bg.blue)
        let lighter = max(luminance, relativeLuminance(background))
        let darker = min(luminance, relativeLuminance(background))
        return (lighter + 0.05) / (darker + 0.05)
    }

    private func relativeLuminance(_ hex: String) -> Double {
        let rgb = rgbComponents(hex)
        return 0.2126 * linearized(rgb.red) + 0.7152 * linearized(rgb.green) + 0.0722 * linearized(rgb.blue)
    }

    private func rgbComponents(_ hex: String) -> (red: Double, green: Double, blue: Double) {
        let trimmed = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        XCTAssertEqual(trimmed.count, 6)

        let scanner = Scanner(string: trimmed)
        var value: UInt64 = 0
        scanner.scanHexInt64(&value)

        return (
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }

    private func linearized(_ component: Double) -> Double {
        component <= 0.03928
            ? component / 12.92
            : pow((component + 0.055) / 1.055, 2.4)
    }
}
