import Foundation
import XCTest
import BakerLedger
import BakerNutrition
@testable import BakerCore

final class LocalLedgerServicesTests: XCTestCase {
    private var directory: URL!
    private let today = BakerTimestamp.date(from: "2026-10-10T09:30:00.000Z")!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("baker-local-ledger-tests/\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func services(ids: [String] = []) -> (LocalLedger, LocalLedgerProfileService, LocalLedgerDailyLogService, LocalLedgerMealService) {
        let ledger = LocalLedger(directory: directory)
        let now = today
        let queue = IDQueue(ids)
        return (
            ledger,
            LocalLedgerProfileService(ledger: ledger, now: { now }),
            LocalLedgerDailyLogService(ledger: ledger, now: { now }),
            LocalLedgerMealService(ledger: ledger, now: { now }, makeID: { queue.next() })
        )
    }

    private var day: String { LedgerDay.string(for: today) }

    private func profile() -> Profile {
        Profile(id: "ignored", name: "Sara", gender: .female, birthYear: 1994, heightCm: 163, weightKg: 61,
                activityLevel: .moderate, goal: .maintain, calorieGoal: 1900, proteinGoal: 110, carbsGoal: 210,
                fatGoal: 63, onboardingComplete: true, theme: .dark)
    }

    private func manualMeal(id: String? = nil, calories: Double = 320) -> NewMeal {
        NewMeal(dailyLogId: day, mealType: .breakfast, name: "Oats",
                totals: NutritionTotals(calories: calories, protein: 12, carbs: 50, fat: 7),
                portionDescription: "1 bowl", source: .manual, id: id, createdAt: "2026-10-10T07:15:00.000Z")
    }

    func testCalendarMarksZeroCalorieMealAndClearsAfterDeletion() async throws {
        let (_, _, logs, meals) = services(ids: ["zero-meal"])
        let saved = try await meals.addMeal(manualMeal(calories: 0))
        let logged = try await logs.fetchDay(date: day)
        XCTAssertEqual(logged.mealCount, 1)
        XCTAssertTrue(TodaySurfaceComposer.loggedDates([logged]).contains(day))
        try await meals.deleteMeal(id: saved.id)
        let empty = try await logs.fetchDay(date: day)
        XCTAssertEqual(empty.mealCount, 0)
        XCTAssertFalse(TodaySurfaceComposer.loggedDates([empty]).contains(day))
    }

    /// A day opened from the Calendar further back than the recent window still shows its meals.
    func testLivePayloadLoadsAnOpenedDayOutsideTheRecentWindow() async throws {
        let (_, _, logs, meals) = services()
        let recent = (1...8).map { LedgerDay.string(for: today.addingTimeInterval(Double(-$0) * 86_400)) }
        let old = LedgerDay.string(for: today.addingTimeInterval(-12 * 86_400))
        for (index, key) in (recent + [old]).enumerated() {
            _ = try await meals.addMeal(NewMeal(dailyLogId: key, mealType: .lunch, name: "Meal \(index)",
                totals: NutritionTotals(calories: 400, protein: 20, carbs: 40, fat: 10),
                portionDescription: "1 plate", source: .manual, id: "meal-\(index)", createdAt: nil))
        }
        let window = try await LiveTodayPayload.fetch(profile: profile(), dailyLogService: logs, mealService: meals, recentDayCount: 7)
        XCTAssertFalse(window.recentLogs.contains { $0.date == old }, "12 days back is past the recent window")

        let opened = try await LiveTodayPayload.fetch(profile: profile(), dailyLogService: logs, mealService: meals,
                                                      recentDayCount: 7, openedDays: [old, day])
        let log = try XCTUnwrap(opened.recentLogs.first { $0.date == old })
        XCTAssertEqual(opened.recentMealsByLogId[log.id]?.map(\.name), ["Meal 8"])
        XCTAssertEqual(opened.recentLogs.filter { $0.date == day }.count, 1, "today is not loaded twice")
        let seed = LiveTodaySeedBuilder.seed(from: opened)
        let snapshot = TodaySurfaceComposer.snapshot(seed: seed, selectedDateString: old, locallySavedMeals: [], deletedEntryIDs: [])
        XCTAssertEqual(snapshot.meals.map(\.name), ["Meal 8"])
        XCTAssertEqual(snapshot.summary.consumedCalories, 400)
    }

