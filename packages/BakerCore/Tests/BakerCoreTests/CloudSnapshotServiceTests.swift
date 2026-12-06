import Foundation
import XCTest
import BakerLedger
@testable import BakerCore

final class CloudSnapshotServiceTests: XCTestCase {
    private var directory: URL!
    private var root: URL { directory.appendingPathComponent("cloud/Backups", isDirectory: true) }
    private var cloud: URL { root.appendingPathComponent("iPhone 1A2B", isDirectory: true) }
    private let start = BakerTimestamp.date(from: "2026-10-10T09:30:00.000Z")!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("baker-cloud-snapshot-tests/\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func service(ledger: LocalLedger, clock: Clock, folder: URL?, device: String = "iPhone 1A2B") -> CloudSnapshotService {
        CloudSnapshotService(
            backups: LocalLedgerBackupService(ledger: ledger, exportDirectory: directory.appendingPathComponent("exports"),
                                              now: { clock.now }),
            device: device, root: { folder }, now: { clock.now })
    }

    private func names() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: cloud.path).sorted()
    }

    func testWritesOneCopyPerDayKeepsAWeekAndRestores() async throws {
        let ledger = LocalLedger(directory: directory.appendingPathComponent("device"))
        let clock = Clock(start)
        _ = try await LocalLedgerMealService(ledger: ledger, now: { clock.now }).addMeal(
            NewMeal(dailyLogId: LedgerDay.string(for: start), mealType: .lunch, name: "Soup",
                    totals: NutritionTotals(calories: 200, protein: 10, carbs: 20, fat: 5),
                    portionDescription: "1 bowl", source: .manual))
        let snapshots = service(ledger: ledger, clock: clock, folder: root)

        let first = try await snapshots.snapshot(settings: AppSettings(iCloudSnapshots: true))
        XCTAssertEqual(first, .written(start))
        XCTAssertEqual(try names(), ["baker \(LedgerDay.string(for: start)).bakerbackup"])
        let latest = await snapshots.latest()
        XCTAssertNotNil(latest)

        // Leaving the app again within the hour does not write; forcing replaces today's copy.
        clock.now = start.addingTimeInterval(10 * 60)
        let skipped = try await snapshots.snapshot(settings: nil)
        XCTAssertEqual(skipped, .notDue)
        let forced = try await snapshots.snapshot(settings: nil, force: true)
        XCTAssertEqual(forced, .written(clock.now))
        XCTAssertEqual(try names().count, 1)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: directory.appendingPathComponent("exports").path).isEmpty)

        for day in 1...9 {
            clock.now = start.addingTimeInterval(TimeInterval(day) * 86_400)
            _ = try await snapshots.snapshot(settings: nil)
        }
        let kept = try names()
        XCTAssertEqual(kept.count, CloudSnapshotService.keep)
        let savedDays = await snapshots.savedDays()
        XCTAssertEqual(savedDays, Set((3...9).map { LedgerDay.string(for: start.addingTimeInterval(TimeInterval($0) * 86400)) }))
        XCTAssertEqual(kept.last, "baker \(LedgerDay.string(for: clock.now)).bakerbackup")

        let otherDevice = LocalLedger(directory: directory.appendingPathComponent("other-device"))
        let summary = try await LocalLedgerBackupService(ledger: otherDevice)
            .importBackup(from: cloud.appendingPathComponent(kept.last!))
        XCTAssertEqual(summary.mealsAdded, 1)
    }

    func testDevicesOnOneAppleAccountKeepTheirOwnCopies() async throws {
        let clock = Clock(start)
        let phone = service(ledger: LocalLedger(directory: directory.appendingPathComponent("phone")), clock: clock, folder: root)
        let pad = service(ledger: LocalLedger(directory: directory.appendingPathComponent("pad")), clock: clock,
                          folder: root, device: "iPad 9C3D")

        for day in 0...8 {
            clock.now = start.addingTimeInterval(TimeInterval(day) * 86_400)
            let phoneCopy = try await phone.snapshot(settings: nil)
            XCTAssertEqual(phoneCopy, .written(clock.now))
            // The phone's fresh copy does not make the iPad's copy look recent.
            let padCopy = try await pad.snapshot(settings: nil)
            XCTAssertEqual(padCopy, .written(clock.now))
        }
        let devices = try FileManager.default.contentsOfDirectory(atPath: root.path).sorted()
        XCTAssertEqual(devices, ["iPad 9C3D", "iPhone 1A2B"])
        for device in devices {
            let copies = try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent(device).path)
            XCTAssertEqual(copies.count, CloudSnapshotService.keep, device)
        }
    }

    func testCopiesFromBeforeTheRenameCountTowardTheWeek() async throws {
        let clock = Clock(start)
        let snapshots = service(ledger: LocalLedger(directory: directory.appendingPathComponent("device")), clock: clock, folder: root)
        try FileManager.default.createDirectory(at: cloud, withIntermediateDirectories: true)
        func legacyName(_ daysAgo: Int) -> String {
            "Sorati \(LedgerDay.string(for: start.addingTimeInterval(TimeInterval(-daysAgo) * 86_400))).bakerbackup"
        }
        // Six earlier days, plus a copy from earlier today, all written under the old name.
        for daysAgo in 0...6 {
            let url = cloud.appendingPathComponent(legacyName(daysAgo))
            try Data().write(to: url)
            let written = start.addingTimeInterval(TimeInterval(-daysAgo) * 86_400 - 2 * 60 * 60)
            try FileManager.default.setAttributes([.modificationDate: written], ofItemAtPath: url.path)
        }

        let outcome = try await snapshots.snapshot(settings: nil)
        XCTAssertEqual(outcome, .written(start))
        var kept = Set(try names())
        XCTAssertEqual(kept.count, CloudSnapshotService.keep)
        XCTAssertTrue(kept.contains("baker \(LedgerDay.string(for: start)).bakerbackup"))
        XCTAssertFalse(kept.contains(legacyName(0)), "today's new copy replaces today's old-name copy")
        XCTAssertTrue(kept.contains(legacyName(6)))

        clock.now = start.addingTimeInterval(86_400)
        _ = try await snapshots.snapshot(settings: nil)
        kept = Set(try names())
        XCTAssertEqual(kept.count, CloudSnapshotService.keep)
        XCTAssertFalse(kept.contains(legacyName(6)), "the oldest old-name copy is pruned")
        XCTAssertTrue(kept.contains(legacyName(5)))
    }

    func testReportsUnavailableWithoutICloud() async throws {
        let snapshots = service(ledger: LocalLedger(directory: directory), clock: Clock(start), folder: nil)
        let outcome = try await snapshots.snapshot(settings: nil, force: true)
        XCTAssertEqual(outcome, .unavailable)
        let available = await snapshots.isAvailable()
        XCTAssertFalse(available)
    }

    func testSettingIsOffUntilChosenAndSurvivesEncoding() throws {
        XCTAssertFalse(AppSettings().iCloudSnapshots)
        let older = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"theme":"dark"}"#.utf8))
        XCTAssertFalse(older.iCloudSnapshots)
        let on = AppSettings(iCloudSnapshots: true)
        XCTAssertEqual(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(on)), on)
    }
}

