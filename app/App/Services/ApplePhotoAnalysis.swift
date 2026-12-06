import Foundation
import BakerNutrition
import ImageIO
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Apple's on-device model, answering the same v3 direct-nutrition items contract as Cloud Scan
/// (`PerceptionPrompt`): food descriptions, grams, and estimated macros.
///
/// Photos need iOS 27's image-capable system model, which only an Xcode 27 SDK can
/// compile against; older SDK builds keep Cloud Scan and manual logging for photos and
/// cannot enable Apple photo analysis just by running on a newer OS. Typed
/// descriptions need only text generation, available from iOS 26 wherever Apple
/// Intelligence is ready. Nothing here ever uploads.
enum ApplePhotoAnalysis {
    static let modelName = "system-language-model"

    /// Photo analysis on this device. Cached: views read it in `body`, and asking the system
    /// model there on every evaluation costs the main thread (P1). `refreshAvailability()` reads
    /// it again at launch and on each return to the foreground.
    static var isAvailable: Bool { availability.photo }

    /// Reads both answers from the system model again.
    static func refreshAvailability() {
        let fresh = Availability(photo: livePhotoAvailable, text: liveTextAvailable)
        availabilityLock.withLock { cachedAvailability = fresh }
    }

    private struct Availability {
        let photo: Bool
        let text: Bool
    }

    private static let availabilityLock = NSLock()
    nonisolated(unsafe) private static var cachedAvailability: Availability?

    private static var availability: Availability {
        if let cached = availabilityLock.withLock({ cachedAvailability }) { return cached }
        refreshAvailability()
        return availabilityLock.withLock { cachedAvailability } ?? Availability(photo: false, text: false)
    }

    private static var livePhotoAvailable: Bool {
        #if DEBUG || BAKER_INTERNAL_DEV_ROUTES
        if devOverride { return true }
        #endif
        return photoUnavailableReason == nil
    }

    /// Why photo analysis can't run here, or nil when it can. The model must be ready and
    /// accept images: not every iOS 27 system model has the vision capability.
    static var photoUnavailableReason: OnDeviceAnalysisError? {
        #if DEBUG || BAKER_INTERNAL_DEV_ROUTES
        if devOverride { return nil }
        #endif
        #if compiler(>=6.4) && canImport(FoundationModels)
        if #available(iOS 27.0, *) {
            let model = SystemLanguageModel.default
            if let reason = unavailableReason(model.availability) { return reason }
            return model.capabilities.contains(.vision) ? nil : .noVision
        }
        #endif
        return .unavailable
    }

    /// Typed-description analysis on this device (cached with `isAvailable`).
    static var isTextAvailable: Bool { availability.text }

    private static var liveTextAvailable: Bool {
        #if DEBUG || BAKER_INTERNAL_DEV_ROUTES
        if devOverride { return true }
        #endif
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            return SystemLanguageModel.default.availability == .available
        }
        #endif
        return false
    }

    #if DEBUG || BAKER_INTERNAL_DEV_ROUTES
    /// Screenshot routes pass `-applePhotoAnalysis` to show the Apple provider over fixtures.
    private static var devOverride: Bool {
        DevLaunchArguments.parse(CommandLine.arguments) != nil && CommandLine.arguments.contains("-applePhotoAnalysis")
    }
    #endif

    static func perceive(_ input: PerceptionInput) async throws -> (PerceptionOutcome, String) {
        do {
            switch input {
            case let .photo(jpeg, scale): return (try await perceivePhoto(jpeg, scale: scale), modelName)
            case let .description(text): return (try await perceiveText(text), modelName)
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw code(for: error)
        }
    }

    #if canImport(FoundationModels)
    @available(iOS 26.0, *)
    private static func unavailableReason(_ availability: SystemLanguageModel.Availability) -> OnDeviceAnalysisError? {
        switch availability {
        case .available: return nil
        case .unavailable(.deviceNotEligible): return .deviceNotEligible
        case .unavailable(.appleIntelligenceNotEnabled): return .appleIntelligenceNotEnabled
        case .unavailable(.modelNotReady): return .modelNotReady
        case .unavailable: return .unavailable
        }
    }
    #endif

    /// Names a framework error with the closed vocabulary diagnostics may record.
    private static func code(for error: Error) -> OnDeviceAnalysisError {
        if let error = error as? OnDeviceAnalysisError { return error }
        #if compiler(>=6.4) && canImport(FoundationModels)
        if #available(iOS 27.0, *) {
            if let error = error as? LanguageModelError {
                switch error {
                case .contextSizeExceeded: return .contextTooLarge
                case .rateLimited: return .rateLimited
                case .guardrailViolation: return .guardrail
                case .refusal: return .refusal
                case .unsupportedCapability: return .unsupportedCapability
                case .unsupportedLanguageOrLocale: return .unsupportedLanguage
                case .timeout: return .timeout
                default: return .other
                }
            }
            if let error = error as? SystemLanguageModel.Error, case .assetsUnavailable = error { return .assetsUnavailable }
        }
        #endif
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *), let error = error as? LanguageModelSession.GenerationError {
            switch error {
            case .exceededContextWindowSize: return .contextTooLarge
            case .assetsUnavailable: return .assetsUnavailable
            case .guardrailViolation: return .guardrail
            case .unsupportedLanguageOrLocale: return .unsupportedLanguage
            case .rateLimited: return .rateLimited
            case .refusal: return .refusal
            case .decodingFailure: return .invalidResponse
            default: return .other
            }
        }
        #endif
        return .other
    }

    private static func perceivePhoto(_ jpeg: Data, scale: SceneScale?) async throws -> PerceptionOutcome {
        #if compiler(>=6.4) && canImport(FoundationModels)
        if #available(iOS 27.0, *) {
            if let reason = photoUnavailableReason { throw reason }
            guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                throw OnDeviceAnalysisError.invalidResponse
            }
            let response = try await session().respond(generating: AppleMealItems.self) {
                PerceptionPrompt.photoUserText(scale: scale)
                Attachment(image)
            }
            try Task.checkCancellation()
            return try response.content.outcome()
        }
        #endif
        throw OnDeviceAnalysisError.unavailable
    }

    private static func perceiveText(_ text: String) async throws -> PerceptionOutcome {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            guard isTextAvailable else { throw OnDeviceAnalysisError.unavailable }
            let response = try await session().respond(
                to: PerceptionPrompt.descriptionUserText(text), generating: AppleMealItems.self)
            try Task.checkCancellation()
            return try response.content.outcome()
        }
        #endif
        throw OnDeviceAnalysisError.unavailable
    }

    #if canImport(FoundationModels)
    @available(iOS 26.0, *)
    private static func session() -> LanguageModelSession {
        LanguageModelSession(instructions: PerceptionPrompt.instructions + """


        Use the supplied structured response instead of free-form JSON: set notFood to true \
        with no items only when there is no edible food or drink at all.
        """)
    }
    #endif
}