    /// The path TodayViewModel.open(day:) takes: the opened-days record decides whether to re-read,
    /// and the re-read seed shows the old day's meals.
    func testOpeningAnOldDayRereadsAndItsMealsReachTheSeed() async throws {
        let (_, _, logs, meals) = services()
        let recent = (1...8).map { LedgerDay.string(for: today.addingTimeInterval(Double(-$0) * 86_400)) }
        let old = LedgerDay.string(for: today.addingTimeInterval(-12 * 86_400))
        for (index, key) in (recent + [old]).enumerated() {
            _ = try await meals.addMeal(NewMeal(dailyLogId: key, mealType: .lunch, name: "Meal \(index)",
                totals: NutritionTotals(calories: 400, protein: 20, carbs: 40, fat: 10),
                portionDescription: "1 plate", source: .manual, id: "meal-\(index)", createdAt: nil))
        }
        var opened = LiveTodayOpenedDays()
        let first = LiveTodaySeedBuilder.seed(from: try await LiveTodayPayload.fetch(
            profile: profile(), dailyLogService: logs, mealService: meals, recentDayCount: 7, openedDays: opened.days))
        XCTAssertFalse(opened.open(recent[0], loaded: first), "a day in the window needs no re-read")
        XCTAssertTrue(opened.open(old, loaded: first), "a day past the window needs a re-read")
        XCTAssertFalse(opened.open(old, loaded: first), "opening it again does not re-read")

        let seed = LiveTodaySeedBuilder.seed(from: try await LiveTodayPayload.fetch(
            profile: profile(), dailyLogService: logs, mealService: meals, recentDayCount: 7, openedDays: opened.days))
        let snapshot = TodaySurfaceComposer.snapshot(seed: seed, selectedDateString: old, locallySavedMeals: [], deletedEntryIDs: [])
        XCTAssertEqual(snapshot.meals.map(\.name), ["Meal 8"])
        XCTAssertEqual(snapshot.summary.consumedCalories, 400)
        // Every later refresh keeps it: the record carries both days it has seen.
        XCTAssertEqual(opened.days, [recent[0], old])
    }

    func testSessionRoutesToOnboardingUntilAProfileIsSaved() async throws {
        let (_, profiles, _, _) = services()
        let loader = profiles

        let first = try await loader.storedProfile()
        XCTAssertNil(first)

        let saved = try await profiles.saveProfile(profile())
        XCTAssertEqual(saved.id, LocalLedger.userId)
        XCTAssertEqual(saved.theme, .dark)

        // A fresh launch reads the same diary back.
        let (_, reopenedProfiles, _, _) = services()
        let resumed = try await reopenedProfiles.storedProfile()
        XCTAssertEqual(resumed, saved)
    }

    func testManualMealsRoundTripThroughDaysAndSurviveRelaunch() async throws {
        let (_, _, logs, meals) = services(ids: ["meal-a"])
        let empty = try await logs.fetchToday()
        XCTAssertEqual(empty.id, day)
        XCTAssertEqual(empty.totals, NutritionTotals(calories: 0, protein: 0, carbs: 0, fat: 0))

        let added = try await meals.addMeal(manualMeal())
        XCTAssertEqual(added.id, "meal-a")
        XCTAssertEqual(added.source, .manual)
        XCTAssertEqual(added.createdAt, "2026-10-10T07:15:00.000Z")

        let (_, _, reopenedLogs, reopenedMeals) = services()
        let todayLog = try await reopenedLogs.fetchToday()
        XCTAssertEqual(todayLog.totals.calories, 320)
        XCTAssertEqual(todayLog.scanCount, 0)
        let todayMeals = try await reopenedMeals.fetchMeals(dailyLogId: todayLog.id)
        XCTAssertEqual(todayMeals, [added])
    }

    func testRenamePreservesLargeDiaryAndExistingTargetsAcrossRelaunch() async throws {
        let history = (0..<1_000).map { scannedMeal(id: "history-\($0)") }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let initial = LedgerDocument(meals: history, preferences: ["unrelated": "retained"])
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(initial).write(to: directory.appendingPathComponent("ledger.json"))
        let (ledger, profiles, _, _) = services()
        var updated = profile()
        updated.name = "Renamed"
        _ = try await ledger.open()
        let started = ContinuousClock.now
        let saved = try await profiles.saveProfile(updated)
        print("Profile save with 1,000 meals: \(started.duration(to: .now))")

        let (reopened, reopenedProfiles, _, _) = services()
        let loaded = try await reopenedProfiles.fetchProfile()
        XCTAssertEqual(loaded, saved)
        XCTAssertEqual(loaded.name, "Renamed")
        XCTAssertEqual(loaded.calorieGoal, updated.calorieGoal)
        let document = try await reopened.open().snapshot()
        XCTAssertEqual(document.meals, history)
        XCTAssertEqual(document.preferences["unrelated"], "retained")
    }

