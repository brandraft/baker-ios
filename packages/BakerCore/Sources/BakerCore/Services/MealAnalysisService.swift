import Foundation
import BakerCloud
import BakerNutrition

/// A model's reading of one meal photo or typed description: food descriptions, gram estimates,
/// and direct macro estimates. Review lets the user adjust weights or swap to food-bank entries;
/// nothing is saved until the user saves the review.
public struct MealAnalysis: Equatable, Identifiable, Sendable {
    public enum Source: String, Equatable, Sendable {
        case photo
        case description
    }

    public var id: String
    public var source: Source
    public var items: [PerceivedItem]
    /// Short meal title supplied by v3 perception (e.g. "French toast"), if present.
    public var dish: String?
    public var provider: PhotoAnalysisProvider
    /// The provider's model, e.g. `system-language-model` or a Cloud Scan model slug.
    public var model: String
    public var promptSchemaVersion: String
    /// The JPEG that was analysed, stored with the meal on save. Nil for descriptions.
    public var photo: Data?
    /// What the user typed. Nil for photos.
    public var text: String?
    public var createdAt: Date

    public init(id: String = UUID().uuidString.lowercased(), source: Source, items: [PerceivedItem],
                dish: String? = nil,
                provider: PhotoAnalysisProvider, model: String, promptSchemaVersion: String = PerceptionPrompt.schemaVersion,
                photo: Data? = nil, text: String? = nil, createdAt: Date = Date()) {
        self.id = id
        self.source = source
        self.items = items
        self.dish = dish
        self.provider = provider
        self.model = model
        self.promptSchemaVersion = promptSchemaVersion
        self.photo = photo
        self.text = text
        self.createdAt = createdAt
    }

    /// `apple/system-language-model`, `cloud/<model>`: kept on the meal for the user's records.
    public var perceptionModel: String { "\(provider.rawValue)/\(model)" }
}

public enum MealAnalysisError: Error, Equatable, Sendable {
    /// The model found no food or drink.
    case notFood
    /// The photo or text failed local validation; nothing was sent.
    case invalidInput
}

public protocol MealAnalyzing: Sendable {
    func analyze(_ input: PerceptionInput, provider: PhotoAnalysisProvider) async throws -> MealAnalysis
}

/// Runs one analysis at a time on the provider the user chose. Apple's model runs on the
/// device; Cloud Scan requires an active baker+ subscription and one-time user consent.
/// A failed local analysis never falls back to Cloud Scan.
public actor MealAnalysisService: MealAnalyzing {
    /// Returns the validated outcome and the model that produced it.
    public typealias Perceive = @Sendable (PerceptionInput) async throws -> (PerceptionOutcome, String)

    private let apple: Perceive
    private let cloud: Perceive
    private let diagnostics: LocalDiagnosticsStore
    private let now: @Sendable () -> Date
    private var analyzing = false

    public init(apple: @escaping Perceive, cloud: @escaping Perceive,
                diagnostics: LocalDiagnosticsStore = .shared, now: @escaping @Sendable () -> Date = { Date() }) {
        self.apple = apple
        self.cloud = cloud
        self.diagnostics = diagnostics
        self.now = now
    }

    public func analyze(_ input: PerceptionInput, provider: PhotoAnalysisProvider) async throws -> MealAnalysis {
        let trace = diagnostics.trace()
        trace.record(.scan, .started)
        do {
            let analysis = try await analyze(input, provider: provider, trace: trace)
            trace.record(.scan, .succeeded)
            return analysis
        } catch {
            let cancelled = Task.isCancelled || error is CancellationError
            trace.record(.scan, cancelled ? .cancelled : .failed, error: cancelled ? nil : error)
            throw error
        }
    }

    private func analyze(_ input: PerceptionInput, provider: PhotoAnalysisProvider, trace: ScanDiagnosticTrace) async throws -> MealAnalysis {
        guard !analyzing else { throw CloudScanError.temporarilyUnavailable }
        trace.record(.imageValidation, .started)
        guard let validated = Self.validated(input) else {
            trace.record(.imageValidation, .failed, error: MealAnalysisError.invalidInput)
            throw MealAnalysisError.invalidInput
        }
        trace.record(.imageValidation, .succeeded)
        analyzing = true
        defer { analyzing = false }
        let perceive = provider == .apple ? apple : cloud
        let (outcome, model) = try await trace.step(.perception) { try await perceive(validated) }
        try Task.checkCancellation()
        guard case let .items(items, dish) = outcome else { throw MealAnalysisError.notFood }
        switch validated {
        case let .photo(jpeg, _):
            return MealAnalysis(source: .photo, items: items, dish: dish, provider: provider, model: model, photo: jpeg, createdAt: now())
        case let .description(text):
            return MealAnalysis(source: .description, items: items, dish: dish, provider: provider, model: model, text: text, createdAt: now())
        }
    }

    /// A JPEG of at most 1 MB (with optional valid depth scale), or 1…500 characters of text after trimming.
    static func validated(_ input: PerceptionInput) -> PerceptionInput? {
        switch input {
        case let .photo(jpeg, scale):
            guard !jpeg.isEmpty, jpeg.count <= 1_000_000, jpeg.starts(with: [0xff, 0xd8, 0xff]) else { return nil }
            let validScale = scale?.isValid == true ? scale : nil
            return .photo(jpeg, scale: validScale)
        case let .description(text):
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, trimmed.count <= PerceptionInput.maxDescriptionLength else { return nil }
            return .description(trimmed)
        }
    }
}

public enum CloudScanMessage {
    public static func key(for error: Error) -> String {
        if error as? MealAnalysisError == .notFood { return "scan.cloudNotFood" }
        switch error as? CloudScanError {
        case .notFood: return "scan.cloudNotFood"
        case .subscriptionRequired: return "scan.cloudConnectFirst"
        case .unauthorized: return "scan.cloudUnauthorized"
        case .rateLimited: return "scan.cloudLimit"
        case .notConfigured: return "scan.analysisUnavailableMessage"
        default: return "scan.analysisFailedMessage"
        }
    }
}
