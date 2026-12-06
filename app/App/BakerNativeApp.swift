import SwiftUI
import UIKit

@main
struct BakerNativeApp: App {
    @StateObject private var environment = BakerAppEnvironment()
    @State private var didBootstrap = false
    @Environment(\.scenePhase) private var scenePhase
    private let settingsStore = PersistentAppSettingsStore(storage: UserDefaultsKeyValueStore())

    private let runtime = (DevRouteGate.isEnabled && DevLaunchArguments.parse(CommandLine.arguments) != nil)
        ? BakerRuntime.mock() : BakerRuntime.resolve()
    private var profileLoader: any StoredProfileLoading { runtime.profileLoader }

    init() {
        BakerNavigation.install()
    }

    var body: some Scene {
        WindowGroup {
            #if DEBUG
            if let request = DevLaunchArguments.parse(CommandLine.arguments), request.screenName == "Primitives" {
                PrimitivesGallery(page: request.state.flatMap { (PrimitivesGallery.pages + ["switches", "segments"]).contains($0) ? $0 : nil } ?? "gallery")
                    .preferredColorScheme(request.appearance == .dark ? .dark : .light)
                    .dynamicTypeSize(DevAccessibilityOptions.parse(CommandLine.arguments).dynamicTypeSize ?? .large)
            } else {
                root
            }
            #else
            root
            #endif
        }
    }

    private var defaultBodyFont: Font {
        switch environment.settings.fontPreference {
        case .editorial, .system: .body
        case .rounded: .system(.body, design: .rounded)
        case .book: .custom("Newsreader16pt-Regular", size: 17, relativeTo: .body)
        }
    }

    private var root: some View {
        NativeRootView(
                trainingModel: runtime.training,
                settingsStore: settingsStore,
                profileService: runtime.profileService,
                analysisService: runtime.analysisService,
                dailyLogService: runtime.dailyLogService,
                mealService: runtime.mealService,
                backupService: runtime.backupService,
                foodService: runtime.foodService,
                subscription: runtime.subscription,
                devAccessibilityOptions: DevAccessibilityOptions.parse(CommandLine.arguments)
            )
                .font(defaultBodyFont)
                .environment(\.bakerFontPreference, environment.settings.fontPreference)
                .transformEnvironment(\.dynamicTypeSize) { size in
                    if let preferred = environment.settings.textSizePreference.dynamicTypeSize { size = preferred }
                }
                .onAppear(perform: installNavigation)
                .onChange(of: environment.settings.fontPreference) { installNavigation() }
                .onChange(of: environment.settings.textSizePreference) { installNavigation() }
                .tint(BakerBrand.action)
                .environmentObject(environment)
                .environment(\.barcodeLookup, runtime.barcodeLookup)
                .environment(\.diaryLedger, runtime.ledger)
                .environment(\.cloudSnapshots, runtime.cloudSnapshots)
                .onChange(of: scenePhase) { _, phase in
                    if phase == .background { copyToICloud() }
                    if phase == .active { prepareCapture(); Task { await runtime.subscription?.refresh() } }
                }
                .task {
                    await bootstrapIfNeeded()
                    prepareCapture()
                }
                .task {
                    guard let model = runtime.subscription else { return }
                    await model.refresh()
                    if runtime.analysisService != nil { await StoreKitSubscriptionService.observe(model) }
                }
                .onOpenURL { url in
                    if DevRouteGate.isEnabled, let route = DevRouteParser.parse(url: url) {
                        environment.apply(devRoute: route)
                    }
                }
    }

    private func installNavigation() {
        BakerNavigation.install(fontPreference: environment.settings.fontPreference,
                                textSizePreference: environment.settings.textSizePreference)
    }

    /// Ahead of the first camera open: the capture session is configured (never started) when
    /// the camera is already allowed, and Apple's model availability is read once, off `body`.
    @MainActor
    private func prepareCapture() {
        ApplePhotoAnalysis.refreshAvailability()
        NativeCaptureSession.shared.warmUp()
    }

    /// Leaving the app writes the day's iCloud copy when the user has turned copies on.
    @MainActor
    private func copyToICloud() {
        guard environment.settings.iCloudSnapshots, let snapshots = runtime.cloudSnapshots else { return }
        let settings = environment.settings
        var task = UIBackgroundTaskIdentifier.invalid
        let finish = {
            guard task != .invalid else { return }
            UIApplication.shared.endBackgroundTask(task)
            task = .invalid
        }
        task = UIApplication.shared.beginBackgroundTask(withName: "iCloud diary copy", expirationHandler: finish)
        Task {
            _ = try? await snapshots.snapshot(settings: settings)
            finish()
        }
    }

    @MainActor
    private func bootstrapIfNeeded() async {
        guard !didBootstrap else {
            return
        }

        didBootstrap = true
        if DevRouteGate.isEnabled, let route = DevLaunchArguments.parse(CommandLine.arguments) {
            environment.apply(devRoute: route)
            return
        }

        await environment.bootstrap(
            settingsStore: settingsStore,
            profileLoader: profileLoader
        )
    }
}

enum DevRouteGate {
    static var isEnabled: Bool {
        #if DEBUG || BAKER_INTERNAL_DEV_ROUTES
        true
        #else
        false
        #endif
    }
}

enum DevLaunchArguments {
    static func parse(_ arguments: [String]) -> DevRouteRequest? {
        guard let screen = value(after: "-devScreen", in: arguments),
              DevRouteParser.isSupportedScreenName(screen) else {
            return nil
        }

        let appearance = value(after: "-theme", in: arguments).flatMap(BakerAppearance.init(rawValue:)) ?? .light
        let state = value(after: "-state", in: arguments)

        return DevRouteRequest(
            screenName: screen,
            appearance: appearance,
            state: state
        )
    }

    private static func value(after flag: String, in arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: flag) else {
            return nil
        }

        let valueIndex = arguments.index(after: index)
        guard valueIndex < arguments.endIndex else {
            return nil
        }

        return arguments[valueIndex]
    }
}

