import Foundation
import BakerCloud

public enum PhotoAnalysisProvider: String, Codable, CaseIterable, Sendable {
    case apple
    case cloud

    public static func fromStored(_ value: String) -> Self? {
        value == "chatgpt" ? .cloud : Self(rawValue: value)
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let value = try container.decode(String.self)
        if let provider = Self.fromStored(value) { self = provider }
        else { throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unknown analysis provider") }
    }

    public var titleKey: String { self == .apple ? "scan.onDevice" : "settings.cloud" }
    public var sawKey: String { self == .apple ? "scan.appleSaw" : "v2.cloudSaw" }

    public var privacyTitleKey: String { self == .apple ? "camera.onPhone" : "settings.cloud" }

    /// Explicit screenshot providers never override a live session's preference.
    public static func forEntry(preference: Self?, appleAvailable: Bool, arguments: [String] = []) -> Self {
        #if DEBUG || BAKER_INTERNAL_DEV_ROUTES
        if let index = arguments.firstIndex(of: "-devScreen"), index + 1 < arguments.count,
           DevRouteParser.isSupportedScreenName(arguments[index + 1]) {
            if arguments.contains("-cloudPhotoAnalysis") { return .cloud }
            if arguments.contains("-applePhotoAnalysis") { return .apple }
        }
        #endif
        return resolve(preference: preference, appleAvailable: appleAvailable)
    }

    /// Single source of truth for effective photo/description analysis provider across Settings and Scan flows.
    /// Active baker+ subscribers default to Cloud Scan unless they explicitly chose Apple Intelligence.
    /// Treats `.unknown` subscription status conservatively (does not override a saved `.cloud` choice during launch refresh).
    public static func effective(
        preference: Self?,
        appleAvailable: Bool,
        subscriptionStatus: BakerPlusStatus?,
        arguments: [String] = []
    ) -> Self {
        if preference == nil, case .active = subscriptionStatus {
            return forEntry(preference: .cloud, appleAvailable: appleAvailable, arguments: arguments)
        }
        let demoteCloud = subscriptionStatus == .inactive && preference == .cloud && appleAvailable
        let adjusted: Self? = demoteCloud ? nil : preference
        return forEntry(preference: adjusted, appleAvailable: appleAvailable, arguments: arguments)
    }

    public static func resolve(preference: Self?, appleAvailable: Bool) -> Self {
        preference ?? (appleAvailable ? .apple : .cloud)
    }
}

/// Why Apple's on-device model could not answer. Nothing was uploaded. The raw values are the
/// closed vocabulary recorded in local diagnostics.
public enum OnDeviceAnalysisError: String, Error, Equatable, Sendable, DiagnosticCodedError {
    case unavailable
    case deviceNotEligible, appleIntelligenceNotEnabled, modelNotReady
    /// The system model on this device does not accept images.
    case noVision
    case unsupportedLanguage, guardrail, refusal, contextTooLarge, rateLimited, timeout
    case assetsUnavailable, unsupportedCapability
    case invalidResponse
    case other

    public var diagnosticCode: String { rawValue }

    /// The message a failed on-device analysis shows.
    public var messageKey: String {
        switch self {
        case .noVision, .unsupportedCapability: return "scan.appleNoVision"
        case .modelNotReady, .assetsUnavailable: return "scan.appleModelNotReady"
        case .unsupportedLanguage: return "scan.appleUnsupportedLanguage"
        default: return "scan.appleAnalysisFailed"
        }
    }
}

/// The values Settings prints at the end of its rows.
struct SettingsSummary: Equatable {
    let provider: String
    let backups: String
    static func diagnostics(_ diagnosticEvents: Int, l10n: BakerLocalization) -> String {
        diagnosticEvents == 0 ? l10n.text("s10.noEvents")
            : l10n.text(diagnosticEvents == 1 ? "s10.eventCountOne" : "s10.eventCount", values: ["count": NutritionFormatter().integer(diagnosticEvents)])
    }
    let version: String

    init(provider: PhotoAnalysisProvider, dailyCopies: Bool, version: String,
         l10n: BakerLocalization = BakerLocalization()) {
        self.provider = l10n.text(provider == .apple ? "settings.appleIntelligence" : "settings.cloud")
        backups = l10n.text(dailyCopies ? "s10.daily" : "s10.off")
        self.version = version
    }
}