private final class Clock: @unchecked Sendable {
    var now: Date
    init(_ now: Date) { self.now = now }
}

final class DailyCopyResultTests: XCTestCase {
    private func service(folder: URL?, directory: URL, throwingExport: Bool = false) -> CloudSnapshotService {
        let ledger = LocalLedger(directory: directory.appendingPathComponent("device"))
        let exports = throwingExport
            ? directory.appendingPathComponent("not-a-folder")  // a file sits here, so the export can't write
            : directory.appendingPathComponent("exports")
        return CloudSnapshotService(backups: LocalLedgerBackupService(ledger: ledger, exportDirectory: exports),
                                    device: "iPhone", root: { folder })
    }

    func testTurningOnWithoutICloudTurnsTheSwitchBackOffWithOneNote() async {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("daily-copy-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let result = await DailyCopyResult.turnOn(service(folder: nil, directory: directory), settings: AppSettings(iCloudSnapshots: true))
        XCTAssertEqual(result, .unavailable)
        XCTAssertFalse(result.keepsCopiesOn)
        XCTAssertEqual(result.noteKey, "settings.iCloudUnavailable")
    }

    func testTurningOnWithICloudWritesTodaysCopyAndStaysOn() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("daily-copy-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let cloud = directory.appendingPathComponent("cloud", isDirectory: true)
        let snapshots = service(folder: cloud, directory: directory)
        let result = await DailyCopyResult.turnOn(snapshots, settings: AppSettings(iCloudSnapshots: true))
        XCTAssertEqual(result, .on)
        XCTAssertTrue(result.keepsCopiesOn)
        XCTAssertNil(result.noteKey)
        let latest = await snapshots.latest()
        XCTAssertNotNil(latest)
    }

    func testAFailedCopyKeepsCopiesOnAndSaysItFailed() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("daily-copy-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("file".utf8).write(to: directory.appendingPathComponent("not-a-folder"))
        let result = await DailyCopyResult.turnOn(service(folder: directory.appendingPathComponent("cloud"), directory: directory, throwingExport: true),
                                                  settings: nil)
        XCTAssertEqual(result, .failed)
        XCTAssertTrue(result.keepsCopiesOn)
        XCTAssertEqual(result.noteKey, "settings.iCloudCopyFailed")
    }

    func testWritingAfterICloudDriveGoesAwayTurnsCopiesBackOff() async {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("daily-copy-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let result = await DailyCopyResult.write(service(folder: nil, directory: directory), settings: AppSettings(iCloudSnapshots: true))
        XCTAssertEqual(result, .unavailable)
        XCTAssertFalse(result.keepsCopiesOn)
    }
}
