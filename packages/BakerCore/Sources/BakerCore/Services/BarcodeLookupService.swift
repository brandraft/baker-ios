import Foundation
import BakerFoodFacts
import BakerLedger
import BakerNutrition

/// What a barcode turned up, in lookup order.
public enum BarcodeLookupResult: Equatable, Sendable {
    /// A food the user already saved for this barcode (from Open Food Facts or a label).
    case saved(Food)
    /// Open Food Facts has the product with energy and the three macros: confirm, then log.
    case found(FoodFactsProduct)
    /// Open Food Facts has the product but not enough numbers: complete it from the label.
    case incomplete(FoodFactsProduct)
    /// Open Food Facts does not know the barcode: scan the label.
    case notFound
    /// No answer; the label scan and typed entry still work.
    case failed(BarcodeLookupFailure)
}

public enum BarcodeLookupFailure: String, Equatable, Sendable {
    case offline, timedOut, rateLimited, unavailable

    init(_ error: Error) {
        switch error as? FoodFactsError {
        case .offline?: self = .offline
        case .timedOut?: self = .timedOut
        case .rateLimited?: self = .rateLimited
        default: self = .unavailable
        }
    }
}

/// Barcode lookups: the user's own foods first, then baker's barcode database (with Open Food Facts
/// fallback), then the label. Saving stores the food in the diary keyed by barcode so repeat scans
/// work offline, and anonymously uploads newly created/label-scanned barcoded foods in the background.
public struct BarcodeLookupService: Sendable {
    public typealias RemoteLookup = @Sendable (GTIN) async throws -> FoodFactsLookup
    public typealias RemoteContribute = @Sendable (GTIN, BarcodeFoodSubmission) async -> Void

    private let foods: FoodBankMealService
    private let remote: RemoteLookup
    private let contribute: RemoteContribute
    private let now: @Sendable () -> Date

    public init(
        foods: FoodBankMealService,
        remote: @escaping RemoteLookup,
        contribute: @escaping RemoteContribute = { _, _ in },
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.foods = foods
        self.remote = remote
        self.contribute = contribute
        self.now = now
    }

    /// Open Food Facts over URLSession with the app version in the User-Agent.
    public static func openFoodFacts(appVersion: String, transport: FoodFactsTransport = URLSessionFoodFactsTransport()) -> RemoteLookup {
        let client = OpenFoodFactsClient(transport: transport, appVersion: appVersion)
        return { try await client.lookup($0) }
    }

    /// baker's Cloudflare barcode database (`/v1/barcode/{gtin}`), falling back directly to Open Food
    /// Facts only if the Worker is unavailable or rate-limited (never when offline).
    public static func bakerDatabase(
        baseURL: URL,
        appVersion: String,
        transport: FoodFactsTransport = URLSessionFoodFactsTransport(),
        fallbackToOpenFoodFacts: Bool = true
    ) -> RemoteLookup {
        let primary = BakerBarcodeClient(baseURL: baseURL, appVersion: appVersion, transport: transport)
        let fallback = OpenFoodFactsClient(transport: transport, appVersion: appVersion)
        return { gtin in
            do {
                return try await primary.lookup(gtin)
            } catch let error as FoodFactsError {
                guard fallbackToOpenFoodFacts else { throw error }
                switch error {
                case .unavailable, .rateLimited, .invalidResponse:
                    return try await fallback.lookup(gtin)
                default:
                    throw error
                }
            }
        }
    }

    /// Best-effort background upload of user-created / label-scanned barcoded foods to baker's DB.
    public static func bakerContributor(
        baseURL: URL,
        appVersion: String,
        transport: FoodFactsTransport = URLSessionFoodFactsTransport()
    ) -> RemoteContribute {
        let client = BakerBarcodeClient(baseURL: baseURL, appVersion: appVersion, transport: transport)
        return { gtin, submission in
            _ = try? await client.contribute(gtin: gtin, submission: submission)
        }
    }

    public func lookup(_ gtin: GTIN, willRequestRemote: @MainActor @Sendable () -> Void = {}) async -> BarcodeLookupResult {
        if let saved = try? await foods.customFood(barcode: gtin.value) {
            return .saved(FoodLibrary.food(saved))
        }
        await willRequestRemote()
        do {
            switch try await remote(gtin) {
            case .notFound:
                return .notFound
            case let .found(product):
                return product.isComplete ? .found(product) : .incomplete(product)
            }
        } catch {
            return .failed(BarcodeLookupFailure(error))
        }
    }

    /// Saves a confirmed barcode product locally and returns it as a food.
    public func save(_ product: FoodFactsProduct) async throws -> Food {
        guard let name = product.name, product.isComplete else { throw FoodBankMealError.invalidSelection }
        let date = now()
        let isOFF = product.source == .openFoodFacts
        let food = LedgerFood(
            id: isOFF ? "off:\(product.gtin.value)" : "custom:barcode-\(product.gtin.value)",
            name: name,
            brand: product.brand,
            barcode: product.gtin.value,
            source: isOFF ? .openFoodFacts : .user,
            nutrients: product.nutrients,
            portions: product.portions,
            createdAt: date,
            updatedAt: date
        )
        return FoodLibrary.food(try await foods.saveCustomFood(food))
    }