#if canImport(FoundationModels)
@available(iOS 26.0, *)
@Generable
private struct AppleMealItems {
    @Generable struct Item {
        @Guide(description: "Clear food description, e.g. \"cooked penne pasta\" or \"grilled skinless chicken thigh\". No quantities.")
        var description: String
        @Guide(description: "Best estimate of the grams eaten, above 0 and at most 2000.", .range(1...2000))
        var grams: Double
        @Guide(description: "An optional household measure such as \"1 cup\" or \"2 large\".")
        var household: String?
        @Guide(description: "Estimated total calories (kcal) for this item's grams.", .range(0...10000))
        var kcal: Double
        @Guide(description: "Estimated total protein in grams for this item.", .range(0...2000))
        var proteinGrams: Double
        @Guide(description: "Estimated total carbohydrates in grams for this item.", .range(0...2000))
        var carbGrams: Double
        @Guide(description: "Estimated total fat in grams for this item.", .range(0...2000))
        var fatGrams: Double
        @Guide(description: "Estimated total alcohol in grams for alcoholic drinks (0 for non-alcoholic items).", .range(0...2000))
        var alcoholGrams: Double
        @Guide(description: "How sure you are about the item and its amount.", .range(0...1))
        var confidence: Double
    }

    @Guide(description: "True only when there is no edible food or drink at all.")
    var notFood: Bool
    @Guide(description: "Physical plate/bowl scale anchor before estimating portions.")
    var plateScale: String
    @Guide(description: "Short name for the overall meal.")
    var dish: String
    @Guide(description: "Holistic total meal grams estimate before itemizing.", .range(0...20000))
    var totalGramsAnchor: Double
    @Guide(description: "Holistic total meal calories estimate before itemizing.", .range(0...50000))
    var totalKcalAnchor: Double
    @Guide(description: "Every distinct food and drink with combined grams and total nutrition; never duplicate the same food.")
    var items: [Item]

    /// Runs the shared validator, so Apple output meets exactly the contract Cloud Scan output meets.
    func outcome() throws -> PerceptionOutcome {
        if notFood && items.isEmpty { return .notFood }
        let json: BakerNutrition.JSONValue = .object([
            "dish": .string(dish),
            "items": .array(items.map { item in
            .object([
                "description": .string(item.description),
                "grams": .number(item.grams),
                "household": item.household.map(BakerNutrition.JSONValue.string) ?? .null,
                "kcal": .number(item.kcal),
                "protein_g": .number(item.proteinGrams),
                "carb_g": .number(item.carbGrams),
                "fat_g": .number(item.fatGrams),
                "alcohol_g": .number(item.alcoholGrams),
                "confidence": .number(item.confidence),
            ])
        })])
        do {
            return try Perception.outcome(json: json)
        } catch {
            throw OnDeviceAnalysisError.invalidResponse
        }
    }
}
#endif
