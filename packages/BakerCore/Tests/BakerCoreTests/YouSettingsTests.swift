import Foundation
import XCTest
import BakerLedger
@testable import BakerCore

final class YouSettingsTests: XCTestCase {
    private let l10n = BakerLocalization()

    private func input(_ gender: Gender = .male, born: Int = 1990, height: Double = 170, weight: Double = 70,
                       activity: ActivityLevel = .sedentary, goal: Goal = .lose) -> CalorieInput {
        CalorieInput(gender: gender, birthYear: born, heightCm: height, weightKg: weight, activityLevel: activity, goal: goal)
    }

    // MARK: Target breakdown

    func testBreakdownMatchesCalculatorForEveryChoice() {
        for activity in ActivityLevel.allCases {
            for goal in Goal.allCases {
                let value = input(activity: activity, goal: goal)
                let breakdown = TargetBreakdown(input: value, currentYear: 2026, customTarget: nil)
                XCTAssertEqual(breakdown.target, NutritionGoalCalculator.calculate(input: value, currentYear: 2026).calorieGoal)
                let blocks = breakdown.blocks(l10n: l10n)
                XCTAssertEqual(blocks.map(\.row), goal == .maintain ? [.rest, .act, .tgt] : [.rest, .act, .goal, .tgt])
                XCTAssertEqual(breakdown.chips().count, goal == .maintain ? 2 : 3)
                for bar in blocks.flatMap(\.bars) {
                    XCTAssertGreaterThanOrEqual(bar.start, 0)
                    XCTAssertLessThanOrEqual(bar.start + bar.width, 1.0001)
                }
            }
        }
    }

    func testBreakdownLabelsAndChipsReadTheEquation() {
        let breakdown = TargetBreakdown(input: input(), currentYear: 2026, customTarget: nil)
        let rest = NutritionFormatter().integer(breakdown.terms.roundedResting)
        XCTAssertEqual(breakdown.chips(), [.rest(rest), .activity("1.2"), .goal(sign: "\u{2212}", amount: "500")])
        let blocks = breakdown.blocks(l10n: l10n)
        XCTAssertEqual(blocks[0].accessibilityLabel, "At rest, \(rest) calories")
        XCTAssertEqual(blocks[1].value, "×1.2")
        XCTAssertEqual(blocks[2].accessibilityLabel, "Minus 500 for your goal")
        XCTAssertEqual(blocks[3].accessibilityLabel, "Target 1,405")
        XCTAssertEqual(breakdown.equationAccessibility(l10n: l10n), "\(rest) at rest, times 1.2, \u{2212}500 for your goal")
        XCTAssertEqual(TargetBreakdown.multiplier(1.375), "1.375")
        XCTAssertEqual(TargetBreakdown.multiplier(1.55), "1.55")
    }

    func testFloorLiftIsDrawnOnlyWhenNothingReplacesIt() {
        let low = input(.female, born: 1940, height: 150, weight: 40)
        let floored = TargetBreakdown(input: low, currentYear: 2026, customTarget: nil)
        XCTAssertTrue(floored.showsFloorLift)
        XCTAssertEqual(floored.target, BakerNutritionConstants.minCalorieGoal)
        XCTAssertEqual(floored.blocks(l10n: l10n).last?.bars.map(\.style), [.tgt, .raise])
        XCTAssertEqual(floored.blocks(l10n: l10n).last?.accessibilityLabel, "Target 1,200, raised to the 1,200 floor")
        XCTAssertEqual(floored.chips().last, .floor("1,200"))

        let custom = TargetBreakdown(input: low, currentYear: 2026, customTarget: 1500)
        XCTAssertFalse(custom.showsFloorLift)
        XCTAssertTrue(custom.isCustom)
        XCTAssertEqual(custom.target, 1500)
        XCTAssertEqual(custom.blocks(l10n: l10n).last?.bars.map(\.style), [.tgt])
        XCTAssertTrue(custom.blocks(l10n: l10n).last?.accessibilityLabel.hasSuffix(", set by you") == true)
        XCTAssertTrue(custom.equationAccessibility(l10n: l10n).hasSuffix(", Set by you 1,500"))
    }

