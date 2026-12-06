import Foundation
import Security
import UIKit
import UserNotifications
import BakerCloud

/// Builds the on-device diary for every production configuration; dev routes use fixtures.
@MainActor
struct BakerRuntime {
    let profileLoader: any StoredProfileLoading
    let profileService: (any ProfileService)?
    /// Photo and description analysis; nil in dev routes, which use offline fixtures.
    let analysisService: (any MealAnalyzing)?
    let mealService: (any MealService)?
    let dailyLogService: (any DailyLogService)?
    /// Diary export/import; present only when the diary lives on the device.
    var backupService: LocalLedgerBackupService? = nil
    /// Daily diary copies in iCloud Drive, written once the user turns them on.
    var cloudSnapshots: CloudSnapshotService? = nil
    var foodService: FoodBankMealService? = nil
    /// Barcode lookups: the diary's own foods, then baker's barcode database (with Open Food Facts fallback).
    var barcodeLookup: BarcodeLookupService? = nil
    var subscription: BakerPlusModel? = nil
    var training: TrainingModel? = nil
    /// The one diary every service above writes through; pages that read it directly share it.
    var ledger: LocalLedger? = nil

    static func resolve() -> BakerRuntime {
        #if DEBUG
        // `-diaryFolder <name>`: a real diary in a named temporary folder, so a UI test can start
        // fresh and relaunch into the same diary (Skip → relaunch stays on Today).
        let arguments = CommandLine.arguments
        if let flag = arguments.firstIndex(of: "-diaryFolder"), flag + 1 < arguments.count {
            return local(ledger: LocalLedger(directory: FileManager.default.temporaryDirectory
                .appendingPathComponent(arguments[flag + 1], isDirectory: true)))
        }
        #endif
        return local(ledger: LocalLedger.onDevice())
    }

    /// Fixtures only, for dev routes and screenshot tooling.
    static func mock() -> BakerRuntime {
        let ledger = DevRuntimeSupport.temporaryLedger()
        let screen = DevLaunchArguments.parse(CommandLine.arguments)?.screenName ?? ""
        let sample = SwiftUIDevFixtures.todaySampleScreens.contains(screen)
        let date = sample ? SwiftUIDevFixtures.todaySampleDate : SwiftUIDevFixtures.referenceDate
        let foodService = DevRuntimeSupport.foodService(ledger: ledger)
        let subscriptions: any SubscriptionEntitling
        if CommandLine.arguments.contains("-testStoreKit") {
            subscriptions = StoreKitSubscriptionService()
        } else {
            subscriptions = FixtureSubscription(active: screen == "BakerPlusActive" || CommandLine.arguments.contains("-plusActive"))
        }
        let importProof = CommandLine.arguments.contains("-mfProof")
        return BakerRuntime(
            profileLoader: EmptyProfileLoader(),
            // Mock/dev mode: no live services — NativeRootView's local-proof
            // fixture paths run exactly as before, and the photo loader
            // never touches the network (screenshot tooling stays offline).
            profileService: nil,
            analysisService: nil,
            mealService: importProof ? LocalLedgerMealService(ledger: ledger) : nil,
            dailyLogService: importProof ? LocalLedgerDailyLogService(ledger: ledger, now: {
                Date(timeIntervalSince1970: 1_960_459_200) // February 2032, inside the synthetic diary.
            }) : nil,
            backupService: LocalLedgerBackupService(ledger: ledger),
            // A temporary folder stands in for iCloud Drive; `-noICloud` stands for a phone without it.
            cloudSnapshots: CloudSnapshotService(backups: LocalLedgerBackupService(ledger: ledger), device: "iPhone", root: { [noICloud = CommandLine.arguments.contains("-noICloud")] in
                noICloud ? nil : FileManager.default.temporaryDirectory.appendingPathComponent("BakerCloudFixture", isDirectory: true)
            }),
            foodService: foodService,
            // Offline fixtures: dev builds never call Open Food Facts.
            barcodeLookup: BarcodeLookupService(foods: foodService, remote: BarcodeLookupService.openFoodFacts(
                appVersion: NativeAppVersion.short, transport: FoodFactsDevFixtures.Transport())),
            subscription: BakerPlusModel(service: subscriptions),
            training: devTraining(ledger: ledger, date: date, sample: sample),
            ledger: ledger
        )
    }

