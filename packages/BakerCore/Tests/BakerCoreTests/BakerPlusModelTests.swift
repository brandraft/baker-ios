import XCTest
@testable import BakerCore

final class BakerPlusModelTests: XCTestCase {
    private actor Service: SubscriptionEntitling {
        enum Mode { case success, cancel, failure, pending }
        var status: BakerPlusStatus = .inactive
        let mode: Mode
        init(_ mode: Mode = .success) { self.mode = mode }
        func entitlement() -> BakerPlusStatus { status }
        func products() -> [BakerPlusProduct] {
            BakerPlusPlan.allCases.map { BakerPlusProduct(plan:$0, displayPrice:"price", introductoryOfferDescription:nil) }
        }
        func purchase(_ plan: BakerPlusPlan) throws -> BakerPlusPurchase {
            switch mode {
            case .success:
                status = .active(productID: plan.id, expirationDate: .distantFuture, isTrial: true, signedTransactionJWS: "signed")
                return .purchased
            case .cancel: return .cancelled
            case .failure: throw NSError(domain:"private", code:42)
            case .pending: return .pending
            }
        }
        func restore() throws { _ = try purchase(.monthly) }
    }

    @MainActor func testPurchaseUnlocksScansWithVerifiedToken() async throws {
        let service = Service()
        let model = BakerPlusModel(service:service)
        await model.load()
        let before = try await service.signedTransaction()
        XCTAssertNil(before)
        XCTAssertFalse(model.isActive)
        model.plan = .yearly
        await model.purchase()
        XCTAssertTrue(model.isActive)
        let after = try await service.signedTransaction()
        XCTAssertEqual(after, "signed")
        XCTAssertFalse(model.isBusy)
    }

    @MainActor func testRestoreRefreshesEntitlement() async {
        let model = BakerPlusModel(service:Service())
        await model.restore()
        XCTAssertTrue(model.isActive)
        XCTAssertEqual(model.messageKey, "plus.restored")
    }

    @MainActor func testFailedPendingAndCancelledPurchasesStayInactive() async {
        let cases: [(Service.Mode,String?)] = [(.failure,"plus.purchaseFailed"), (.pending,"plus.pending"), (.cancel,nil)]
        for (mode, message) in cases {
            let model = BakerPlusModel(service:Service(mode))
            await model.load()
            await model.purchase()
            XCTAssertFalse(model.isActive)
            XCTAssertEqual(model.messageKey, message)
            XCTAssertFalse(model.isBusy)
        }
    }
    func testExpiredTransactionCannotAuthorizeCloudScan() {
        let expired = BakerPlusStatus.active(productID:BakerPlusPlan.monthly.id, expirationDate:.distantPast, isTrial:false, signedTransactionJWS:"expired")
        XCTAssertNil(expired.token)
    }

    @MainActor func testOfflineLoadWhileActiveDoesNotShowPriceError() async {
        let offline = OfflineActiveService()
        let model = BakerPlusModel(service: offline)
        await model.load()
        XCTAssertTrue(model.isActive)
        XCTAssertNil(model.messageKey)
        XCTAssertFalse(model.isLoading)
    }

    private actor OfflineActiveService: SubscriptionEntitling {
        func entitlement() -> BakerPlusStatus {
            .active(productID: BakerPlusPlan.yearly.id, expirationDate: .distantFuture, isTrial: false, signedTransactionJWS: "active-jws")
        }
        func products() throws -> [BakerPlusProduct] { throw NSError(domain: "offline", code: -1009) }
        func purchase(_ plan: BakerPlusPlan) throws -> BakerPlusPurchase { .cancelled }
        func restore() throws {}
    }
}
