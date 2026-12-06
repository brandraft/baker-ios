import Foundation
import XCTest
import BakerCloud
@testable import BakerCore

final class LocalDiagnosticsStoreTests: XCTestCase {
    private func temporaryDirectory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    }

    func testReportsSurviveRestartAreBoundedAndCanBeCleared() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = LocalDiagnosticsStore(directory: directory)
        let trace = store.trace()
        for _ in 0..<230 { trace.record(.callbackWait, .started) }
        let restored = LocalDiagnosticsStore(directory: directory)
        let report = try json(restored)
        XCTAssertEqual((report["events"] as? [Any])?.count, LocalDiagnosticsStore.maximumEvents)
        XCTAssertEqual(report["persistenceAvailable"] as? Bool, true)
        let file = directory.appendingPathComponent("events.json")
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        #if os(macOS) || os(iOS)
        XCTAssertEqual(try directory.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
        #endif
        restored.clear()
        XCTAssertEqual((try json(LocalDiagnosticsStore(directory: directory))["events"] as? [Any])?.count, 0)
    }

    func testExpiryAndCorruptFileRecovery() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = LocalDiagnosticsStore(directory: directory)
        store.trace().record(.connection, .started)
        let future = Date().addingTimeInterval(LocalDiagnosticsStore.retention + 60)
        let expired = LocalDiagnosticsStore(directory: directory, now: { future })
        XCTAssertEqual((try json(expired)["events"] as? [Any])?.count, 0)
        try Data("invalid private data".utf8).write(to: directory.appendingPathComponent("events.json"))
        let recovered = LocalDiagnosticsStore(directory: directory)
        recovered.trace().record(.connection, .started)
        XCTAssertFalse(try recovered.report().contains("private data"))
        XCTAssertEqual((try json(recovered)["events"] as? [Any])?.count, 1)
    }

    func testStorageFailureDoesNotLoseInMemoryDiagnostics() throws {
        let file = temporaryDirectory()
        try Data().write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let store = LocalDiagnosticsStore(directory: file)
        store.trace().record(.connection, .failed, error: URLError(.notConnectedToInternet))
        let report = try json(store)
        XCTAssertEqual(report["persistenceAvailable"] as? Bool, false)
        XCTAssertEqual((report["events"] as? [Any])?.count, 1)
    }

    func testErrorDescriptionsAndUnrecognizedProviderFieldsNeverEnterReport() throws {
        let store = LocalDiagnosticsStore(directory: nil)
        let secret = "test-secret-token-email@example.com-http://127.0.0.1/?code=private"
        for error in [CloudScanError.http(status: 400, code: secret)] {
            store.trace().record(.connection, .failed, error: error)
        }
        store.trace().record(.connection, .failed, error: NSError(domain: secret, code: 123, userInfo: [NSLocalizedDescriptionKey: secret]))
        let report = try store.report()
        XCTAssertFalse(report.contains(secret))
        XCTAssertFalse(report.contains("private"))
        XCTAssertTrue(report.contains("400"))
        XCTAssertTrue(report.contains("unknown"))
    }

    func testCompactReportRespectsCharacterCap() throws {
        let store = LocalDiagnosticsStore(directory: nil)
        let trace = store.trace()
        for _ in 0..<200 { trace.record(.scan, .failed, error: URLError(.timedOut)) }
        let full = try store.compactReport(maxCharacters: 90_000)
        XCTAssertLessThanOrEqual(full.count, 90_000)
        XCTAssertNotNil(try JSONSerialization.jsonObject(with: Data(full.utf8)) as? [String: Any])
        let trimmed = try store.compactReport(maxCharacters: 5_000)
        XCTAssertLessThanOrEqual(trimmed.count, 5_000)
        XCTAssertNotNil(try JSONSerialization.jsonObject(with: Data(trimmed.utf8)) as? [String: Any])
    }

    private func json(_ store: LocalDiagnosticsStore) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(store.report().utf8)) as? [String: Any])
    }
}