    // MARK: Weight

    private func entry(_ day: String, _ kg: Double) -> LedgerWeightEntry {
        LedgerWeightEntry(day: day, kg: kg, updatedAt: YouDates.date(day)!)
    }

    func testWeightCardDeltaRunsFromFirstWeighIn() {
        let card = WeightCard(entries: [entry("2026-11-20", 73.1), entry("2026-09-06", 77), entry("2026-11-28", 74.2)])
        XCTAssertEqual(card.latest?.kg, 74.2)
        XCTAssertEqual(card.direction, .down)
        XCTAssertEqual(card.delta(l10n: l10n), "−2.8 kg since 6 Sep")
        XCTAssertNil(WeightCard(entries: [entry("2026-11-28", 74.2)]).delta(l10n: l10n))
        XCTAssertNil(WeightCard(entries: []).latest)
        XCTAssertEqual(WeightDirection(0.04), .same)
        XCTAssertEqual(WeightDirection(0.06), .up)
    }

    func testWeightChartKeepsEveryWeighInInsideTheFrame() {
        let entries = [entry("2026-08-01", 80), entry("2026-10-01", 78.4), entry("2026-11-10", 77.9), entry("2026-11-28", 77.2), entry("2026-12-01", 70)]
        let three = WeightChartLayout(entries: entries, today: "2026-11-28", months: 3)
        XCTAssertEqual(three.points.map(\.day), ["2026-10-01", "2026-11-10", "2026-11-28"])
        XCTAssertEqual(three.points.map(\.x), three.points.map(\.x).sorted())
        for point in three.points {
            XCTAssertTrue((0...three.width).contains(point.x))
            XCTAssertTrue((0...three.baseline).contains(point.y))
        }
        XCTAssertFalse(three.ticks.isEmpty)
        XCTAssertEqual(three.accessibilityLabel(l10n: l10n), "Weight trend from 78.4 to 77.2 kilograms")
        let one = WeightChartLayout(entries: entries, today: "2026-11-28", months: 1)
        XCTAssertEqual(one.points.map(\.day), ["2026-11-10", "2026-11-28"])
        XCTAssertEqual(WeightChartLayout(entries: [], today: "2026-11-28", months: 1).accessibilityLabel(l10n: l10n), l10n.text("s10.noWeight"))
    }

    func testWeighInPreviewComparesWithThePreviousDay() {
        let entries = (20...27).map { entry("2026-11-\($0)", 75 - Double($0 - 20) * 0.1) } + [entry("2026-11-28", 60)]
        let preview = WeighInPreview(entries: entries, today: "2026-11-28", reading: 74.1)
        XCTAssertEqual(preview.past.count, 6)
        XCTAssertEqual(preview.previous?.day, "2026-11-27")
        XCTAssertEqual(preview.selected.label, "Today")
        XCTAssertEqual(preview.direction, .down)
        XCTAssertEqual(preview.delta(l10n: l10n), "−0.2 kg since 27 Nov")
        XCTAssertEqual(WeighInPreview(entries: entries, today: "2026-11-28", reading: 74.3).delta(l10n: l10n), "Same as 27 Nov")
        XCTAssertEqual(WeighInPreview(entries: entries, today: "2026-11-28", reading: 75).delta(l10n: l10n), "+0.7 kg since 27 Nov")
        XCTAssertNil(WeighInPreview(entries: [], today: "2026-11-28", reading: 74).delta(l10n: l10n))
    }

    // MARK: Training month

