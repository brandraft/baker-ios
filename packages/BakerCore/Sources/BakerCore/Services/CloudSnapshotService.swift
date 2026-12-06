import Foundation
import BakerLedger

/// Daily `.bakerbackup` copies in the app's own iCloud Drive folder, written only after the
/// user turns them on. Every device signed in to the same Apple Account shares that folder,
/// so each installation writes, prunes and dates only its own subfolder. One file per day,
/// the newest `keep` days kept; restoring is the ordinary import, which merges.
public struct CloudSnapshotService: Sendable {
    public static let keep = 7
    /// Copies are named "baker <day>". Copies written before the rename to baker start with
    /// "Sorati "; they count toward the kept days and are pruned like the rest.
    static let namePrefix = "baker "
    static let legacyNamePrefixes = ["Sorati "]
    /// Leaving the app writes at most one copy per this interval.
    public static let interval: TimeInterval = 60 * 60

    public enum Outcome: Equatable, Sendable {
        case written(Date)
        case notDue
        /// iCloud Drive is off, signed out, or the build lacks the iCloud entitlement.
        case unavailable
    }

    private let backups: LocalLedgerBackupService
    private let root: @Sendable () -> URL?
    private let device: String
    private let now: @Sendable () -> Date

    public init(
        backups: LocalLedgerBackupService,
        device: String,
        root: @escaping @Sendable () -> URL? = { CloudSnapshotService.iCloudFolder() },
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.backups = backups
        self.root = root
        self.device = device
        self.now = now
    }

    /// `Documents/Backups` in the app's ubiquity container, shown in Files as iCloud Drive ›
    /// baker › Backups. The first lookup can block, so callers stay off the main actor.
    public static func iCloudFolder() -> URL? {
        FileManager.default.url(forUbiquityContainerIdentifier: nil)?
            .appendingPathComponent("Documents", isDirectory: true)
            .appendingPathComponent("Backups", isDirectory: true)
    }

    /// This installation's subfolder, e.g. Backups › iPhone 1A2B3C4D-….
    private func folder() -> URL? {
        root()?.appendingPathComponent(device, isDirectory: true)
    }

    /// The newest copy's date, or nil when there is none or iCloud is unavailable.
    public func latest() async -> Date? {
        folder().flatMap { snapshots(in: $0).first?.date }
    }

    public func savedDays() async -> Set<String> {
        guard let folder = folder() else { return [] }
        return Set(snapshots(in: folder).map(\.day))
    }

    public func isAvailable() async -> Bool { folder() != nil }

    /// Writes today's copy, replacing an earlier one from the same day, unless one was
    /// written within `interval` and `force` is false.
    public func snapshot(settings: AppSettings?, force: Bool = false) async throws -> Outcome {
        guard let folder = folder() else { return .unavailable }
        let date = now()
        if !force, let last = snapshots(in: folder).first?.date, date.timeIntervalSince(last) < Self.interval {
            return .notDue
        }
        let exported = try await backups.exportBackup(settings: settings)
        defer { try? FileManager.default.removeItem(at: exported) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = folder.appendingPathComponent("\(Self.namePrefix)\(LedgerDay.string(for: date)).\(LedgerArchive.fileExtension)")
        try coordinated(writing: target) { url in
            if FileManager.default.fileExists(atPath: url.path) {
                _ = try FileManager.default.replaceItemAt(url, withItemAt: exported)
            } else {
                try FileManager.default.copyItem(at: exported, to: url)
            }
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        }
        // Keep one copy per day for the newest `keep` days. A day can hold two copies only
        // when a pre-rename copy shares it; the current name sorts first and wins.
        var days = Set<String>()
        for copy in snapshots(in: folder) {
            if days.insert(copy.day).inserted, days.count <= Self.keep { continue }
            try? coordinated(writing: copy.url, options: .forDeleting) { try FileManager.default.removeItem(at: $0) }
        }
        return .written(date)
    }

    /// Copies newest first. Names carry the day, so they sort without reading dates twice.
    /// On a shared day the current name comes before a pre-rename one.
    private func snapshots(in folder: URL) -> [(url: URL, date: Date, day: String)] {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.contentModificationDateKey], options: .skipsHiddenFiles)) ?? []
        return files
            .compactMap { url -> (url: URL, day: String, legacy: Bool)? in
                guard url.pathExtension == LedgerArchive.fileExtension else { return nil }
                let name = url.deletingPathExtension().lastPathComponent
                if name.hasPrefix(Self.namePrefix) { return (url, String(name.dropFirst(Self.namePrefix.count)), false) }
                guard let prefix = Self.legacyNamePrefixes.first(where: { name.hasPrefix($0) }) else { return nil }
                return (url, String(name.dropFirst(prefix.count)), true)
            }
            .sorted { $0.day != $1.day ? $0.day > $1.day : !$0.legacy && $1.legacy }
            .map { copy in
                let date = (try? copy.url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return (copy.url, date, copy.day)
            }
    }

    private func coordinated(
        writing url: URL, options: NSFileCoordinator.WritingOptions = .forReplacing, _ body: (URL) throws -> Void
    ) throws {
        var coordinationError: NSError?
        var bodyError: (any Error)?
        NSFileCoordinator().coordinate(writingItemAt: url, options: options, error: &coordinationError) { url in
            do { try body(url) } catch { bodyError = error }
        }
        if let error = coordinationError ?? bodyError { throw error }
    }
}

/// What turning on the daily copy leads to. The Backups page shows one inline note at most,
/// and its switch shows whether copies are really on.
public enum DailyCopyResult: Equatable, Sendable {
    /// Today's copy was written (or wasn't due); copies stay on with no note.
    case on
    /// No iCloud Drive (off, signed out, or no entitlement): the switch goes back off and the
    /// note says how to turn iCloud Drive on.
    case unavailable
    /// The copy failed to write: copies stay on, the next one retries, and the note says so.
    case failed

    public var keepsCopiesOn: Bool { self != .unavailable }

    public var noteKey: String? {
        switch self {
        case .on: return nil
        case .unavailable: return "settings.iCloudUnavailable"
        case .failed: return "settings.iCloudCopyFailed"
        }
    }

    /// Turns copies on: checks for iCloud Drive first, then writes today's copy.
    public static func turnOn(_ service: CloudSnapshotService, settings: AppSettings?) async -> DailyCopyResult {
        guard await service.isAvailable() else { return .unavailable }
        return await write(service, settings: settings)
    }

    /// Writes today's copy once iCloud Drive is known to be there.
    public static func write(_ service: CloudSnapshotService, settings: AppSettings?) async -> DailyCopyResult {
        do {
            return try await service.snapshot(settings: settings, force: true) == .unavailable ? .unavailable : .on
        } catch {
            return .failed
        }
    }
}