    /// The dev diary's training model. The rest-end notification is wired only with `-restAlerts`, so
    /// checks that don't test it never meet the permission prompt.
    private static func devTraining(ledger: LocalLedger, date: Date, sample: Bool) -> TrainingModel {
        #if DEBUG
        if CommandLine.arguments.contains("-feTodayRestDay") {
            return TrainingModel(ledger: ledger)
        }
        #endif
        let model = TrainingModel(ledger: ledger, fixture: true, fixtureDate: date, todaySample: sample)
        if CommandLine.arguments.contains("-restAlerts") { model.restAlerts = TrainingRestAlerts(center: SystemRestAlertCenter.shared) }
        return model
    }

    /// Names this installation's iCloud subfolder: the model, for people browsing Files, then the
    /// whole vendor ID, which differs per device and is not carried over by a device backup. A
    /// shortened ID could collide, and two devices in one folder overwrite and prune each other.
    private static func cloudDeviceName() -> String? {
        UIDevice.current.identifierForVendor.map { "\(UIDevice.current.model) \($0.uuidString)" }
    }

    /// Removes orphaned OAuth credentials left behind by earlier builds that offered ChatGPT sign-in.
    static func purgeLegacyChatGPTCredentials(delete: ([String: Any]) -> OSStatus = { SecItemDelete($0 as CFDictionary) }) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "dev.brandraft.baker.chatgpt",
            kSecAttrSynchronizable as String: false,
        ]
        _ = delete(query)
    }

    static func configuredScanProxyURL() -> URL? {
        guard let raw = Bundle.main.object(forInfoDictionaryKey: "BakerScanProxyURL") as? String else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let url = URL(string: trimmed),
              url.scheme == "https", let host = url.host, !host.isEmpty else { return nil }
        return url
    }

    static func local(ledger: LocalLedger) -> BakerRuntime {
        purgeLegacyChatGPTCredentials()
        let profileService = LocalLedgerProfileService(ledger: ledger)
        let foodService = FoodBankMealService(ledger: ledger)
        let service = StoreKitSubscriptionService()
        let baseURL = configuredScanProxyURL()
        let client = baseURL.map { CloudScanClient(baseURL: $0, tokens: service) }
        let remoteBarcode: BarcodeLookupService.RemoteLookup = baseURL.map {
            BarcodeLookupService.bakerDatabase(baseURL: $0, appVersion: NativeAppVersion.short)
        } ?? BarcodeLookupService.openFoodFacts(appVersion: NativeAppVersion.short)
        let contributeBarcode: BarcodeLookupService.RemoteContribute = baseURL.map {
            BarcodeLookupService.bakerContributor(baseURL: $0, appVersion: NativeAppVersion.short)
        } ?? { @Sendable _, _ in }
        return BakerRuntime(
            profileLoader: profileService,
            profileService: profileService,
            analysisService: MealAnalysisService(
                apple: { try await ApplePhotoAnalysis.perceive($0) },
                cloud: {
                    guard let client else { throw CloudScanError.notConfigured }
                    let result = try await client.perceive($0)
                    return (result.outcome, result.model)
                }
            ),
            mealService: LocalLedgerMealService(ledger: ledger),
            dailyLogService: LocalLedgerDailyLogService(ledger: ledger),
            backupService: LocalLedgerBackupService(ledger: ledger),
            cloudSnapshots: cloudDeviceName().map { CloudSnapshotService(backups: LocalLedgerBackupService(ledger: ledger), device: $0) },
            foodService: foodService,
            barcodeLookup: BarcodeLookupService(
                foods: foodService,
                remote: remoteBarcode,
                contribute: contributeBarcode
            ),
            subscription: baseURL != nil ? BakerPlusModel(service: service) : nil,
            training: liveTraining(ledger: ledger),
            ledger: ledger
        )
    }

    private static func liveTraining(ledger: LocalLedger) -> TrainingModel {
        let model = TrainingModel(ledger: ledger)
        model.restAlerts = TrainingRestAlerts(center: SystemRestAlertCenter.shared)
        return model
    }
}

