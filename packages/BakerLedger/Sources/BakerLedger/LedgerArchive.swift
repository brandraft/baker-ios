import Foundation
import BakerNutrition

public enum LedgerArchiveError: Error, Equatable, Sendable {
    case notABakerExport
    /// Exported by a newer app version; nothing was imported.
    case newerFormat(found: Int, supported: Int)
    case missingPhoto(String)
    case photoMismatch(String)
    case invalidContent(String)
}

/// What an import changed. Nothing is written unless the whole archive validates.
public struct LedgerImportSummary: Equatable, Sendable {
    public var mealsAdded = 0
    public var mealsUpdated = 0
    /// Local copy was the same or newer.
    public var mealsKept = 0
    /// Deleted on this device after the exported copy was last edited.
    public var mealsSkippedAsDeleted = 0
    /// Local meals removed because the export deleted them later.
    public var mealsDeleted = 0
    public var photosAdded = 0
    public var profileUpdated = false
    public var customFoodsAdded = 0
    public var customFoodsUpdated = 0
    public var recipesAdded = 0
    public var recipesUpdated = 0
}

/// Export is a stored ZIP containing `baker-ledger.json` and `photos/<sha256>.jpg|png`.
/// Archives written before the rename (`sorati-ledger.json`, format `sorati-ledger-export`,
/// extension `.soratibackup`) are still imported; new exports use the baker names.
public enum LedgerArchive {
    public static let format = "baker-ledger-export"
    public static let currentFormatVersion = 1
    public static let fileExtension = "bakerbackup"
    static let documentEntry = "baker-ledger.json"
    static let legacyFormat = "sorati-ledger-export"
    static let legacyDocumentEntry = "sorati-ledger.json"

    struct Manifest: Codable {
        var format: String
        var formatVersion: Int
        var exportedAt: Date
        var document: LedgerDocument
    }
}

