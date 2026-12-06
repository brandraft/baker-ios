import Foundation
import XCTest
@testable import BakerCloud
import BakerLedger
import BakerNutrition
@testable import BakerCore

final class MealAnalysisServiceTests: XCTestCase {
    private let jpeg = Data([0xff, 0xd8, 0xff, 0xd9])
    private let items = [PerceivedItem(description: "rice, cooked", grams: 200, household: nil, confidence: 0.8)]

    private actor Calls {
        var inputs: [PerceptionInput] = []
        func record(_ input: PerceptionInput) { inputs.append(input) }
    }

    func testPrivacySignNamesWhereThePhotoGoes() {
        XCTAssertEqual(BakerLocalization().text(PhotoAnalysisProvider.cloud.privacyTitleKey), "Cloud Scan")
        XCTAssertEqual(BakerLocalization().text(PhotoAnalysisProvider.apple.privacyTitleKey), "On iPhone")
    }

    func testProviderDefaultFollowsAvailabilityButExplicitChoiceNeverFallsBack() {
        XCTAssertEqual(PhotoAnalysisProvider.resolve(preference: nil, appleAvailable: true), .apple)
        XCTAssertEqual(PhotoAnalysisProvider.resolve(preference: nil, appleAvailable: false), .cloud)
        XCTAssertEqual(PhotoAnalysisProvider.resolve(preference: .cloud, appleAvailable: true), .cloud)
        XCTAssertEqual(PhotoAnalysisProvider.resolve(preference: .apple, appleAvailable: false), .apple)
        XCTAssertFalse(ScanProcessingPolicy.requiresPhotoConsent(hasDevRoute: false, provider: .apple))
        XCTAssertFalse(ScanProcessingPolicy.requiresPhotoConsent(hasDevRoute: false, provider: .cloud))
        let activePlus = BakerPlusStatus.active(productID: BakerPlusPlan.monthly.id, expirationDate: nil, isTrial: false, signedTransactionJWS: "tok")
        XCTAssertEqual(PhotoAnalysisProvider.effective(preference: .cloud, appleAvailable: true, subscriptionStatus: .unknown), .cloud)
        XCTAssertEqual(PhotoAnalysisProvider.effective(preference: .cloud, appleAvailable: true, subscriptionStatus: .inactive), .apple)
        XCTAssertEqual(PhotoAnalysisProvider.effective(preference: .cloud, appleAvailable: true, subscriptionStatus: activePlus), .cloud)
        // Active baker+ subscribers default to Cloud Scan when no explicit choice is saved, while an explicit Apple choice stays respected.
        XCTAssertEqual(PhotoAnalysisProvider.effective(preference: nil, appleAvailable: true, subscriptionStatus: activePlus), .cloud)
        XCTAssertEqual(PhotoAnalysisProvider.effective(preference: .apple, appleAvailable: true, subscriptionStatus: activePlus), .apple)
        XCTAssertEqual(PhotoAnalysisProvider.effective(preference: nil, appleAvailable: true, subscriptionStatus: .inactive), .apple)
        XCTAssertEqual(PhotoAnalysisProvider.effective(preference: nil, appleAvailable: true, subscriptionStatus: .unknown), .apple)
    }

    func testChoiceSurvivesRelaunchAndLegacyChatGPTMigratesToCloud() async throws {
        let storage = InMemoryStringKeyValueStore()
        let store = PersistentAppSettingsStore(storage: storage)
        var settings = try await store.load()
        XCTAssertNil(settings.photoAnalysisProvider)
        settings.photoAnalysisProvider = .cloud
        try await store.save(settings)
        let reloaded = try await PersistentAppSettingsStore(storage: storage).load()
        XCTAssertEqual(reloaded.photoAnalysisProvider, .cloud)
        let legacy = Data(#"{"theme":"system","photoAnalysisProvider":"chatgpt"}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(AppSettings.self, from: legacy).photoAnalysisProvider, .cloud)
        let old = Data(#"{"language":"en","theme":"system","numeralStyle":"western"}"#.utf8)
        XCTAssertNil(try JSONDecoder().decode(AppSettings.self, from: old).photoAnalysisProvider)
        settings.photoAnalysisProvider = .apple
        XCTAssertEqual(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings)), settings)
    }

    func testAppleFailureNeverCallsCloud() async throws {
        let calls = Calls()
        let service = MealAnalysisService(
            apple: { _ in throw OnDeviceAnalysisError.unavailable },
            cloud: { input in await calls.record(input); return (.notFood, "remote") },
            diagnostics: LocalDiagnosticsStore(directory: nil))
        for input in [PerceptionInput.photo(jpeg), .description("toast")] {
            do {
                _ = try await service.analyze(input, provider: .apple)
                XCTFail("Expected local failure")
            } catch { XCTAssertEqual(error as? OnDeviceAnalysisError, .unavailable) }
        }
        let sent = await calls.inputs
        XCTAssertTrue(sent.isEmpty)
    }

