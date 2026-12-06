import Foundation
import StoreKit

enum TestFlightSubscriptionOverride {
    private static let defaultsKey = "testflight_simulate_unsubscribed"

    /// Strictly DEBUG-only so App Review (which tests in Sandbox) and App Store builds never show test controls.
    static var isAvailable: Bool {
        #if DEBUG
        return true
        #else
        return false
        #endif
    }

    static var simulateUnsubscribed: Bool {
        get { isAvailable && UserDefaults.standard.bool(forKey: defaultsKey) }
        set {
            guard isAvailable else { return }
            UserDefaults.standard.set(newValue, forKey: defaultsKey)
        }
    }
}

actor StoreKitSubscriptionService: SubscriptionEntitling {
    private var catalog: [Product] = []

    func products() async throws -> [BakerPlusProduct] {
        catalog = try await Product.products(for: BakerPlusPlan.allCases.map(\.id))
        var result: [BakerPlusProduct] = []
        for product in catalog {
            guard let plan = BakerPlusPlan.allCases.first(where: { $0.id == product.id }) else { continue }
            let eligible = await product.subscription?.isEligibleForIntroOffer == true
            let trial = product.subscription?.introductoryOffer?.paymentMode == .freeTrial && eligible
            result.append(BakerPlusProduct(plan: plan, displayPrice: product.displayPrice,
                introductoryOfferDescription: trial ? BakerLocalization().text("plus.trial") : nil))
        }
        return result
    }

    func purchase(_ plan: BakerPlusPlan) async throws -> BakerPlusPurchase {
        guard let product = catalog.first(where: { $0.id == plan.id }) else { throw StoreKitError.notAvailableInStorefront }
        switch try await product.purchase() {
        case .success(let verification):
            let transaction = try verification.payloadValue
            await transaction.finish()
            TestFlightSubscriptionOverride.simulateUnsubscribed = false
            return .purchased
        case .userCancelled: return .cancelled
        case .pending: return .pending
        @unknown default: throw StoreKitError.unknown
        }
    }

    func restore() async throws { try await AppStore.sync() }

    func entitlement() async -> BakerPlusStatus {
        if TestFlightSubscriptionOverride.simulateUnsubscribed {
            return .inactive
        }
        var best: (expiration: Date, status: BakerPlusStatus)?
        for await verification in Transaction.currentEntitlements {
            guard case let .verified(transaction) = verification,
                  BakerPlusPlan.allCases.contains(where: { $0.id == transaction.productID }),
                  transaction.revocationDate == nil, !transaction.isUpgraded,
                  let expiration = transaction.expirationDate, expiration > Date() else { continue }
            let candidate = BakerPlusStatus.active(productID: transaction.productID, expirationDate: expiration,
                                                   isTrial: transaction.offerType == .introductory,
                                                   signedTransactionJWS: verification.jwsRepresentation)
            if best == nil || expiration > best!.expiration {
                best = (expiration, candidate)
            }
        }
        return best?.status ?? .inactive
    }

    static func observe(_ model: BakerPlusModel) async {
        for await result in Transaction.updates {
            guard case let .verified(transaction) = result,
                  BakerPlusPlan.allCases.contains(where: { $0.id == transaction.productID }) else { continue }
            await transaction.finish()
            await model.refresh()
        }
    }
}

actor FixtureSubscription: SubscriptionEntitling {
    private var plan: BakerPlusPlan?
    init(active: Bool) { plan = active ? .monthly : nil }
    func products() -> [BakerPlusProduct] {
        BakerPlusPlan.allCases.map { BakerPlusProduct(plan: $0, displayPrice: $0 == .monthly ? "$2.99" : "$24.99",
                                                      introductoryOfferDescription: BakerLocalization().text("plus.trial")) }
    }
    func entitlement() -> BakerPlusStatus {
        guard let plan else { return .inactive }
        return .active(productID: plan.id, expirationDate: nil, isTrial: false, signedTransactionJWS: "fixture")
    }
    func purchase(_ plan: BakerPlusPlan) -> BakerPlusPurchase { self.plan = plan; return .purchased }
    func restore() {}
}
