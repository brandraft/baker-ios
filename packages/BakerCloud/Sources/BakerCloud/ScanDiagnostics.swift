import Foundation

/// Deliberately closed vocabulary: never pass URLs, tokens, account IDs or error descriptions.
public enum ScanDiagnosticStage: String, Codable, Sendable {
    // Existing on-device reports may contain these historical authentication stages.
    case connection, registration, listener, browserPresentation, browserLoad, callbackWait
    case callbackValidation, tokenExchange, signatureValidation, claimsValidation, planPermission
    case credentialStorage, accountLoad, disconnect, browserDismissal, screenDeparture, userCancellation
    // Shared closed vocabulary for local app operations; never includes diary values.
    case scan, imageValidation, perception, nutritionCalculation, scanSave, backupExport, backupImport, ledgerOpen
}

public enum ScanDiagnosticOutcome: String, Codable, Sendable {
    case started, succeeded, failed, cancelled
}

public struct ScanDiagnosticFailure: Codable, Equatable, Sendable {
    public enum Code: String, Codable, Sendable {
        case cloud, accessDenied, stateMismatch, clientMismatch, invalidCallback, invalidIDToken
        case signInRequired, planUsageNotGranted, invalidClient, notEligible, usageLimitReached
        case temporarilyUnavailable, unsupportedCapability, refused, incomplete, invalidOutput
        case noVisionModel, unauthorized, http, network, secureStorage, onDevice, unknown
    }
    public let code: Code
    public let status: Int?
    public let detail: String?

    public init(_ error: Error) {
        var status: Int?
        var detail: String?
        let code: Code
        switch error {
        case let error as CloudScanError:
            code = .cloud
            detail = error.diagnosticCode
            if case let .http(value, _) = error { status = value }
        case is URLError: code = .network
        case let error as DiagnosticCodedError:
            code = .onDevice
            detail = error.diagnosticCode
        default: code = .unknown
        }
        self.code = code
        self.status = status
        self.detail = detail
    }
}

/// An error from another package that names its failure with a fixed code from a closed set,
/// never a description, so it can be recorded without leaking anything.
public protocol DiagnosticCodedError: Error {
    var diagnosticCode: String { get }
}

public struct ScanDiagnosticEvent: Codable, Sendable {
    public let attemptID: UUID
    public let timestamp: Date
    public let elapsedMilliseconds: Int
    public let stage: ScanDiagnosticStage
    public let outcome: ScanDiagnosticOutcome
    public let failure: ScanDiagnosticFailure?
}

/// An optional, synchronous, nonthrowing sink. Recording never changes operation outcomes.
/// A new ID identifies an operation, never a person or installation.
public struct ScanDiagnosticTrace: Sendable {
    private let attemptID = UUID()
    private let started = ProcessInfo.processInfo.systemUptime
    private let sink: @Sendable (ScanDiagnosticEvent) -> Void

    public init(sink: @escaping @Sendable (ScanDiagnosticEvent) -> Void = { _ in }) { self.sink = sink }

    public func record(_ stage: ScanDiagnosticStage, _ outcome: ScanDiagnosticOutcome, error: Error? = nil) {
        sink(ScanDiagnosticEvent(attemptID: attemptID, timestamp: Date(),
            elapsedMilliseconds: Int(max(0, ProcessInfo.processInfo.systemUptime - started) * 1_000),
            stage: stage, outcome: outcome, failure: error.map(ScanDiagnosticFailure.init)))
    }

    public func step<T>(_ stage: ScanDiagnosticStage, _ work: () async throws -> T) async throws -> T {
        record(stage, .started)
        do {
            let result = try await work()
            record(stage, .succeeded)
            return result
        } catch {
            let cancelled = Task.isCancelled || error is CancellationError
            record(stage, cancelled ? .cancelled : .failed, error: cancelled ? nil : error)
            throw error
        }
    }
}