    func testRetriedSaveIsIdempotentButConflictingValuesAreRejected() async throws {
        let (_, _, _, meals) = services()
        let first = try await meals.addMeal(manualMeal(id: "client-id"))
        let retried = try await meals.addMeal(manualMeal(id: "client-id"))
        XCTAssertEqual(retried, first)
        do {
            _ = try await meals.addMeal(manualMeal(id: "client-id", calories: 999))
            XCTFail("a different meal replaced the saved one")
        } catch {
            XCTAssertEqual(error as? LocalLedgerError, .mealConflict("client-id"))
        }
    }

    func testEditAndDeleteManualMeals() async throws {
        let (_, _, logs, meals) = services(ids: ["meal-a"])
        var meal = try await meals.addMeal(manualMeal())
        meal.name = "Overnight oats"
        meal.totals.calories = 350
        let edited = try await meals.updateMeal(meal)
        XCTAssertEqual(edited.name, "Overnight oats")
        let editedLog = try await logs.fetchToday()
        XCTAssertEqual(editedLog.totals.calories, 350)

        try await meals.deleteMeal(id: "meal-a")
        let remaining = try await meals.fetchMeals(dailyLogId: day)
        XCTAssertEqual(remaining, [])
        do {
            _ = try await meals.updateMeal(meal)
            XCTFail("edited a deleted meal")
        } catch {
            XCTAssertEqual(error as? LedgerError, .mealNotFound("meal-a"))
        }
    }

    func testScannedMealsChangeOnlyThroughGramsCorrections() async throws {
        let (ledger, _, logs, meals) = services()
        let store = try await ledger.open()
        try await store.save(scannedMeal())

        let listed = try await meals.fetchMeals(dailyLogId: day)
        var scanned = try XCTUnwrap(listed.first)
        XCTAssertEqual(scanned.source, .ai)
        scanned.totals.calories = 1
        do {
            _ = try await meals.updateMeal(scanned)
            XCTFail("a scanned meal's nutrition was edited directly")
        } catch {
            XCTAssertEqual(error as? LocalLedgerError, .scannedMealNotEditable("scan-1"))
        }

        let found = await store.meal(id: "scan-1")
        let stored = try XCTUnwrap(found)
        let items = SavedMealContents(meal: stored).items
        XCTAssertEqual(items.map(\.grams), [230])
        // A meal scanned with the retired seed catalog still reads and corrects from its own values.
        XCTAssertEqual(items.first?.ingredientId, "seed:basmati-rice-cooked")
        let corrected = try await store.save(SavedMealEdit.reweighing(stored, itemID: "scan-1-rice", grams: 115, portions: [], at: Date()),
                                             ifStoredIs: stored)
        XCTAssertEqual(LocalLedgerMapping.meal(corrected, photoURL: nil).totals, NutritionTotals(calories: 150, protein: 2.8, carbs: 32.4, fat: 0.3))
        let log = try await logs.fetchToday()
        XCTAssertEqual(log.scanCount, 1)
        XCTAssertEqual(log.totals.calories, 150)
    }

    func testRecentLogsListTodayAndDaysWithMealsNewestFirst() async throws {
        let (ledger, _, logs, _) = services()
        let store = try await ledger.open()
        try await store.save(scannedMeal(id: "old", day: "2026-09-30"))
        try await store.save(scannedMeal(id: "older", day: "2026-09-01"))

        let recent = try await logs.fetchRecentLogs(days: 2)
        XCTAssertEqual(recent.map(\.date), [day, "2026-09-30"])
        XCTAssertEqual(recent.last?.totals.calories, 299)
    }

    func testInvalidDaysAreRejected() async throws {
        let (_, _, logs, meals) = services()
        for bad in ["2026-02-30", "today", ""] {
            do {
                _ = try await logs.fetchDay(date: bad)
                XCTFail("accepted day \(bad)")
            } catch {
                XCTAssertEqual(error as? LocalLedgerError, .invalidDay(bad))
            }
            do {
                _ = try await meals.fetchMeals(dailyLogId: bad)
                XCTFail("listed meals for day \(bad)")
            } catch {
                XCTAssertEqual(error as? LocalLedgerError, .invalidDay(bad))
            }
        }
    }

