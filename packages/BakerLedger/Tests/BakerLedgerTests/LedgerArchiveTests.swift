import Foundation
import XCTest
@testable import BakerLedger

final class LedgerArchiveTests: XCTestCase {
    func testExportImportRoundTripRestoresEverything() async throws {
        let source = try LedgerStore(directory: try temporaryDirectory())
        let photo = try await source.storePhoto(jpegBytes, contentType: "image/jpeg")
        try await source.save(sampleMeal(photo: photo))
        try await source.save(sampleMeal(id: "meal-2", day: "2026-10-09"))
        try await source.save(sampleMeal(id: "meal-3"))
        try await source.deleteMeal(id: "meal-3", at: date("2026-10-10T12:00:00.000Z"))
        try await source.saveProfile(sampleProfile())
        try await source.setPreference("theme", to: "dark")

        let archive = try temporaryDirectory().appendingPathComponent("diary.bakerbackup")
        try await source.export(to: archive)

        let restored = try LedgerStore(directory: try temporaryDirectory())
        let summary = try await restored.importArchive(at: archive)
        XCTAssertEqual(summary.mealsAdded, 2)
        XCTAssertEqual(summary.photosAdded, 1)
        XCTAssertTrue(summary.profileUpdated)
        let restoredDocument = await restored.snapshot()
        let sourceDocument = await source.snapshot()
        XCTAssertEqual(restoredDocument, sourceDocument)
        XCTAssertEqual(try Data(contentsOf: restored.photoURL(for: photo)), jpegBytes)

        let again = try await restored.importArchive(at: archive)
        XCTAssertEqual(again, LedgerImportSummary(mealsKept: 2))
    }

    func testExportIsAPlainStoredZip() async throws {
        let store = try LedgerStore(directory: try temporaryDirectory())
        let photo = try await store.storePhoto(jpegBytes, contentType: "image/jpeg")
        try await store.save(sampleMeal(photo: photo))
        let archive = try temporaryDirectory().appendingPathComponent("diary.bakerbackup")
        try await store.export(to: archive)

        let entries = try StoredZip.read(Data(contentsOf: archive))
        XCTAssertEqual(Set(entries.keys), ["baker-ledger.json", "photos/\(photo.fileName)"])
        XCTAssertEqual(try entries["photos/\(photo.fileName)"]!(), jpegBytes)
        let manifest = try JSONSerialization.jsonObject(with: entries["baker-ledger.json"]!()) as! [String: Any]
        XCTAssertEqual(manifest["format"] as? String, "baker-ledger-export")
        XCTAssertEqual(manifest["formatVersion"] as? Int, 1)
    }