    func testTrainingMonthMarksTrainedUnderwayAndFutureDays() {
        let month = TrainingMonth(history: YouDevFixtures.october, today: "2026-10-14", timeZone: .gmt, l10n: l10n)
        XCTAssertEqual(month.name, "October")
        XCTAssertEqual(month.cells.count, 31)
        XCTAssertEqual(month.leadingBlanks, 3)
        XCTAssertEqual(month.sessions, YouDevFixtures.october.trainingCount(month: "2026-10", timeZone: .gmt))
        let state = Dictionary(uniqueKeysWithValues: month.cells.map { ($0.day, $0.state) })
        XCTAssertEqual(state["2026-10-12"], .trained)
        XCTAssertEqual(state["2026-10-14"], .underway)
        XCTAssertEqual(state["2026-10-15"], .future)
        XCTAssertEqual(month.cells.first { $0.day == "2026-10-12" }?.accessibilityLabel, "12 October, trained")
        XCTAssertEqual(month.cells.first { $0.day == "2026-10-14" }?.accessibilityLabel, "14 October, session under way")
    }

    // MARK: Settings

    func testSettingsSummaryPrintsRowValues() {
        let apple = SettingsSummary(provider: .apple, dailyCopies: true, version: "1.0 (1)", l10n: l10n)
        XCTAssertEqual([apple.provider, apple.backups, SettingsSummary.diagnostics(0, l10n: l10n)], ["Apple Intelligence", "Daily", "None"])
        let gpt = SettingsSummary(provider: .cloud, dailyCopies: false, version: "1.0 (1)", l10n: l10n)
        XCTAssertEqual([gpt.provider, gpt.backups, SettingsSummary.diagnostics(1, l10n: l10n)], [l10n.text("settings.cloud"), "Off", "1 event"])
        XCTAssertEqual(SettingsSummary.diagnostics(1200, l10n: l10n), "1,200 events")
    }

    func testBackupWeekCountsTheLastSevenDays() {
        let week = BackupWeek(savedDays: ["2026-11-20", "2026-11-23", "2026-11-28", "2026-11-29"], today: "2026-11-29", locale: Locale(identifier: "en_US"))
        XCTAssertEqual(week.days.map(\.day).first, "2026-11-23")
        XCTAssertEqual(week.days.map(\.initial), ["M", "T", "W", "T", "F", "S", "S"])
        let german = BackupWeek(savedDays: [], today: "2026-11-29", locale: Locale(identifier: "de_DE"))
        XCTAssertEqual(german.days.map(\.initial), ["M", "D", "M", "D", "F", "S", "S"])
        XCTAssertEqual(week.savedCount, 3)
        XCTAssertEqual(week.days.filter(\.newest).map(\.day), ["2026-11-29"])
        XCTAssertEqual(week.accessibilityLabel(l10n: l10n), "3 daily copies kept")
        XCTAssertEqual(BackupWeek(savedDays: ["2026-11-25"], today: "2026-11-29").accessibilityLabel(l10n: l10n), "One daily copy kept")
        XCTAssertEqual(BackupWeek(savedDays: [], today: "2026-11-29").accessibilityLabel(l10n: l10n), "No daily copies")
    }

    func testLastCopyNamesTodayYesterdayOrTheDate() {
        let now = YouDates.date("2026-11-29")!.addingTimeInterval(12 * 3600)
        func at(_ day: String, _ hour: Double) -> Date { YouDates.date(day)!.addingTimeInterval(hour * 3600) }
        XCTAssertEqual(BackupWeek.lastCopy(at("2026-11-29", 4.2), now: now, timeZone: .gmt, l10n: l10n), "today 04:12")
        XCTAssertEqual(BackupWeek.lastCopy(at("2026-11-28", 23.5), now: now, timeZone: .gmt, l10n: l10n), "yesterday 23:30")
        XCTAssertEqual(BackupWeek.lastCopy(at("2026-11-27", 4.2), now: now, timeZone: .gmt, l10n: l10n), "27 Nov 04:12")
    }

    func testBackupCardCountsReadAsOneSentence() {
        let colophon = SettingsColophon(foodCount: 11800, foodNames: "", meals: 412, sessions: 38, photos: 96, estimatedBytes: 3_100_000)
        XCTAssertEqual(colophon.backupAccessibilityLabel(l10n: l10n), "412 meals, 38 workouts, 96 photos, ≈ \(colophon.formattedSize)")
    }
}