    func testANewerDiaryIsNeverReplaced() async throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let newer = Data(#"{"schemaVersion": 99, "meals": []}"#.utf8)
        let url = directory.appendingPathComponent("ledger.json")
        try newer.write(to: url)

        let (_, profiles, _, _) = services()
        do {
            _ = try await profiles.storedProfile()
            XCTFail("opened a newer diary")
        } catch {
            XCTAssertEqual(error as? LedgerError, .newerSchema(found: 99, supported: LedgerDocument.currentSchemaVersion))
        }
        XCTAssertEqual(try Data(contentsOf: url), newer)
    }

    func testBackupRoundTripsIntoAnotherDiary() async throws {
        let (ledger, profiles, _, meals) = services(ids: ["meal-a"])
        _ = try await profiles.saveProfile(profile())
        _ = try await meals.addMeal(manualMeal())
        try await ledger.open().save(scannedMeal())
        let exportDirectory = directory.appendingPathComponent("exports", isDirectory: true)
        let now = today
        let backups = LocalLedgerBackupService(ledger: ledger, exportDirectory: exportDirectory, now: { now })

        let settings = AppSettings(theme: .dark)
        let named = LocalLedgerBackupService.exportURL(in: exportDirectory, date: now).lastPathComponent
        let url = try await backups.exportBackup(settings: settings)
        XCTAssertEqual(url.lastPathComponent, named)
        XCTAssertFalse(named.contains("-"), "a human date, no UUID: \(named)")
        XCTAssertEqual(url.pathExtension, "bakerbackup")
        // A second export must not invalidate an active share.
        let second = try await backups.exportBackup()
        XCTAssertEqual(second.lastPathComponent, named.replacingOccurrences(of: ".bakerbackup", with: " (2).bakerbackup"))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: exportDirectory.path).count, 2)

        let otherDevice = LocalLedger(directory: directory.appendingPathComponent("other-device", isDirectory: true))
        let summary = try await LocalLedgerBackupService(ledger: otherDevice).importBackup(from: url)
        XCTAssertEqual(summary.mealsAdded, 2)
        XCTAssertTrue(summary.profileUpdated)
        let restoredMeals = try await LocalLedgerMealService(ledger: otherDevice).fetchMeals(dailyLogId: day)
        XCTAssertEqual(Set(restoredMeals.map(\.id)), ["meal-a", "scan-1"])
        let restoredProfile = try await LocalLedgerProfileService(ledger: otherDevice).fetchProfile()
        XCTAssertEqual(restoredProfile.name, "Sara")
        let restoredSettings = try await LocalLedgerBackupService(ledger: otherDevice).importedSettings()
        XCTAssertEqual(restoredSettings, settings)
    }

    func testExportFileIsNamedForPeopleAndUniqueWithoutAUUID() throws {
        let folder = directory.appendingPathComponent("names", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let date = BakerTimestamp.date(from: "2026-11-30T09:30:00.000Z")!
        let utc = TimeZone(identifier: "UTC")!
        let first = LocalLedgerBackupService.exportURL(in: folder, date: date, timeZone: utc)
        XCTAssertEqual(first.lastPathComponent, "baker 30 Nov 2026.bakerbackup")
        try Data().write(to: first)
        XCTAssertEqual(LocalLedgerBackupService.exportURL(in: folder, date: date, timeZone: utc).lastPathComponent,
                       "baker 30 Nov 2026 (2).bakerbackup")
        try Data().write(to: folder.appendingPathComponent("baker 30 Nov 2026 (2).bakerbackup"))
        XCTAssertEqual(LocalLedgerBackupService.exportURL(in: folder, date: date, timeZone: utc).lastPathComponent,
                       "baker 30 Nov 2026 (3).bakerbackup")
        let september = BakerTimestamp.date(from: "2026-09-04T09:30:00.000Z")!
        XCTAssertEqual(LocalLedgerBackupService.exportURL(in: folder, date: september, timeZone: utc).lastPathComponent,
                       "baker 4 Sep 2026.bakerbackup")
    }

    func testExportNameIsGregorianWhateverThePhonesCalendar() {
        let formatter = LocalLedgerBackupService.exportDateFormatter(timeZone: TimeZone(identifier: "UTC")!)
        XCTAssertEqual(formatter.calendar.identifier, .gregorian)
        let date = BakerTimestamp.date(from: "2026-11-30T09:30:00.000Z")!
        XCTAssertEqual(formatter.string(from: date), "30 Nov 2026")
        // The same date in a Buddhist or Japanese calendar would carry another year (2569, Reiwa 8).
        for identifier in [Calendar.Identifier.buddhist, .japanese] {
            let other = DateFormatter()
            other.calendar = Calendar(identifier: identifier)
            other.locale = Locale(identifier: "en_US_POSIX")
            other.timeZone = TimeZone(identifier: "UTC")!
            other.dateFormat = "d MMM yyyy"
            XCTAssertNotEqual(other.string(from: date), formatter.string(from: date), "\(identifier) differs, so pinning matters")
        }
    }

    func testABackupExportedUnderTheOldUUIDNameStillImports() async throws {
        let (ledger, _, _, meals) = services(ids: ["meal-a"])
        _ = try await meals.addMeal(manualMeal())
        let exported = try await LocalLedgerBackupService(ledger: ledger, exportDirectory: directory.appendingPathComponent("exports"))
            .exportBackup()
        let old = directory.appendingPathComponent("baker 2026-11-30 9373386A-5B1E-4C47-9D2B-2F8E1E5A7C10.bakerbackup")
        try FileManager.default.moveItem(at: exported, to: old)
        let otherDevice = LocalLedger(directory: directory.appendingPathComponent("old-name-device", isDirectory: true))
        let summary = try await LocalLedgerBackupService(ledger: otherDevice).importBackup(from: old)
        XCTAssertEqual(summary.mealsAdded, 1)
    }

    func testImportPreservesCurrentSettingsInsteadOfPreviousExportSnapshot() async throws {
        let (ledger, _, _, meals) = services(ids: ["meal-a"])
        _ = try await meals.addMeal(manualMeal())
        let backups = LocalLedgerBackupService(ledger: ledger, exportDirectory: directory.appendingPathComponent("exports"))
        let exported = AppSettings(theme: .light)
        let url = try await backups.exportBackup(settings: exported)
        let current = AppSettings(theme: .dark)

        _ = try await backups.importBackup(from: url, preserving: current)
        let restored = try await backups.importedSettings()
        XCTAssertEqual(restored, current)
        // A subsequent import also keeps preferences changed since the last import.
        var latest = current
        latest.theme = .system
        _ = try await backups.importBackup(from: url, preserving: latest)
        let restoredAgain = try await backups.importedSettings()
        XCTAssertEqual(restoredAgain, latest)
    }

    func testFailedImportsLeaveTheDiaryUnchangedAndExplainNewerBackups() async throws {
        let (ledger, _, _, meals) = services(ids: ["meal-a"])
        _ = try await meals.addMeal(manualMeal())
        let before = try await ledger.open().snapshot()
        let junk = directory.appendingPathComponent("not-a-backup.bakerbackup")
        try Data("hello".utf8).write(to: junk)

        do {
            _ = try await LocalLedgerBackupService(ledger: ledger).importBackup(from: junk, preserving: AppSettings(theme: .dark))
            XCTFail("imported a file that is not a backup")
        } catch {
            XCTAssertEqual(LocalLedgerBackupService.importFailureKey(for: error), "settings.importFailed")
        }
        let after = try await ledger.open().snapshot()
        XCTAssertEqual(after, before)
        XCTAssertEqual(LocalLedgerBackupService.importFailureKey(for: LedgerArchiveError.newerFormat(found: 2, supported: 1)),
                       "settings.importNewerVersion")
    }

    private func scannedMeal(id: String = "scan-1", day: String? = nil) -> LedgerMeal {
        LedgerMeal(
            id: id, day: day ?? self.day, createdAt: today, updatedAt: today, mealType: "lunch", source: "ai",
            name: "Rice", dishSlug: nil, portionDescription: "230 g", confidence: 0.9,
            totals: NutritionValues(calories: 299, protein: 5.5, carbs: 64.9, fat: 0.7),
            items: [LedgerMealItem(
                id: "\(id)-rice", foodId: "seed:basmati-rice-cooked", name: "Rice",
                portionBucket: "medium", grams: 230, gramsSource: "portion_calibrations:test",
                per100g: NutritionValues(calories: 130, protein: 2.4, carbs: 28.2, fat: 0.3),
                totals: NutritionValues(calories: 299, protein: 5.5, carbs: 64.9, fat: 0.7))],
            provenance: LedgerProvenance(calculator: .device)
        )
    }
}

private final class IDQueue: @unchecked Sendable {
    private var ids: [String]
    private let lock = NSLock()

    init(_ ids: [String]) { self.ids = ids }

    func next() -> String {
        lock.lock()
        defer { lock.unlock() }
        return ids.isEmpty ? UUID().uuidString : ids.removeFirst()
    }
}
