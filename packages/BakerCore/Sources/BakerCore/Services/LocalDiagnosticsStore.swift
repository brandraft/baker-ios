import Foundation
import BakerCloud

/// Small, independent diagnostic journal. No diary content, identity, arbitrary messages or network sink.
/// Writes are atomic and best-effort; a storage failure leaves an in-memory report available.
public final class LocalDiagnosticsStore: @unchecked Sendable {
    public static let shared = LocalDiagnosticsStore(directory: FileManager.default.urls(
        for: .applicationSupportDirectory, in: .userDomainMask).first?.appendingPathComponent("BakerDiagnostics", isDirectory: true))
    public static let maximumEvents = 200
    public static let retention: TimeInterval = 7 * 24 * 60 * 60
    private let lock = NSLock()
    private let directory: URL?
    private let now: @Sendable () -> Date
    private var records: [Record] = []
    private var persistenceAvailable = true
    private let environment: Environment

    private struct Environment: Codable {
        let appVersion: String
        let build: String
        let osVersion: String
    }
    private struct Record: Codable {
        let environment: Environment
        let event: ScanDiagnosticEvent
    }
    private struct Report: Codable {
        let formatVersion: Int
        let generatedAt: Date
        let persistenceAvailable: Bool
        let events: [Record]
    }

    public init(directory: URL?, now: @escaping @Sendable () -> Date = { Date() }) {
        self.directory = directory
        self.now = now
        let version = ProcessInfo.processInfo.operatingSystemVersion
        environment = Environment(appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "development",
            build: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "development",
            osVersion: "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)")
        if let file = directory?.appendingPathComponent("events.json") {
            do {
                if FileManager.default.fileExists(atPath: file.path) {
                    let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                    guard size <= 256_000 else { persist(); return }
                    records = Array(try JSONDecoder().decode([Record].self, from: Data(contentsOf: file)).suffix(Self.maximumEvents))
                }
            } catch { persistenceAvailable = false }
        }
        prune()
        persist()
    }

    public var eventCount: Int {
        lock.lock()
        defer { lock.unlock() }
        prune()
        return records.count
    }

    public func trace() -> ScanDiagnosticTrace {
        ScanDiagnosticTrace { [self] in record($0) }
    }

    public func record(_ event: ScanDiagnosticEvent) {
        lock.lock()
        defer { lock.unlock() }
        records.append(Record(environment: environment, event: event))
        prune()
        persist()
    }

    public func report() throws -> String {
        lock.lock()
        defer { lock.unlock() }
        prune()
        persist()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(Report(formatVersion: 1, generatedAt: now(), persistenceAvailable: persistenceAvailable, events: records))
        return String(decoding: data, as: UTF8.self)
    }

    /// Compact JSON for upload, trimming oldest events if needed to stay safely below the server cap.
    public func compactReport(maxCharacters: Int = 90_000) throws -> String {
        lock.lock()
        defer { lock.unlock() }
        prune()
        persist()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        var slice = records
        while true {
            let data = try encoder.encode(Report(formatVersion: 1, generatedAt: now(), persistenceAvailable: persistenceAvailable, events: slice))
            let text = String(decoding: data, as: UTF8.self)
            if text.count <= maxCharacters || slice.isEmpty { return text }
            let drop = max(1, slice.count / 4)
            slice = Array(slice.dropFirst(drop))
        }
    }

    public func clear() {
        lock.lock()
        defer { lock.unlock() }
        records.removeAll()
        persist()
    }

    private func prune() {
        records = Array(records.filter { $0.event.timestamp >= now().addingTimeInterval(-Self.retention) }.suffix(Self.maximumEvents))
    }

    private func persist() {
        guard var directory else { persistenceAvailable = false; return }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                     attributes: [.posixPermissions: 0o700])
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try directory.setResourceValues(values)
            let data = try JSONEncoder().encode(records)
            let file = directory.appendingPathComponent("events.json")
            #if os(iOS)
            try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            #else
            try data.write(to: file, options: .atomic)
            #endif
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
            persistenceAvailable = true
        } catch { persistenceAvailable = false }
    }
}
