import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import BakerCloud

final class DiagnosticsUploadClientTests: XCTestCase {
    struct Transport: CloudScanHTTPTransport {
        let status: Int
        let body: String
        let inspect: @Sendable (URLRequest) -> Void
        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            inspect(request)
            return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
    }

    func testUploadsReportAndReturnsReportId() async throws {
        let payload = DiagnosticsUploadPayload(
            generatedAt: "2026-12-05T13:00:00Z",
            appVersion: "1.0.0",
            build: "66",
            osVersion: "27.2.1",
            note: "  Test crash note  ",
            report: #"{"events":[]}"#
        )
        let client = DiagnosticsUploadClient(
            baseURL: URL(string: "https://example.com")!,
            transport: Transport(status: 202, body: #"{"reportId":"abc12345"}"#) { request in
                XCTAssertEqual(request.httpMethod, "POST")
                XCTAssertEqual(request.url?.path, "/v1/diagnostics")
                XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
                let decoded = try? JSONDecoder().decode(DiagnosticsUploadPayload.self, from: request.httpBody!)
                XCTAssertEqual(decoded?.note, "Test crash note")
                XCTAssertEqual(decoded?.build, "66")
            }
        )
        let reportId = try await client.upload(payload)
        XCTAssertEqual(reportId, "abc12345")
    }

    func testRejectsEmptyReportAndMapsHTTPFailures() async {
        let empty = DiagnosticsUploadPayload(
            generatedAt: "2026-12-05T13:00:00Z", appVersion: "1.0.0", build: "66", osVersion: "27.2.1", report: "   "
        )
        let neverSend = DiagnosticsUploadClient(
            baseURL: URL(string: "https://example.com")!,
            transport: Transport(status: 202, body: "") { _ in XCTFail("Should not send empty report") }
        )
        do {
            _ = try await neverSend.upload(empty)
            XCTFail("Expected invalidInput")
        } catch {
            XCTAssertEqual(error as? DiagnosticsUploadError, .invalidInput)
        }

        let valid = DiagnosticsUploadPayload(
            generatedAt: "2026-12-05T13:00:00Z", appVersion: "1.0.0", build: "66", osVersion: "27.2.1", report: "{}"
        )
        for (status, expected) in [(400, DiagnosticsUploadError.invalidInput), (429, .rateLimited), (503, .temporarilyUnavailable)] {
            let client = DiagnosticsUploadClient(
                baseURL: URL(string: "https://example.com")!,
                transport: Transport(status: status, body: "") { _ in }
            )
            do {
                _ = try await client.upload(valid)
                XCTFail("Expected failure for status \(status)")
            } catch {
                XCTAssertEqual(error as? DiagnosticsUploadError, expected)
            }
        }
    }
}