    /// Saves a confirmed form (label scan or typed) as a `custom:` food, and anonymously
    /// contributes barcoded foods to baker's barcode database in the background.
    public func save(_ draft: CustomFoodDraft) async throws -> Food {
        guard let food = draft.ledgerFood(now: now()) else { throw FoodBankMealError.invalidSelection }
        let saved = try await foods.saveCustomFood(food)
        if draft.isNewIndependentBarcodedFood, draft.shareProductInfo, let gtin = draft.barcode {
            let portion = saved.portions.first { $0 != .hundredGrams }
            let unit = draft.isLiquid ? "ml" : "g"
            let servingText: String? = portion.map { p in
                let amount = p.grams.rounded() == p.grams ? String(Int(p.grams)) : String(format: "%.1f", p.grams)
                return p.label.isEmpty ? "\(amount) \(unit)" : "\(p.label) (\(amount) \(unit))"
            }
            let submission = BarcodeFoodSubmission(
                name: saved.name,
                brand: saved.brand,
                servingText: servingText,
                servingGrams: portion?.grams,
                isLiquid: draft.isLiquid,
                nutrients: saved.nutrients
            )
            let contributor = contribute
            Task.detached(priority: .utility) {
                await contributor(gtin, submission)
            }
        }
        return FoodLibrary.food(saved)
    }
}

/// The barcode screen: a typed or scanned code, the lookup and its result.
@MainActor @Observable
public final class BarcodeLookupModel {
    public enum State: Equatable, Sendable {
        case idle
        /// What was typed is not a valid EAN-13, EAN-8, UPC-A or UPC-E.
        case invalidCode
        case looking(GTIN)
        case result(GTIN, BarcodeLookupResult)

        public var lookupFailed: Bool {
            if case .result(_, .failed) = self { return true }
            return false
        }
    }

    /// True once this lookup asked Open Food Facts (the user's saved foods did not answer).
    /// It stays true for the result, so the provider label remains beside what came back.
    public private(set) var askedRemote = false

    /// The privacy sign beside the current lookup or result: none while the code is only
    /// checked against the user's own foods, the provider label once the number leaves.
    public var privacySign: LogPrivacySign? { askedRemote ? .outbound(.openFoodFacts) : nil }

    /// The longest code the keypad takes (GTIN-14).
    public static let maximumDigits = 14
    /// The shortest code worth looking up (EAN-8).
    public static let minimumDigits = 8

    /// Digits grouped as printed under the bars: `5 012345 678900`.
    public static func groupedCode(_ raw: String) -> String {
        let digits = raw.filter(\.isNumber)
        guard digits.count >= 2 else { return digits }
        let first = digits.count == 14 ? 2 : 1
        return [digits.prefix(first), digits.dropFirst(first).prefix(6), digits.dropFirst(first + 6)]
            .filter { !$0.isEmpty }.joined(separator: " ")
    }

    public enum Key: Equatable, Sendable { case digit(Int), delete }

    /// The keypad: digits up to `maximumDigits`, delete removes the last one.
    public func press(_ key: Key) {
        guard !isLooking else { return }
        var digits = entryIsScanned ? "" : entry.filter(\.isNumber)
        switch key {
        case .digit(let value):
            guard (0...9).contains(value), digits.count < Self.maximumDigits else { return }
            digits += String(value)
        case .delete:
            if !digits.isEmpty { digits.removeLast() }
        }
        entry = digits
        if state == .invalidCode { state = .idle }
    }

    /// Look up stays blocked until the code has enough digits; the button names what it needs.
    public var canLookUp: Bool { entry.filter(\.isNumber).count >= Self.minimumDigits && !isLooking }

    /// The screen a state shows, for the barcode cover and its sheets.
    public enum Screen: Equatable, Sendable {
        case scanning, invalid, looking, saved, found, incomplete, missing, failed(BarcodeLookupFailure)
    }

    public var screen: Screen {
        switch state {
        case .idle: return .scanning
        case .invalidCode: return .invalid
        case .looking: return .looking
        case .result(_, .saved): return .saved
        case .result(_, .found): return .found
        case .result(_, .incomplete): return .incomplete
        case .result(_, .notFound): return .missing
        case .result(_, .failed(let failure)): return .failed(failure)
        }
    }

    private var entryIsScanned = false
    public var entry = "" { didSet { entryIsScanned = false } }
    public private(set) var state: State = .idle
    private let service: BarcodeLookupService

    public init(service: BarcodeLookupService, initialResult: State = .idle) {
        self.service = service
        self.state = initialResult
        if case let .result(code, _) = initialResult { entry = code.value }
    }

    public var hasResult: Bool {
        if case .result = state { return true }
        return false
    }

    public var isLooking: Bool {
        if case .looking = state { return true }
        return false
    }

