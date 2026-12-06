import Foundation
import Observation
import BakerCloud

public enum BakerPlusPlan: String, CaseIterable, Sendable {
    case monthly, yearly
    public var id: String { "dev.brandraft.baker.plus." + rawValue }
}

public struct BakerPlusProduct: Identifiable, Equatable, Sendable {
    public let plan: BakerPlusPlan
    public var id: String { plan.id }
    public let displayPrice: String
    public let introductoryOfferDescription: String?
    public init(plan: BakerPlusPlan, displayPrice: String, introductoryOfferDescription: String?) {
        self.plan = plan
        self.displayPrice = displayPrice
        self.introductoryOfferDescription = introductoryOfferDescription
    }
}

public enum BakerPlusStatus: Equatable, Sendable {
    case unknown, inactive
    case active(productID: String, expirationDate: Date?, isTrial: Bool, signedTransactionJWS: String)

    var token: String? {
        guard case let .active(id, expiry, _, token) = self, BakerPlusPlan.allCases.contains(where: { $0.id == id }),
              expiry.map({ $0 > Date() }) ?? true, !token.isEmpty else { return nil }
        return token
    }
}

public enum BakerPlusPurchase: Sendable { case purchased, cancelled, pending }

public protocol SubscriptionEntitling: CloudScanTokenProviding {
    func products() async throws -> [BakerPlusProduct]
    func purchase(_ plan: BakerPlusPlan) async throws -> BakerPlusPurchase
    func restore() async throws
    func entitlement() async -> BakerPlusStatus
}

extension SubscriptionEntitling {
    public func signedTransaction() async throws -> String? { await entitlement().token }
}

@MainActor @Observable public final class BakerPlusModel {
    public private(set) var products: [BakerPlusProduct] = []
    public private(set) var status: BakerPlusStatus = .unknown
    public private(set) var isLoading = false
    public private(set) var isBusy = false
    public private(set) var messageKey: String?
    public var plan: BakerPlusPlan = .monthly
    public var isActive: Bool { status.token != nil }
    private let service: any SubscriptionEntitling
    public init(service: any SubscriptionEntitling) { self.service = service }

    @ObservationIgnored private var refreshID = UUID()
    @ObservationIgnored private var loadID = UUID()

    public func refresh() async {
        let id = UUID()
        refreshID = id
        let current = await service.entitlement()
        if id == refreshID { status = current }
    }
    public func load() async {
        let id = UUID()
        loadID = id
        isLoading = true
        defer { if id == loadID { isLoading = false } }
        await refresh()
        guard id == loadID else { return }
        if isActive {
            if messageKey == "plus.loadFailed" { messageKey = nil }
            return
        }
        do {
            let fetched = try await service.products()
            guard id == loadID, !isBusy else { return }
            products = fetched
            messageKey = fetched.isEmpty ? "plus.loadFailed" : nil
        } catch {
            guard id == loadID, !isBusy else { return }
            products = []
            messageKey = "plus.loadFailed"
        }
    }
    public func purchase() async {
        guard !isBusy, products.contains(where: { $0.plan == plan }) else { return }
        isBusy = true
        defer { isBusy = false }
        messageKey = nil
        do {
            switch try await service.purchase(plan) {
            case .purchased: await refresh()
            case .pending: messageKey = "plus.pending"
            case .cancelled: break
            }
        } catch { messageKey = "plus.purchaseFailed" }
    }
    public func restore() async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        messageKey = nil
        do {
            try await service.restore()
            await refresh()
            messageKey = isActive ? "plus.restored" : "plus.none"
        } catch { messageKey = "plus.restoreFailed" }
    }
}
