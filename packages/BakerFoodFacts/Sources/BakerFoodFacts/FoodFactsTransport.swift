import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Sends one request. Implementations throw `FoodFactsError` for transport failures.
public protocol FoodFactsTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

/// Why a lookup could not answer. Every case leaves the user a label scan or manual entry.
public enum FoodFactsError: Error, Equatable, Sendable {
    /// No connection.
    case offline
    /// No answer within the timeout.
    case timedOut
    /// HTTP 429: Open Food Facts asks clients to slow down.
    case rateLimited
    /// A server error or an unexpected status.
    case unavailable(status: Int?)
    /// A 200 whose body is not the expected JSON.
    case invalidResponse
}

/// URLSession with a short timeout, no cookies and no cache: a lookup either answers quickly
/// or the user moves on to a label scan.
public struct URLSessionFoodFactsTransport: FoodFactsTransport {
    public static let defaultTimeout: TimeInterval = 8
    private let session: URLSession

    public init(timeout: TimeInterval = Self.defaultTimeout) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout
        #if !canImport(FoundationNetworking)
        configuration.waitsForConnectivity = false
        #endif
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        session = URLSession(configuration: configuration)
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError {
            throw Self.map(error)
        } catch {
            throw FoodFactsError.unavailable(status: nil)
        }
        guard let http = response as? HTTPURLResponse else { throw FoodFactsError.invalidResponse }
        return (data, http)
    }

    static func map(_ error: URLError) -> FoodFactsError {
        switch error.code {
        case .timedOut:
            return .timedOut
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff,
             .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed:
            return .offline
        default:
            return .unavailable(status: nil)
        }
    }
}