    /// The barcode of the current lookup or result.
    public var gtin: GTIN? {
        switch state {
        case let .looking(gtin), let .result(gtin, _): return gtin
        case .idle, .invalidCode: return nil
        }
    }

    /// Looks up what the user typed.
    public func submitEntry() async {
        guard let gtin = GTIN(entered: entry) else {
            state = .invalidCode
            return
        }
        await lookup(gtin)
    }

    /// Looks up a scanned code; ignored while a lookup runs or when it is the code just shown.
    public func scanned(_ gtin: GTIN) async {
        guard !isLooking, self.gtin != gtin else { return }
        entry = gtin.value
        entryIsScanned = true
        await lookup(gtin)
    }

    public func lookup(_ gtin: GTIN) async {
        state = .looking(gtin)
        askedRemote = false
        let result = await service.lookup(gtin) { [weak self] in
            guard self?.state == .looking(gtin) else { return }
            self?.askedRemote = true
        }
        guard state == .looking(gtin) else { return }
        state = .result(gtin, result)
    }

    public func reset() {
        askedRemote = false
        state = .idle
    }

    public func save(_ product: FoodFactsProduct) async throws -> Food {
        try await service.save(product)
    }

    public func save(_ draft: CustomFoodDraft) async throws -> Food {
        try await service.save(draft)
    }
}

// MARK: - S5 Barcode product portion

/// The portion block on a found product: the scale, its chips and the household words.
/// Every number comes from the product's per-100 g values and the grams on the scale.
public enum ProductPortion {
    public struct Choice: Equatable, Sendable {
        public let quantity: Double
        public let portion: FoodPortion
        public var grams: Double { portion.grams * quantity }

        public init(quantity: Double, portion: FoodPortion) {
            self.quantity = quantity
            self.portion = portion
        }

        /// How a chip and the portion line name it: `1 bar`, `2 bars`, `100 g`, and
        /// `2 × 2 tbsp (32 g)` where the serving is not one counted thing.
        public func label(formatter: NutritionFormatter = NutritionFormatter()) -> String {
            let l10n = BakerLocalization()
            if portion == .hundredGrams { return l10n.text("log.grams", values: ["grams": formatter.number(grams)]) }
            if quantity == 1 { return portion.label }
            let words = portion.label.lowercased().split(separator: " ")
            if words.count == 2, words[0] == "1", let noun = words.last {
                let key = "s5.portion.\(noun)"
                if BakerLocalization.strings[key] != nil { return l10n.text(key, values: ["count": formatter.number(quantity)]) }
            }
            return l10n.text("s5.portionMultiple", values: ["count": formatter.number(quantity), "portion": portion.label])
        }
    }

    /// The serving the product states, if any (never the 100 g reference).
    public static func serving(of product: FoodFactsProduct) -> FoodPortion? {
        product.portions.first { $0 != .hundredGrams && $0.grams > 0 }
    }

    /// The scale starts on one serving, or 100 g when the product states none.
    public static func initialGrams(for product: FoodFactsProduct) -> Double {
        serving(of: product)?.grams ?? 100
    }

    /// One serving, two servings, 100 g: the prototype's common portions for a packaged food.
    public static func choices(for product: FoodFactsProduct) -> [Choice] {
        var out: [Choice] = []
        if let serving = serving(of: product) {
            out.append(Choice(quantity: 1, portion: serving))
            out.append(Choice(quantity: 2, portion: serving))
        }
        out.append(Choice(quantity: 1, portion: .hundredGrams))
        return out
    }

    /// The household words for a weight when it is exactly a common portion ("1 serving").
    public static func household(grams: Double, product: FoodFactsProduct) -> Choice? {
        choices(for: product).first { $0.portion != .hundredGrams && abs($0.grams - grams) < 0.5 }
    }

    /// The scale's span and step, as the prototype sizes a weighed food: at least 300 g and
    /// three times the usual portion, in 5 g steps (10 g past 800 g).
    public static func scale(for product: FoodFactsProduct) -> (range: ClosedRange<Double>, step: Double) {
        let usual = initialGrams(for: product)
        let maximum = min(FoodSelection.maximumGrams, max(300, ((usual * 3) / 100).rounded(.up) * 100))
        return (0...maximum, maximum > 800 ? 10 : 5)
    }

    public static func canAdd(grams: Double) -> Bool {
        grams > 0 && grams <= FoodSelection.maximumGrams
    }

    /// Energy and macros for `grams` of the product.
    public static func values(grams: Double, product: FoodFactsProduct) -> NutritionValues {
        product.nutrients.scaled(by: grams / 100).nutritionValues
    }
}

public extension FoodSelection {
    /// The same food at `grams` (from a barcode product's scale), keeping its portion.
    func weighing(_ grams: Double?) -> FoodSelection {
        guard let grams, grams > 0, portion.grams > 0 else { return self }
        var copy = self
        copy.quantity = grams / portion.grams
        return copy.isValid ? copy : self
    }
}