extension LedgerStore {
    /// Writes the whole diary, including photos and nutrition provenance, to `url`.
    public func export(to url: URL, exportedAt: Date = Date()) throws {
        let document = snapshot()
        let manifest = LedgerArchive.Manifest(
            format: LedgerArchive.format,
            formatVersion: LedgerArchive.currentFormatVersion,
            exportedAt: LedgerCoding.truncatedToMilliseconds(exportedAt),
            document: document
        )
        // One entry per file: duplicate names would make the archive unreadable.
        let photoURLs = Dictionary(document.meals.compactMap(\.photo).map { ($0.fileName, photoURL(for: $0)) }, uniquingKeysWith: { first, _ in first })
            .sorted { $0.key < $1.key }
            .map { ($0.key, $0.value) }
        let entries: [() throws -> StoredZip.Entry] =
            [{ StoredZip.Entry(name: LedgerArchive.documentEntry, data: try LedgerCoding.encoder().encode(manifest)) }]
            + photoURLs.map { name, photoURL in
                { StoredZip.Entry(name: "photos/\(name)", data: try Data(contentsOf: photoURL)) }
            }
        let temporary = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).partial")
        defer { try? FileManager.default.removeItem(at: temporary) }
        try StoredZip.write(to: temporary, entries: entries)
        _ = try? FileManager.default.removeItem(at: url)
        try FileManager.default.moveItem(at: temporary, to: url)
    }

    /// Merges an export into this diary.
    ///
    /// Rules, by meal ID: unknown meals are added; the newer `updatedAt` wins between copies; a
    /// local deletion wins over an exported copy edited before it, and an exported deletion
    /// removes local copies edited before it. Custom foods merge by ID, newer `updatedAt` winning.
    /// The newer profile wins; local preferences win.
    /// The archive is fully validated and photos are copied before the diary is replaced in one
    /// atomic write, so an interrupted import leaves the previous diary intact.
    @discardableResult
    public func importArchive(at url: URL, preservingPreferences: [String: String] = [:]) throws -> LedgerImportSummary {
        let entries: [String: () throws -> Data]
        do {
            entries = try StoredZip.read(Data(contentsOf: url, options: .mappedIfSafe))
        } catch let error as StoredZipError {
            if case .unsupportedEntry = error { throw LedgerArchiveError.invalidContent("compressed archives are not supported") }
            throw LedgerArchiveError.notABakerExport
        }
        guard let readManifest = entries[LedgerArchive.documentEntry] ?? entries[LedgerArchive.legacyDocumentEntry] else {
            throw LedgerArchiveError.notABakerExport
        }
        let manifestData: Data
        do {
            manifestData = try readManifest()
        } catch {
            throw LedgerArchiveError.invalidContent("damaged \(LedgerArchive.documentEntry)")
        }

        let probe = try? JSONDecoder().decode(SchemaProbe.self, from: manifestData)
        guard let format = probe?.format, format == LedgerArchive.format || format == LedgerArchive.legacyFormat,
              let formatVersion = probe?.formatVersion else {
            throw LedgerArchiveError.notABakerExport
        }
        guard formatVersion <= LedgerArchive.currentFormatVersion else {
            throw LedgerArchiveError.newerFormat(found: formatVersion, supported: LedgerArchive.currentFormatVersion)
        }
        if let schemaVersion = probe?.document?.schemaVersion, schemaVersion > LedgerDocument.currentSchemaVersion {
            throw LedgerArchiveError.newerFormat(found: schemaVersion, supported: LedgerDocument.currentSchemaVersion)
        }
        let manifest: LedgerArchive.Manifest
        do {
            // The container format is unchanged across schema versions; only the diary inside migrates.
            let current = try probe?.document?.schemaVersion.map { try LedgerMigration.upgradingManifest(manifestData, from: $0) } ?? manifestData
            manifest = try LedgerCoding.decoder().decode(LedgerArchive.Manifest.self, from: current)
        } catch {
            throw LedgerArchiveError.invalidContent("unreadable diary: \(error)")
        }

        if let profile = manifest.document.profile {
            do { _ = try LedgerStore.validatedProfile(profile) }
            catch { throw LedgerArchiveError.invalidContent("invalid profile history") }
        }
        let incoming: [LedgerMeal]
        do {
            incoming = try manifest.document.meals.map(LedgerStore.validated)
        } catch let LedgerError.invalidMeal(reason) {
            throw LedgerArchiveError.invalidContent(reason)
        }
        guard Set(incoming.map(\.id)).count == incoming.count else { throw LedgerArchiveError.invalidContent("duplicate meal ids") }
        let incomingFoods: [LedgerFood]
        do {
            incomingFoods = try manifest.document.customFoods.map(LedgerStore.validated)
        } catch let LedgerFoodError.invalidFood(reason) {
            throw LedgerArchiveError.invalidContent(reason)
        }
        guard Set(incomingFoods.map(\.id)).count == incomingFoods.count else { throw LedgerArchiveError.invalidContent("duplicate custom food ids") }

        let incomingRecipes: [LedgerRecipe]
        do {
            incomingRecipes = try LedgerRecipe.validatedForImport(manifest.document.recipes)
        } catch let LedgerRecipeError.invalidRecipe(reason) {
            throw LedgerArchiveError.invalidContent(reason)
        }

        var summary = LedgerImportSummary()
        var next = snapshot()
        do { next.training = try next.training.merging(manifest.document.training) }
        catch { throw LedgerArchiveError.invalidContent("invalid workout data") }
        var neededPhotos = Set<LedgerPhoto>()

        for (id, deletedAt) in manifest.document.deletedMeals {
            let deletedAt = LedgerCoding.truncatedToMilliseconds(deletedAt)
            if let index = next.meals.firstIndex(where: { $0.id == id }) {
                // A local copy edited after the exported deletion wins and stays editable: no tombstone.
                guard next.meals[index].updatedAt <= deletedAt else { continue }
                next.meals.remove(at: index)
                summary.mealsDeleted += 1
            }
            next.deletedMeals[id] = max(next.deletedMeals[id] ?? deletedAt, deletedAt)
        }

        for meal in incoming {
            if let deletedAt = next.deletedMeals[meal.id] {
                guard meal.updatedAt > deletedAt else {
                    summary.mealsSkippedAsDeleted += 1
                    continue
                }
                next.deletedMeals[meal.id] = nil
            }
            if let index = next.meals.firstIndex(where: { $0.id == meal.id }) {
                guard meal.updatedAt > next.meals[index].updatedAt else {
                    summary.mealsKept += 1
                    continue
                }
                next.meals[index] = meal
                summary.mealsUpdated += 1
            } else {
                next.meals.append(meal)
                summary.mealsAdded += 1
            }
            if let photo = meal.photo { neededPhotos.insert(photo) }
        }

        (summary.customFoodsAdded, summary.customFoodsUpdated) = Self.mergeLibraryRecords(
            incomingFoods, deletions: manifest.document.deletedCustomFoods, updatedAt: \.updatedAt,
            into: &next.customFoods, tombstones: &next.deletedCustomFoods)
        (summary.recipesAdded, summary.recipesUpdated) = Self.mergeLibraryRecords(
            incomingRecipes, deletions: manifest.document.deletedRecipes, updatedAt: \.updatedAt,
            into: &next.recipes, tombstones: &next.deletedRecipes)

        if let incomingProfile = manifest.document.profile {
            let existingEntries = next.profile?.weightEntries ?? []
            // A legacy seed has no original day. If that same observation is
            // already dated locally, keep its known day rather than adding it
            // again on the day this old archive happens to be imported.
            let incomingEntries = (probe?.document?.schemaVersion ?? LedgerDocument.currentSchemaVersion) < 7
                ? incomingProfile.weightEntries.filter { seed in !existingEntries.contains { $0.kg == seed.kg && $0.updatedAt == seed.updatedAt } }
                : incomingProfile.weightEntries
            let entries = LedgerWeightEntry.merging(existingEntries, incomingEntries)
            if incomingProfile.updatedAt > (next.profile?.updatedAt ?? .distantPast) {
                next.profile = incomingProfile
                summary.profileUpdated = true
            }
            if next.profile?.weightEntries != entries {
                next.profile?.weightEntries = entries
                summary.profileUpdated = true
            }
        }
        // The app may hold newer preferences outside the ledger. Fold them into
        // the same atomic commit; failed imports must not update even preferences.
        next.preferences.merge(preservingPreferences) { _, current in current }
        next.preferences.merge(manifest.document.preferences) { local, _ in local }

        for photo in neededPhotos.sorted(by: { $0.fileName < $1.fileName }) {
            let destination = photoURL(for: photo)
            if FileManager.default.fileExists(atPath: destination.path) {
                guard storedPhotoMatches(photo) else { throw LedgerArchiveError.photoMismatch(photo.fileName) }
                continue
            }
            guard let readPhoto = entries["photos/\(photo.fileName)"] else { throw LedgerArchiveError.missingPhoto(photo.fileName) }
            guard let data = try? readPhoto(), data.count == photo.byteCount, BakerDigest.sha256Hex(data) == photo.sha256 else {
                throw LedgerArchiveError.photoMismatch(photo.fileName)
            }
            try data.write(to: destination, options: .atomic)
            summary.photosAdded += 1
        }

        try commit(next)
        removeUnreferencedPhotos()
        return summary
    }

    /// Food and recipe deletions win ties. Only a later edit can clear one.
    private static func mergeLibraryRecords<Record: Identifiable>(
        _ incoming: [Record], deletions: [String: Date], updatedAt: KeyPath<Record, Date>,
        into records: inout [Record], tombstones: inout [String: Date]
    ) -> (added: Int, updated: Int) where Record.ID == String {
        for (id, date) in deletions {
            let date = LedgerCoding.truncatedToMilliseconds(date)
            if let record = records.first(where: { $0.id == id }), record[keyPath: updatedAt] > date { continue }
            records.removeAll { $0.id == id }
            tombstones[id] = max(tombstones[id] ?? date, date)
        }

        var added = 0
        var updated = 0
        for record in incoming {
            let date = record[keyPath: updatedAt]
            if let deletedAt = tombstones[record.id] {
                guard date > deletedAt else { continue }
                tombstones[record.id] = nil
            }
            if let index = records.firstIndex(where: { $0.id == record.id }) {
                guard date > records[index][keyPath: updatedAt] else { continue }
                records[index] = record
                updated += 1
            } else {
                records.append(record)
                added += 1
            }
        }
        return (added, updated)
    }
}