/// Persists the user's one-time explicit permission before the first Cloud Scan upload to Anthropic.
enum CloudScanConsentStore {
    private static let key = "baker_cloud_scan_consent_v1"

    static var isGranted: Bool {
        UserDefaults.standard.bool(forKey: key)
    }

    static func grant() {
        UserDefaults.standard.set(true, forKey: key)
    }

    static func reset() {
        UserDefaults.standard.removeObject(forKey: key)
    }

    static func requiresConsent(for provider: PhotoAnalysisProvider, hasDevRoute: Bool) -> Bool {
        provider == .cloud && !hasDevRoute && !isGranted
    }
}

/// Removes app-owned temporary meal capture files (camera captures, depth sidecars, and library copies).
enum CapturedPhotoCleanup {
    private static var capturesDirectory: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("BakerCaptures", isDirectory: true)
    }

    static func removeTemporaryPhoto(uri: String?) {
        guard let uri, let url = URL(string: uri), url.isFileURL else { return }
        let standardized = url.standardizedFileURL
        let inCaptures = standardized.path.hasPrefix(capturesDirectory.standardizedFileURL.path + "/")
        let inTempLibrary = standardized.path.hasPrefix(FileManager.default.temporaryDirectory.standardizedFileURL.path)
            && standardized.lastPathComponent.hasPrefix("baker-library-")
        guard inCaptures || inTempLibrary else { return }
        try? FileManager.default.removeItem(at: standardized)
        try? FileManager.default.removeItem(at: CapturedPhotoScaleStore.sidecarURL(for: standardized))
    }

    static func eraseAllTemporaryPhotos() {
        let fm = FileManager.default
        try? fm.removeItem(at: capturesDirectory)
        try? fm.removeItem(at: fm.temporaryDirectory.appendingPathComponent("BakerExports", isDirectory: true))
        if let items = try? fm.contentsOfDirectory(at: fm.temporaryDirectory, includingPropertiesForKeys: nil) {
            for item in items where item.lastPathComponent.hasPrefix("baker-library-") {
                try? fm.removeItem(at: item)
            }
        }
    }
}

/// The rest-end notification through `UNUserNotificationCenter`. The decisions (when to ask, schedule,
/// move and remove) are `TrainingRestAlerts`' in BakerCore; this only talks to the system. As the
/// centre's delegate it keeps the alert off screen while the app is in front, where the rest page ends it.
@MainActor final class SystemRestAlertCenter: NSObject, TrainingRestAlertCenter, UNUserNotificationCenterDelegate {
    static let shared = SystemRestAlertCenter()
    private let center = UNUserNotificationCenter.current()

    private override init() {
        super.init()
        center.delegate = self
    }

    func permission() async -> TrainingRestAlertPermission {
        switch await center.notificationSettings().authorizationStatus {
        case .notDetermined: return .undetermined
        case .denied: return .denied
        default: return .allowed
        }
    }

    func requestPermission() async -> Bool {
        (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
    }

    func schedule(_ alert: TrainingRestAlert) async {
        let content = UNMutableNotificationContent()
        content.title = alert.title
        content.body = alert.body
        content.sound = .default
        let delay = alert.fireAt.timeIntervalSinceNow
        guard delay > 0 else { return cancelPending() }
        let request = UNNotificationRequest(
            identifier: TrainingRestAlert.identifier, content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: delay, repeats: false))
        // Same identifier: adding replaces the pending one.
        try? await center.add(request)
    }

    func cancel() async { cancelPending() }

    private func cancelPending() {
        center.removePendingNotificationRequests(withIdentifiers: [TrainingRestAlert.identifier])
        center.removeDeliveredNotifications(withIdentifiers: [TrainingRestAlert.identifier])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions { [] }
}
