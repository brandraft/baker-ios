import Foundation
import BakerNutrition

public enum LedgerError: Error, Equatable, Sendable {
    case mealConflict(String)
    /// Written by a newer app version; left untouched so data is never downgraded.
    case newerSchema(found: Int, supported: Int)
    case unreadableLedger(String)
    case invalidMeal(String)
    /// The meal was deleted; saving it again would resurrect it.
    case mealDeleted(String)
    case mealNotFound(String)
    case invalidPhoto(String)
    case invalidProfile(String)
}

/// The on-device diary: one JSON document plus content-addressed photos in `directory`.
/// Keep `directory` inside Application Support so iOS device backups include it.
public actor LedgerStore {
    public nonisolated let directory: URL
    private var lastWrittenFile: LedgerFileStamp?
    private var mealEncoding = LedgerMealEncoding()
    private var nextMealToWarm = 0
    private var document: LedgerDocument
    /// Photos stored this session but not yet referenced by a saved meal; never garbage-collected.
    private var pendingPhotos: Set<String> = []
    /// Each suspended legacy import owns its protection, independent of current meal references.
    private var activeImportPhotos: [UUID: Set<String>] = [:]
    private let fileManager = FileManager.default

    static let documentName = "ledger.json"
    static let photosDirectoryName = "photos"

    var documentURL: URL { directory.appendingPathComponent(Self.documentName) }
    public nonisolated var photosDirectory: URL { directory.appendingPathComponent(Self.photosDirectoryName, isDirectory: true) }

    /// Opens or creates the ledger. Throws `newerSchema` instead of reading a document it cannot represent.
    public init(directory: URL) throws {
        try self.init(directory: directory, scheduleCacheFill: true)
    }

    init(directory: URL, scheduleCacheFill: Bool) throws {
        self.directory = directory
        try FileManager.default.createDirectory(at: directory.appendingPathComponent(Self.photosDirectoryName, isDirectory: true),
                                                withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(Self.documentName)
        LedgerFileStamp.removeStaleTemporaryFiles(in: directory)
        let file: (data: Data, stamp: LedgerFileStamp?)?
        do {
            file = try LedgerFileStamp.read(url)
        } catch {
            throw LedgerError.unreadableLedger("ledger could not be read: \(error)")
        }
        if let file {
            document = try Self.decodeDocument(file.data)
            lastWrittenFile = file.stamp
        } else {
            document = .empty
        }
        if scheduleCacheFill, !document.meals.isEmpty {
            Task(priority: .utility) { [weak self] in
                while await self?.warmNextMealBatch() == true { await Task.yield() }
            }
        }
    }

    var cachedMealCount: Int { mealEncoding.cachedMealCount }

    var hasPendingMealEncodings: Bool { nextMealToWarm < document.meals.count }

    /// Warm-up stops after a commit. The splice path fills missing entries inline.
    @discardableResult
    func warmNextMealBatch() -> Bool {
        guard hasPendingMealEncodings else { return false }
        let end = min(nextMealToWarm + 64, document.meals.count)
        mealEncoding.warm(document.meals[nextMealToWarm..<end])
        nextMealToWarm = end
        return end < document.meals.count
    }

    public func snapshot() -> LedgerDocument { document }

    /// Atomically erases all meals, workouts, routines, custom foods, recipes, profile and photos
    /// from the on-device ledger while keeping the document schema versioned.
    public func eraseAllData(preservingPreferences: [String: String] = [:]) throws {
        var next = LedgerDocument.empty
        next.preferences = preservingPreferences
        next.training.weightUnit = document.training.weightUnit
        try commit(next)
        pendingPhotos.removeAll()
        removeUnreferencedPhotos()
    }

    // MARK: Meals

    public func meals(on day: String) -> [LedgerMeal] {
        document.meals.filter { $0.day == day }.sorted { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) }
    }

    public func meals(from startDay: String, through endDay: String) -> [LedgerMeal] {
        document.meals.filter { $0.day >= startDay && $0.day <= endDay }.sorted { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) }
    }

    public func meal(id: String) -> LedgerMeal? {
        document.meals.first { $0.id == id }
    }

    /// Inserts or replaces a meal by ID. Deleted IDs stay deleted.
    @discardableResult
    public func save(_ meal: LedgerMeal) throws -> LedgerMeal {
        guard document.deletedMeals[meal.id] == nil else { throw LedgerError.mealDeleted(meal.id) }
        var meal = try Self.validated(meal)
        if let photo = meal.photo {
            guard fileManager.fileExists(atPath: photoURL(for: photo).path) else {
                throw LedgerError.invalidPhoto("missing \(photo.fileName)")
            }
            guard storedPhotoMatches(photo) else { throw LedgerError.invalidPhoto("size mismatch for \(photo.fileName)") }
        }
        var next = document
        if let index = next.meals.firstIndex(where: { $0.id == meal.id }) {
            // An on-device edit clears the imported compatibility revision.
            if next.meals[index] != meal { meal.provenance.legacyRevision = nil }
            next.meals[index] = meal
        } else {
            next.meals.append(meal)
        }
        // Equal Swift strings can have distinct UTF-8 spellings, and zero can be signed.
        // Encode an explicit edit even if the caller preserved its timestamp.
        try commit(next, replacingMealID: meal.id)
        return meal
    }

    /// Replaces a meal only if the stored one still equals `expected`, checked and saved in one
    /// step, so an edit or an undo never overwrites a change made since it read the meal.
    @discardableResult
    public func save(_ meal: LedgerMeal, ifStoredIs expected: LedgerMeal) throws -> LedgerMeal {
        guard self.meal(id: meal.id) == expected else { throw LedgerError.mealConflict(meal.id) }
        return try save(meal)
    }

    /// Insert once, atomically checking retries so two saves cannot overwrite each other.
    public func insert(_ meal: LedgerMeal) throws -> LedgerMeal {
        if let existing = self.meal(id: meal.id) {
            var retry = try Self.validated(meal)
            retry.updatedAt = existing.updatedAt
            guard retry == existing else { throw LedgerError.mealConflict(meal.id) }
            return existing
        }
        return try save(meal)
    }

    public func deleteMeal(id: String, at date: Date = Date()) throws {
        guard document.meals.contains(where: { $0.id == id }) else { throw LedgerError.mealNotFound(id) }
        var next = document
        next.meals.removeAll { $0.id == id }
        next.deletedMeals[id] = LedgerCoding.truncatedToMilliseconds(date)
        try commit(next)
        removeUnreferencedPhotos()
    }

    /// One explicit delete can be undone while the in-memory receipt is held.
    public struct MealDeletion: Sendable {
        fileprivate let meal: LedgerMeal
        fileprivate let photoData: Data?
        fileprivate let deletedAt: Date
    }

    public func deleteForUndo(id: String, at date: Date) throws -> MealDeletion {
        guard let meal = meal(id: id) else { throw LedgerError.mealNotFound(id) }
        let data = try meal.photo.map { try Data(contentsOf: photoURL(for: $0)) }
        let deletedAt = LedgerCoding.truncatedToMilliseconds(date)
        try deleteMeal(id: id, at: deletedAt)
        return MealDeletion(meal: meal, photoData: data, deletedAt: deletedAt)
    }

    public func restore(_ receipt: MealDeletion, at date: Date = Date()) throws -> LedgerMeal {
        let id = receipt.meal.id
        guard document.deletedMeals[id] == receipt.deletedAt, meal(id: id) == nil else {
            throw LedgerError.mealConflict(id)
        }
        let operation = UUID()
        defer { releaseImportPhotos(operation) }
        if let photo = receipt.meal.photo, let data = receipt.photoData {
            let restored = try storePhotoReportingNew(data, contentType: photo.contentType, importID: operation)
            guard restored.photo == photo else { throw LedgerError.invalidPhoto("photo changed") }
        }
        var next = document
        next.deletedMeals[id] = nil
        var restored = receipt.meal
        restored.updatedAt = LedgerCoding.truncatedToMilliseconds(max(date, receipt.deletedAt.addingTimeInterval(0.002), restored.updatedAt))
        next.meals.append(restored)
        try commit(next)
        return restored
    }

    public func repeatMeal(id: String, newID: String, day: String, loggedAt: Date) throws -> LedgerMeal {
        guard let original = meal(id: id) else { throw LedgerError.mealNotFound(id) }
        return try insert(original.copiedAsNewEntry(id: newID, day: day, createdAt: loggedAt, updatedAt: loggedAt))
    }

    // MARK: Profile and preferences

    public func profile() -> LedgerProfile? { document.profile }

    /// Profile and its display preferences share one atomic diary write.
    public func saveProfile(_ profile: LedgerProfile, preferences: [String: String] = [:]) throws {
        var profile = try Self.validatedProfile(profile)
        profile.updatedAt = LedgerCoding.truncatedToMilliseconds(profile.updatedAt)
        profile.createdAt = document.profile == nil ? (profile.createdAt ?? profile.updatedAt) : document.profile?.createdAt
        let previousEntries = document.profile?.weightEntries ?? []
        let incomingEntries = profile.weightEntries
        profile.weightEntries = LedgerWeightEntry.merging(previousEntries, incomingEntries)
        let shouldSeedToday: Bool = if document.profile == nil {
            incomingEntries.isEmpty
        } else {
            document.profile?.weightKg != profile.weightKg && profile.weightEntries == previousEntries
        }
        if shouldSeedToday {
            let day = DateFormatter(); day.calendar = Calendar(identifier: .gregorian)
            day.locale = Locale(identifier: "en_US_POSIX"); day.dateFormat = "yyyy-MM-dd"
            let entry = LedgerWeightEntry(day: day.string(from: profile.updatedAt), kg: profile.weightKg, updatedAt: profile.updatedAt)
            profile.weightEntries.removeAll { $0.day == entry.day }
            profile.weightEntries.append(entry)
            profile.weightEntries.sort { $0.day < $1.day }
        }
        var next = document
        next.profile = profile
        next.preferences.merge(preferences) { _, new in new }
        try commit(next)
    }

    public func preference(_ key: String) -> String? { document.preferences[key] }

    public func setPreference(_ key: String, to value: String?) throws {
        guard document.preferences[key] != value else { return }
        var next = document
        next.preferences[key] = value
        try commit(next)
    }

    // MARK: Photos

    /// Stores photo bytes once by content hash. Saving the same photo twice is a no-op.
    public func storePhoto(_ data: Data, contentType: String) throws -> LedgerPhoto {
        try storePhotoReportingNew(data, contentType: contentType).photo
    }

    func storePhotoReportingNew(_ data: Data, contentType: String, importID: UUID? = nil) throws -> (photo: LedgerPhoto, isNew: Bool) {
        guard LedgerPhoto.supportedContentTypes.contains(contentType) else {
            throw LedgerError.invalidPhoto("unsupported content type \(contentType)")
        }
        guard !data.isEmpty else { throw LedgerError.invalidPhoto("empty photo") }
        let photo = LedgerPhoto(sha256: BakerDigest.sha256Hex(data), contentType: contentType, byteCount: data.count)
        let url = photoURL(for: photo)
        let isNew = !fileManager.fileExists(atPath: url.path)
        if isNew {
            try data.write(to: url, options: .atomic)
        }
        if let importID {
            activeImportPhotos[importID, default: []].insert(photo.fileName)
        } else {
            // Protected until a saved meal references it.
            pendingPhotos.insert(photo.fileName)
        }
        return (photo, isNew)
    }

    func releaseImportPhotos(_ importID: UUID) {
        activeImportPhotos[importID] = nil
        removeUnreferencedPhotos()
    }

    /// Files are content-addressed and hash-checked when written, so only the claimed size can disagree.
    nonisolated func storedPhotoMatches(_ photo: LedgerPhoto) -> Bool {
        let size = (try? FileManager.default.attributesOfItem(atPath: photoURL(for: photo).path)[.size] as? NSNumber)?.intValue
        return size == photo.byteCount
    }

    public nonisolated func photoURL(for photo: LedgerPhoto) -> URL {
        photosDirectory.appendingPathComponent(photo.fileName)
    }

    /// Removes photo files no meal references (left by deletions or interrupted imports).
    /// Photos awaiting a meal save or owned by an active import are kept.
    @discardableResult
    public func removeUnreferencedPhotos() -> Int {
        let referenced = Set(document.meals.compactMap { $0.photo?.fileName })
            .union(pendingPhotos).union(activeImportPhotos.values.flatMap { $0 })
        let files = (try? fileManager.contentsOfDirectory(atPath: photosDirectory.path)) ?? []
        var removed = 0
        for file in files where !referenced.contains(file) {
            if (try? fileManager.removeItem(at: photosDirectory.appendingPathComponent(file))) != nil { removed += 1 }
        }
        return removed
    }

    // MARK: Persistence

    /// Writes atomically: a crash leaves either the previous or the new document, never a mix.
    func commit(_ next: LedgerDocument, replacingMealID: String? = nil) throws {
        var encoding = mealEncoding
        let data = try encoding.encode(next, replacingMealID: replacingMealID)
        #if DEBUG
        if next.meals.count <= 500 {
            let canonical = try LedgerCoding.encoder().encode(next)
            assert(data == canonical)
        }
        #endif
        lastWrittenFile = try LedgerFileStamp.replace(documentURL, with: data) {
            let version: Int
            do {
                guard let stamp = try LedgerFileStamp.at(documentURL), stamp != lastWrittenFile else { return }
                guard let current = try LedgerFileStamp.read(documentURL) else { return }
                guard let found = try JSONDecoder().decode(SchemaProbe.self, from: current.data).schemaVersion else {
                    throw LedgerError.unreadableLedger("missing schemaVersion")
                }
                version = found
            } catch let error as LedgerError {
                throw error
            } catch {
                throw LedgerError.unreadableLedger("cannot verify existing ledger: \(error)")
            }
            if version > LedgerDocument.currentSchemaVersion {
                throw LedgerError.newerSchema(found: version, supported: LedgerDocument.currentSchemaVersion)
            }
        }
        mealEncoding = encoding
        nextMealToWarm = next.meals.count
        document = next
        pendingPhotos.subtract(next.meals.compactMap { $0.photo?.fileName })
    }

    static func decodeDocument(_ data: Data) throws -> LedgerDocument {
        let probe: SchemaProbe
        do {
            probe = try JSONDecoder().decode(SchemaProbe.self, from: data)
        } catch {
            throw LedgerError.unreadableLedger("not a ledger document")
        }
        guard let version = probe.schemaVersion else { throw LedgerError.unreadableLedger("missing schemaVersion") }
        guard version <= LedgerDocument.currentSchemaVersion else {
            throw LedgerError.newerSchema(found: version, supported: LedgerDocument.currentSchemaVersion)
        }
        do {
            let document = try LedgerDocument.migrated(from: data, version: version)
            _ = try document.training.validated()
            if let profile = document.profile { _ = try validatedProfile(profile) }
            return document
        } catch {
            throw LedgerError.unreadableLedger(String(describing: error))
        }
    }

    static func validatedProfile(_ profile: LedgerProfile) throws -> LedgerProfile {
        guard profile.weightKg.isFinite, profile.weightKg > 0,
              Set(profile.weightEntries.map(\.day)).count == profile.weightEntries.count,
              profile.weightEntries.allSatisfy({ LedgerDay.isValid($0.day) && $0.kg.isFinite && $0.kg > 0 && $0.updatedAt.timeIntervalSince1970.isFinite }) else {
            throw LedgerError.invalidProfile("invalid logged weight")
        }
        // Decoding already reads a bad stored pace as nil; a write must not create one.
        guard profile.weeklyWeightChangeKg == nil
                || EnergyGoalTerms.validWeeklyChange(profile.weeklyWeightChangeKg, goal: profile.goal) != nil else {
            throw LedgerError.invalidProfile("invalid weekly pace")
        }
        var profile = profile
        profile.createdAt = profile.createdAt.map(LedgerCoding.truncatedToMilliseconds)
        profile.weightEntries = profile.weightEntries.map { var entry = $0; entry.updatedAt = LedgerCoding.truncatedToMilliseconds(entry.updatedAt); return entry }.sorted { $0.day < $1.day }
        return profile
    }

    static func validated(_ meal: LedgerMeal) throws -> LedgerMeal {
        guard !meal.id.isEmpty else { throw LedgerError.invalidMeal("missing id") }
        guard LedgerDay.isValid(meal.day) else { throw LedgerError.invalidMeal("\(meal.id) has invalid day \(meal.day)") }
        guard Set(meal.items.map(\.id)).count == meal.items.count else {
            throw LedgerError.invalidMeal("\(meal.id) has duplicate item ids")
        }
        let values = [meal.totals] + meal.items.flatMap { [$0.totals, $0.per100g] }
        let profiles = meal.items.flatMap { [$0.nutrientsPer100g, $0.nutrients].compactMap { $0 } }
        guard values.allSatisfy({ [$0.calories, $0.protein, $0.carbs, $0.fat].allSatisfy { $0.isFinite && $0 >= 0 } }),
              profiles.allSatisfy(isValid),
              meal.items.allSatisfy({ $0.grams.isFinite && $0.grams >= 0 && ($0.servingQuantity.map { $0.isFinite && $0 > 0 } ?? true) }) else {
            throw LedgerError.invalidMeal("\(meal.id) has invalid nutrition values")
        }
        if let photo = meal.photo {
            // `fileName` derives from these fields, so they must form one safe path component.
            let isHexDigest = photo.sha256.count == 64 && photo.sha256.allSatisfy { ("0"..."9").contains($0) || ("a"..."f").contains($0) }
            guard isHexDigest, photo.byteCount > 0, LedgerPhoto.supportedContentTypes.contains(photo.contentType) else {
                throw LedgerError.invalidMeal("\(meal.id) has invalid photo metadata")
            }
        }
        var meal = meal
        meal.createdAt = LedgerCoding.truncatedToMilliseconds(meal.createdAt)
        meal.updatedAt = LedgerCoding.truncatedToMilliseconds(meal.updatedAt)
        return meal
    }
}
