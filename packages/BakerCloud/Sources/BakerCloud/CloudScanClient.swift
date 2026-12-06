import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import BakerNutrition

public protocol CloudScanHTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

public final class URLSessionCloudScanTransport: CloudScanHTTPTransport, @unchecked Sendable {
    private final class RedirectDelegate: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
    private let session: URLSession
    public init(requestTimeout: TimeInterval = 30, resourceTimeout: TimeInterval = 60) {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.timeoutIntervalForRequest = requestTimeout
        config.timeoutIntervalForResource = resourceTimeout
        session = URLSession(configuration: config, delegate: RedirectDelegate(), delegateQueue: nil)
    }
    deinit { session.finishTasksAndInvalidate() }
    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw CloudScanError.temporarilyUnavailable }
        return (data, http)
    }
}

public protocol CloudScanTokenProviding: Sendable {
    func signedTransaction() async throws -> String?
}

public enum CloudScanError: Error, Equatable, Sendable, DiagnosticCodedError {
    case subscriptionRequired, unauthorized, rateLimited, notFood, invalidInput, notConfigured, temporarilyUnavailable, invalidOutput
    case http(status: Int, code: String?)

    public var diagnosticCode: String {
        switch self {
        case .subscriptionRequired: return "subscriptionRequired"
        case .unauthorized: return "unauthorized"
        case .rateLimited: return "rateLimited"
        case .notFood: return "notFood"
        case .invalidInput: return "invalidInput"
        case .notConfigured: return "notConfigured"
        case .temporarilyUnavailable: return "temporarilyUnavailable"
        case .invalidOutput: return "invalidOutput"
        case .http: return "http"
        }
    }
}

public struct CloudScanClient: Sendable {
    public struct Result: Equatable, Sendable {
        public let outcome: PerceptionOutcome
        public let model: String
        public init(outcome: PerceptionOutcome, model: String) {
            self.outcome = outcome
            self.model = model
        }
    }

    let baseURL: URL
    let tokens: any CloudScanTokenProviding
    let transport: any CloudScanHTTPTransport
    public init(baseURL: URL, tokens: any CloudScanTokenProviding, transport: any CloudScanHTTPTransport = URLSessionCloudScanTransport()) {
        self.baseURL = baseURL
        self.tokens = tokens
        self.transport = transport
    }

    private struct ScanRequest: Encodable {
        var promptSchemaVersion: String
        var photo: String?
        var sceneScale: SceneScale?
        var description: String?
    }

    public func perceive(_ input: PerceptionInput) async throws -> Result {
        var payload = ScanRequest(promptSchemaVersion: PerceptionPrompt.schemaVersion)
        switch input {
        case let .photo(jpeg, scale):
            guard jpeg.starts(with: [0xff, 0xd8, 0xff]), jpeg.count <= 1_000_000 else { throw CloudScanError.invalidInput }
            payload.photo = jpeg.base64EncodedString()
            if let scale, scale.isValid {
                payload.sceneScale = scale
            }
        case .description(let words):
            let text = words.trimmingCharacters(in: .whitespacesAndNewlines)
            guard (1...PerceptionInput.maxDescriptionLength).contains(text.count) else { throw CloudScanError.invalidInput }
            payload.description = text
        }
        guard let token = try await tokens.signedTransaction(), !token.isEmpty else { throw CloudScanError.subscriptionRequired }
        var request = URLRequest(url: baseURL.appendingPathComponent("v1/scan"))
        request.httpMethod = "POST"
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        request.httpBody = try encoder.encode(payload)
        let data: Data
        let response: HTTPURLResponse
        do { (data, response) = try await transport.send(request) }
        catch {
            if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled { throw CancellationError() }
            throw CloudScanError.temporarilyUnavailable
        }
        switch response.statusCode {
        case 200:
            guard let outcome = try? Perception.outcome(data: data) else { throw CloudScanError.invalidOutput }
            guard outcome != .notFood else { throw CloudScanError.notFood }
            let headerModel = response.value(forHTTPHeaderField: "x-baker-model")?.trimmingCharacters(in: .whitespacesAndNewlines)
            return Result(outcome: outcome, model: (headerModel?.isEmpty == false ? headerModel! : "cloud"))
        case 400, 413: throw CloudScanError.invalidInput
        case 401: throw CloudScanError.unauthorized
        case 402: throw CloudScanError.subscriptionRequired
        case 422: throw CloudScanError.invalidOutput
        case 429: throw CloudScanError.rateLimited
        case 500...599: throw CloudScanError.temporarilyUnavailable
        default: throw CloudScanError.http(status: response.statusCode, code: nil)
        }
    }
}
