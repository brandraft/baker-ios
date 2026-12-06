import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct DiagnosticsUploadPayload: Codable, Equatable, Sendable {
    public static let maxNoteLength = 1000

    public let formatVersion: Int
    public let generatedAt: String
    public let appVersion: String
    public let build: String
    public let osVersion: String
    public let note: String?
    public let report: String

    public init(
        formatVersion: Int = 1,
        generatedAt: String,
        appVersion: String,
        build: String,
        osVersion: String,
        note: String? = nil,
        report: String
    ) {
        self.formatVersion = formatVersion
        self.generatedAt = generatedAt
        self.appVersion = appVersion
        self.build = build
        self.osVersion = osVersion
        let trimmed = note?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let trimmed, !trimmed.isEmpty {
            self.note = Self.clampNote(trimmed)
        } else {
            self.note = nil
        }
        self.report = report
    }

    /// Clamps to `maxNoteLength` UTF-16 code units to match the Worker's JavaScript `.length` check.
    public static func clampNote(_ value: String) -> String {
        guard value.utf16.count > maxNoteLength else { return value }
        var result = ""
        var units = 0
        for character in value {
            let step = character.utf16.count
            if units + step > maxNoteLength { break }
            result.append(character)
            units += step
        }
        return result
    }
}

public enum DiagnosticsUploadError: Error, Equatable, Sendable {
    case invalidInput
    case rateLimited
    case temporarilyUnavailable
    case http(status: Int)
}

public struct DiagnosticsUploadClient: Sendable {
    private struct ResponseBody: Decodable {
        let reportId: String
    }

    let baseURL: URL
    let transport: any CloudScanHTTPTransport

    public init(baseURL: URL, transport: any CloudScanHTTPTransport = URLSessionCloudScanTransport()) {
        self.baseURL = baseURL
        self.transport = transport
    }

    public func upload(_ payload: DiagnosticsUploadPayload) async throws -> String {
        guard !payload.report.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw DiagnosticsUploadError.invalidInput
        }
        var request = URLRequest(url: baseURL.appendingPathComponent("v1/diagnostics"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        request.httpBody = try encoder.encode(payload)

        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await transport.send(request)
        } catch {
            if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled {
                throw CancellationError()
            }
            throw DiagnosticsUploadError.temporarilyUnavailable
        }

        switch response.statusCode {
        case 200, 202:
            guard let decoded = try? JSONDecoder().decode(ResponseBody.self, from: data),
                  !decoded.reportId.isEmpty else {
                throw DiagnosticsUploadError.temporarilyUnavailable
            }
            return decoded.reportId
        case 400, 413:
            throw DiagnosticsUploadError.invalidInput
        case 429:
            throw DiagnosticsUploadError.rateLimited
        case 500...599:
            throw DiagnosticsUploadError.temporarilyUnavailable
        default:
            throw DiagnosticsUploadError.http(status: response.statusCode)
        }
    }
}