    func testMergeKeepsTheNewerCopyAndRespectsDeletions() async throws {
        let exported = try LedgerStore(directory: try temporaryDirectory())
        try await exported.save(sampleMeal(id: "newer-there", updatedAt: "2026-10-10T10:00:00.000Z", calories: 700))
        try await exported.save(sampleMeal(id: "newer-here", updatedAt: "2026-10-10T08:00:00.000Z", calories: 100))
        try await exported.save(sampleMeal(id: "deleted-here-later", updatedAt: "2026-10-10T08:00:00.000Z"))
        try await exported.save(sampleMeal(id: "edited-there-after-delete", updatedAt: "2026-10-10T11:00:00.000Z"))
        try await exported.save(sampleMeal(id: "deleted-there"))
        try await exported.deleteMeal(id: "deleted-there", at: date("2026-10-10T09:00:00.000Z"))
        try await exported.save(sampleMeal(id: "deleted-there-edited-here-later"))
        try await exported.deleteMeal(id: "deleted-there-edited-here-later", at: date("2026-10-10T09:00:00.000Z"))
        try await exported.saveProfile(sampleProfile(name: "old", updatedAt: "2026-09-01T00:00:00.000Z"))
        try await exported.setPreference("units", to: "metric")
        let archive = try temporaryDirectory().appendingPathComponent("diary.bakerbackup")
        try await exported.export(to: archive)

        let local = try LedgerStore(directory: try temporaryDirectory())
        try await local.save(sampleMeal(id: "newer-there", updatedAt: "2026-10-10T08:00:00.000Z", calories: 500))
        try await local.save(sampleMeal(id: "newer-here", updatedAt: "2026-10-10T10:00:00.000Z", calories: 200))
        try await local.save(sampleMeal(id: "deleted-here-later"))
        try await local.deleteMeal(id: "deleted-here-later", at: date("2026-10-10T09:00:00.000Z"))
        try await local.save(sampleMeal(id: "edited-there-after-delete"))
        try await local.deleteMeal(id: "edited-there-after-delete", at: date("2026-10-10T09:00:00.000Z"))
        try await local.save(sampleMeal(id: "deleted-there", updatedAt: "2026-10-10T08:30:00.000Z"))
        try await local.save(sampleMeal(id: "deleted-there-edited-here-later", updatedAt: "2026-10-10T10:00:00.000Z", calories: 300))
        try await local.saveProfile(sampleProfile(name: "current"))
        try await local.setPreference("units", to: "imperial")

        let summary = try await local.importArchive(at: archive)
        XCTAssertEqual(summary, LedgerImportSummary(mealsAdded: 1, mealsUpdated: 1, mealsKept: 1, mealsSkippedAsDeleted: 1, mealsDeleted: 1, profileUpdated: true))

        let document = await local.snapshot()
        let calories = Dictionary(uniqueKeysWithValues: document.meals.map { ($0.id, $0.totals.calories) })
        XCTAssertEqual(calories, ["newer-there": 700, "newer-here": 200, "edited-there-after-delete": 595,
                                  "deleted-there-edited-here-later": 300])
        // The surviving local edit stays editable.
        XCTAssertNil(document.deletedMeals["deleted-there-edited-here-later"])
        try await local.save(sampleMeal(id: "deleted-there-edited-here-later", updatedAt: "2026-10-10T11:00:00.000Z", calories: 310))
        XCTAssertNotNil(document.deletedMeals["deleted-there"])
        XCTAssertNotNil(document.deletedMeals["deleted-here-later"])
        XCTAssertNil(document.deletedMeals["edited-there-after-delete"])
        XCTAssertEqual(document.profile?.name, "current")
        XCTAssertEqual(document.profile?.weightEntries.count, 2, "An older backup restores its logged day without replacing the newer profile")
        XCTAssertEqual(document.preferences["units"], "imperial")
    }