    func testAnalysesCarryProviderInputAndItemsOnly() async throws {
        let calls = Calls()
        let items = self.items
        let service = MealAnalysisService(
            apple: { input in await calls.record(input); return (.items(items), "system-language-model") },
            cloud: { _ in XCTFail("wrong provider"); return (.notFood, "") },
            diagnostics: LocalDiagnosticsStore(directory: nil), now: { Date(timeIntervalSince1970: 1) })
        let photo = try await service.analyze(.photo(jpeg), provider: .apple)
        XCTAssertEqual(photo.source, .photo)
        XCTAssertEqual(photo.items, items)
        XCTAssertEqual(photo.photo, jpeg)
        XCTAssertNil(photo.text)
        XCTAssertEqual(photo.perceptionModel, "apple/system-language-model")
        XCTAssertEqual(photo.promptSchemaVersion, PerceptionPrompt.schemaVersion)

        let described = try await service.analyze(.description("  rice  \n"), provider: .apple)
        XCTAssertEqual(described.source, .description)
        XCTAssertEqual(described.text, "rice")
        XCTAssertNil(described.photo)

        let validScale = SceneScale(distanceCm: 32, frameWidthCm: 24, frameHeightCm: 18)
        _ = try await service.analyze(.photo(jpeg, scale: validScale), provider: .apple)
        let invalidScale = SceneScale(distanceCm: 2, frameWidthCm: 24, frameHeightCm: 18)
        _ = try await service.analyze(.photo(jpeg, scale: invalidScale), provider: .apple)

        let sent = await calls.inputs
        XCTAssertEqual(sent, [
            .photo(jpeg),
            .description("rice"),
            .photo(jpeg, scale: validScale),
            .photo(jpeg, scale: nil),
        ], "descriptions are trimmed and invalid depth scales are stripped before sending")
    }

    func testInvalidInputIsNeverSent() async throws {
        let calls = Calls()
        let service = MealAnalysisService(apple: { input in await calls.record(input); return (.notFood, "") },
                                          cloud: { input in await calls.record(input); return (.notFood, "") },
                                          diagnostics: LocalDiagnosticsStore(directory: nil))
        let invalid: [PerceptionInput] = [
            .photo(Data()), .photo(Data([0x89, 0x50, 0x4e, 0x47])), .photo(Data(repeating: 0xff, count: 1_000_001)),
            .description("   "), .description(String(repeating: "a", count: 501)),
        ]
        for input in invalid {
            do {
                _ = try await service.analyze(input, provider: .cloud)
                XCTFail("accepted \(input)")
            } catch { XCTAssertEqual(error as? MealAnalysisError, .invalidInput) }
        }
        let sent = await calls.inputs
        XCTAssertTrue(sent.isEmpty)
    }

    func testNotFoodAndLimitsMapToMessages() async throws {
        let notFood = MealAnalysisService(apple: { _ in (.notFood, "m") }, cloud: { _ in throw CloudScanError.rateLimited },
                                          diagnostics: LocalDiagnosticsStore(directory: nil))
        do { _ = try await notFood.analyze(.photo(jpeg), provider: .apple); XCTFail("Expected not food") }
        catch { XCTAssertEqual(CloudScanMessage.key(for: error), "scan.cloudNotFood") }
        do { _ = try await notFood.analyze(.description("x"), provider: .cloud); XCTFail("Expected limit") }
        catch { XCTAssertEqual(CloudScanMessage.key(for: error), "scan.cloudLimit") }
        XCTAssertEqual(CloudScanMessage.key(for: CloudScanError.notConfigured), "scan.analysisUnavailableMessage")
        XCTAssertEqual(CloudScanMessage.key(for: CloudScanError.temporarilyUnavailable), "scan.analysisFailedMessage")
        XCTAssertEqual(CloudScanMessage.key(for: MealAnalysisError.invalidInput), "scan.analysisFailedMessage")
    }

    func testDiagnosticsIdentifyFailedStageWithoutPhotoOrProviderText() async throws {
        let report = LocalDiagnosticsStore(directory: nil)
        let secret = "private-provider-text-person@example.com"
        let service = MealAnalysisService(apple: { _ in (.notFood, "") }, cloud: { _ in
            throw CloudScanError.http(status: 503, code: secret)
        }, diagnostics: report)
        do {
            _ = try await service.analyze(.description("private-description"), provider: .cloud)
            XCTFail("Expected provider failure")
        } catch {}
        let text = try report.report()
        XCTAssertFalse(text.contains(secret))
        XCTAssertFalse(text.contains("private-description"))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        let records = try XCTUnwrap(json["events"] as? [[String: Any]])
        let events = records.compactMap { $0["event"] as? [String: Any] }
        XCTAssertEqual(Set(events.compactMap { $0["attemptID"] as? String }).count, 1)
        XCTAssertEqual(events.filter { $0["outcome"] as? String == "failed" }.compactMap { $0["stage"] as? String }, ["perception", "scan"])
    }

    func testOnDeviceFailuresNameTheirCauseAndMessage() {
        XCTAssertEqual(OnDeviceAnalysisError.noVision.messageKey, "scan.appleNoVision")
        XCTAssertEqual(OnDeviceAnalysisError.modelNotReady.messageKey, "scan.appleModelNotReady")
        XCTAssertEqual(OnDeviceAnalysisError.unsupportedLanguage.messageKey, "scan.appleUnsupportedLanguage")
        XCTAssertEqual(OnDeviceAnalysisError.guardrail.messageKey, "scan.appleAnalysisFailed")
        let failure = ScanDiagnosticFailure(OnDeviceAnalysisError.noVision)
        XCTAssertEqual(failure.code, .onDevice)
        XCTAssertEqual(failure.detail, "noVision", "diagnostics record the closed code, never a description")
    }
}