    func testRejectsNewerFormatsWithoutChangingTheDiary() async throws {
        let local = try LedgerStore(directory: try temporaryDirectory())
        try await local.save(sampleMeal())
        let before = await local.snapshot()

        // The last document drops fields the current schema requires: it must still read as newer, not damaged.
        let documents = [
            (2, #"{"schemaVersion":\#(LedgerDocument.currentSchemaVersion),"meals":[],"deletedMeals":{},"preferences":{},"customFoods":[]}"#),
            (1, #"{"schemaVersion":\#(LedgerDocument.currentSchemaVersion + 1),"meals":[],"deletedMeals":{},"preferences":{},"customFoods":[]}"#),
            (1, #"{"schemaVersion":\#(LedgerDocument.currentSchemaVersion + 1),"entries":[]}"#),
        ]
        for (formatVersion, document) in documents {
            let manifest = #"{"format":"baker-ledger-export","formatVersion":\#(formatVersion),"exportedAt":"2026-10-10T00:00:00.000Z","document":\#(document)}"#
            let archive = try writeArchive(["baker-ledger.json": Data(manifest.utf8)])
            do {
                try await local.importArchive(at: archive)
                XCTFail("imported a newer format")
            } catch let error as LedgerArchiveError {
                guard case .newerFormat = error else { return XCTFail("unexpected \(error)") }
            }
        }
        let after = await local.snapshot()
        XCTAssertEqual(after, before)
    }

    func testImportsArchivesWrittenBeforeTheRename() async throws {
        let legacy = try LedgerStore(directory: try temporaryDirectory())
        try await legacy.save(sampleMeal())
        let legacyManifest = LedgerArchive.Manifest(format: "sorati-ledger-export", formatVersion: 1,
                                                    exportedAt: date("2026-10-10T00:00:00.000Z"), document: await legacy.snapshot())
        let archive = try writeArchive(["sorati-ledger.json": try LedgerCoding.encoder().encode(legacyManifest)])

        let local = try LedgerStore(directory: try temporaryDirectory())
        let summary = try await local.importArchive(at: archive)
        XCTAssertEqual(summary.mealsAdded, 1)
    }

    func testRejectsInvalidArchives() async throws {
        let local = try LedgerStore(directory: try temporaryDirectory())
        let notZip = try temporaryDirectory().appendingPathComponent("x.bakerbackup")
        try Data("hello".utf8).write(to: notZip)
        let wrongFormat = try writeArchive(["baker-ledger.json": Data(#"{"format":"other","formatVersion":1}"#.utf8)])
        let noManifest = try writeArchive(["notes.txt": Data("hi".utf8)])

        for (archive, expected) in [(notZip, LedgerArchiveError.notABakerExport),
                                    (wrongFormat, .notABakerExport), (noManifest, .notABakerExport)] {
            do {
                try await local.importArchive(at: archive)
                XCTFail("imported \(archive.lastPathComponent)")
            } catch {
                XCTAssertEqual(error as? LedgerArchiveError, expected)
            }
        }
    }

    func testTamperedOrMissingPhotoAbortsTheWholeImport() async throws {
        let source = try LedgerStore(directory: try temporaryDirectory())
        let photo = try await source.storePhoto(jpegBytes, contentType: "image/jpeg")
        let otherPhoto = try await source.storePhoto(jpegBytes + Data([0]), contentType: "image/jpeg")
        try await source.save(sampleMeal(id: "a", photo: otherPhoto))
        try await source.save(sampleMeal(id: "b", photo: photo))
        let archive = try temporaryDirectory().appendingPathComponent("diary.bakerbackup")
        try await source.export(to: archive)
        var entries = try StoredZip.read(Data(contentsOf: archive)).mapValues { try $0() }

        // Same length and valid CRC, different bytes: only the content hash catches it.
        var tampered = entries
        var bytes = tampered["photos/\(photo.fileName)"]!
        bytes[10] ^= 0xFF
        tampered["photos/\(photo.fileName)"] = bytes
        entries["photos/\(photo.fileName)"] = nil

        for (archive, expected) in [(try writeArchive(tampered), LedgerArchiveError.photoMismatch(photo.fileName)),
                                    (try writeArchive(entries), .missingPhoto(photo.fileName))] {
            let local = try LedgerStore(directory: try temporaryDirectory())
            try await local.save(sampleMeal(id: "existing"))
            let before = await local.snapshot()
            do {
                try await local.importArchive(at: archive)
                XCTFail("imported a damaged archive")
            } catch {
                XCTAssertEqual(error as? LedgerArchiveError, expected)
            }
            // The diary is untouched; photos copied before the failure are reclaimable orphans.
            let after = await local.snapshot()
            XCTAssertEqual(after, before)
            let reopened = try LedgerStore(directory: local.directory)
            let reopenedDocument = await reopened.snapshot()
            XCTAssertEqual(reopenedDocument, before)
            let removed = await reopened.removeUnreferencedPhotos()
            XCTAssertLessThanOrEqual(removed, 1)
        }
    }

    func testCorruptEntriesReportArchiveErrors() async throws {
        let source = try LedgerStore(directory: try temporaryDirectory())
        let photo = try await source.storePhoto(jpegBytes, contentType: "image/jpeg")
        try await source.save(sampleMeal(photo: photo))
        let archive = try temporaryDirectory().appendingPathComponent("diary.bakerbackup")
        try await source.export(to: archive)
        let original = try Data(contentsOf: archive)

        // Flip one byte inside each stored entry without fixing its CRC.
        let manifestOffset = 30 + "baker-ledger.json".utf8.count + 5
        let photoOffset = original.count - 22 - 200
        for (offset, expected) in [(manifestOffset, LedgerArchiveError.invalidContent("damaged baker-ledger.json")),
                                   (photoOffset, .photoMismatch(photo.fileName))] {
            var damaged = original
            damaged[offset] ^= 0xFF
            let url = try temporaryDirectory().appendingPathComponent("damaged.bakerbackup")
            try damaged.write(to: url)
            let local = try LedgerStore(directory: try temporaryDirectory())
            do {
                try await local.importArchive(at: url)
                XCTFail("imported a damaged archive")
            } catch {
                XCTAssertEqual(error as? LedgerArchiveError, expected)
            }
        }
    }

    func testRejectsPhotoMetadataThatIsNotASingleSafeFileName() async throws {
        var meal = sampleMeal()
        meal.photo = LedgerPhoto(sha256: "../../ledger", contentType: "image/jpeg", byteCount: 10)
        let manifest = #"{"format":"baker-ledger-export","formatVersion":1,"exportedAt":"2026-10-10T00:00:00.000Z","document":"#
            + String(decoding: try LedgerCoding.encoder().encode(LedgerDocument(meals: [meal])), as: UTF8.self) + "}"
        let archive = try writeArchive(["baker-ledger.json": Data(manifest.utf8)])
        let local = try LedgerStore(directory: try temporaryDirectory())
        do {
            try await local.importArchive(at: archive)
            XCTFail("accepted a traversal photo reference")
        } catch {
            XCTAssertEqual(error as? LedgerArchiveError, .invalidContent("meal-1 has invalid photo metadata"))
        }
        do {
            try await local.save(meal)
            XCTFail("saved a traversal photo reference")
        } catch {
            XCTAssertEqual(error as? LedgerError, .invalidMeal("meal-1 has invalid photo metadata"))
        }
    }

    func testImportRejectsSizeThatDisagreesWithAnExistingPhoto() async throws {
        let local = try LedgerStore(directory: try temporaryDirectory())
        let photo = try await local.storePhoto(jpegBytes, contentType: "image/jpeg")
        try await local.save(sampleMeal(id: "existing", photo: photo))

        var wrongSize = photo
        wrongSize.byteCount += 1
        let manifest = #"{"format":"baker-ledger-export","formatVersion":1,"exportedAt":"2026-10-10T00:00:00.000Z","document":"#
            + String(decoding: try LedgerCoding.encoder().encode(LedgerDocument(meals: [sampleMeal(id: "incoming", photo: wrongSize)])), as: UTF8.self) + "}"
        let archive = try writeArchive(["baker-ledger.json": Data(manifest.utf8)])
        let before = await local.snapshot()
        do {
            try await local.importArchive(at: archive)
            XCTFail("accepted mismatched photo metadata")
        } catch {
            XCTAssertEqual(error as? LedgerArchiveError, .photoMismatch(photo.fileName))
        }
        let after = await local.snapshot()
        XCTAssertEqual(after, before)
    }

    func testRejectsCompressedEntries() throws {
        let archive = try writeArchive(["baker-ledger.json": Data("{}".utf8)])
        var bytes = try Data(contentsOf: archive)
        // Flip the central directory's method field to deflate.
        let central = bytes.count - 22 - (46 + "baker-ledger.json".utf8.count)
        bytes[central + 10] = 8
        XCTAssertThrowsError(try StoredZip.read(bytes)) { error in
            XCTAssertEqual(error as? StoredZipError, .unsupportedEntry("baker-ledger.json"))
        }
    }

    private func writeArchive(_ entries: [String: Data]) throws -> URL {
        let url = try temporaryDirectory().appendingPathComponent("test.bakerbackup")
        try StoredZip.write(to: url, entries: entries.sorted { $0.key < $1.key }.map { name, data in
            { StoredZip.Entry(name: name, data: data) }
        })
        return url
    }
}
