import SwiftUI

enum NativeScanProcessingAnalysisResult {
    case success(ScanReviewPayload)
    case failure(String)
}

struct NativeScanProcessingCover: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var state: ScanProcessingPresentationState
    @State private var analysisTask: Task<Void, Never>?
    @State private var progress = ScanProcessingStage.uploading.progress
    @State private var requestID = UUID()
    @State private var awaitingCloudConsent: Bool
    @State private var activeProvider: PhotoAnalysisProvider

    let imageURI: String
    let l10n: BakerLocalization
    let startsAutomatically: Bool
    let requiresCloudConsent: Bool
    let canSwitchToApple: Bool
    let onGrantCloudConsent: () -> Void
    let onSwitchToApple: () -> Void
    let onAnalyze: (PhotoAnalysisProvider, @escaping @MainActor (ScanProcessingStage) -> Void) async -> NativeScanProcessingAnalysisResult
    let onCompletion: (ScanReviewPayload) async -> String?
    let onCancel: () -> Void
    let onManualEntry: () -> Void
    let onOpenSettings: (() -> Void)?

    init(
        imageURI: String,
        l10n: BakerLocalization, initialState: ScanProcessingPresentationState, startsAutomatically: Bool,
        requiresCloudConsent: Bool = false,
        canSwitchToApple: Bool = false,
        onGrantCloudConsent: @escaping () -> Void = {},
        onSwitchToApple: @escaping () -> Void = {},
        onAnalyze: @escaping (PhotoAnalysisProvider, @escaping @MainActor (ScanProcessingStage) -> Void) async -> NativeScanProcessingAnalysisResult,
        onCompletion: @escaping (ScanReviewPayload) async -> String?,
        onCancel: @escaping () -> Void, onManualEntry: @escaping () -> Void,
        onOpenSettings: (() -> Void)? = nil,
        analysisProvider: PhotoAnalysisProvider = .cloud
    ) {
        self.imageURI = imageURI
        self.l10n = l10n
        _state = State(initialValue: initialState)
        _awaitingCloudConsent = State(initialValue: startsAutomatically && requiresCloudConsent)
        _activeProvider = State(initialValue: analysisProvider)
        self.startsAutomatically = startsAutomatically
        self.requiresCloudConsent = requiresCloudConsent
        self.canSwitchToApple = canSwitchToApple
        self.onGrantCloudConsent = onGrantCloudConsent
        self.onSwitchToApple = onSwitchToApple
        self.onAnalyze = onAnalyze
        self.onCompletion = onCompletion
        self.onCancel = onCancel
        self.onManualEntry = onManualEntry
        self.onOpenSettings = onOpenSettings
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                BakerCircleButton(l10n.text("camera.cancel"), symbol: "xmark") {
                    stopRequest()
                    onCancel()
                }.accessibilityIdentifier("native-scan-processing-cancel")
                Spacer()
                if case .analyzing = state, !awaitingCloudConsent {
                    Text(l10n.text("camera.reading")).bakerType(BakerType.metadataItalic)
                        .foregroundStyle(BakerColors.coverDark.ink2.color)
                }
                Spacer()
                Color.clear.frame(width: 50, height: 1).accessibilityHidden(true)
            }
            BakerCenterField {
                VStack(spacing: 18) {
                    if awaitingCloudConsent {
                        VStack(spacing: 16) {
                            Text(l10n.text("cloudConsent.title"))
                                .bakerType(BakerType.large)
                                .accessibilityAddTraits(.isHeader)
                                .accessibilityIdentifier("native-scan-cloud-consent-title")
                            Text(l10n.text("cloudConsent.message"))
                                .bakerType(BakerType.body)
                                .foregroundStyle(BakerColors.coverDark.ink2.color)
                            VStack(spacing: 8) {
                                BakerActionButton(l10n.text("cloudConsent.allow")) {
                                    awaitingCloudConsent = false
                                    onGrantCloudConsent()
                                    activeProvider = .cloud
                                    send(using: .cloud)
                                }
                                .accessibilityIdentifier("native-scan-cloud-consent-allow")
                                if canSwitchToApple {
                                    BakerActionButton(l10n.text("camera.useApple"), role: .secondary) {
                                        awaitingCloudConsent = false
                                        onSwitchToApple()
                                        activeProvider = .apple
                                        send(using: .apple)
                                    }
                                    .accessibilityIdentifier("native-scan-cloud-consent-apple")
                                }
                                BakerActionButton(l10n.text("camera.cancel"), role: .secondary) {
                                    stopRequest()
                                    onCancel()
                                }
                                .accessibilityIdentifier("native-scan-cloud-consent-cancel")
                            }
                        }
                        .padding(16)
                        .bakerGroupCard()
                    } else if case .failed(let key) = state {
                        VStack(spacing: 16) {
                            Image(systemName: "exclamationmark.circle")
                                .font(.largeTitle)
                                .accessibilityHidden(true)
                            Text(l10n.text("scan.analysisFailedTitle"))
                                .bakerType(BakerType.large)
                                .accessibilityAddTraits(.isHeader)
                                .accessibilityIdentifier("native-scan-processing-failed-state")
                            Text(l10n.text(key)).bakerType(BakerType.body)
                                .foregroundStyle(BakerColors.coverDark.ink2.color)
                            failureActions(key)
                        }
                        .padding(16)
                        .bakerGroupCard()
                    } else if let image = NativeScanPhotoStore.image(imageURI) {
                        Color.clear.aspectRatio(1, contentMode: .fit)
                            .overlay { BakerExposureBreath(image: Image(uiImage: image)) }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(l10n.text("camera.reading"))
                            .accessibilityValue(progress.formatted(.percent.precision(.fractionLength(0))))
                    }
                }.multilineTextAlignment(.center)
            }
        }
        .foregroundStyle(BakerColors.coverDark.ink.color)
        .padding(.horizontal, 16)
        .background(BakerColors.coverDark.paper.color.ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        .preferredColorScheme(.dark)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("native-scan-processing-cover")
        .task {
            guard case .analyzing = state, !awaitingCloudConsent else { return }
            if startsAutomatically { requestAnalysis() }
        }
        .onDisappear { stopRequest() }
    }

    private func failureActions(_ key: String) -> some View {
        let needsSetup = ["scan.cloudConnectFirst", "scan.cloudUnauthorized"].contains(key)
        let retries = !needsSetup && key != "scan.cloudLimit"
        return VStack(spacing: 8) {
            if retries {
                BakerActionButton(l10n.text("feScan.retry"), action: requestAnalysis)
                    .accessibilityIdentifier("native-scan-processing-retry-button")
            }
            if needsSetup, let onOpenSettings {
                BakerActionButton(l10n.text("scan.openSettings")) {
                    stopRequest()
                    onOpenSettings()
                }
                .accessibilityIdentifier("native-scan-processing-settings-button")
            }
            BakerActionButton(l10n.text("feScan.manual"), role: (retries || needsSetup) ? .secondary : .primary) {
                stopRequest()
                onManualEntry()
            }
            .accessibilityIdentifier("native-scan-processing-manual-entry-button")
        }
    }

    private func requestAnalysis() {
        send(using: activeProvider)
    }

    private func send(using provider: PhotoAnalysisProvider) {
        stopRequest()
        let active = requestID
        state = .analyzing
        progress = ScanProcessingStage.uploading.progress
        analysisTask = Task { @MainActor in
            let result = await onAnalyze(provider) { stage in
                guard active == requestID else { return }
                progress = ScanProcessingProgressPolicy.clampedProgress(stage: stage, proposed: stage.progress, previous: progress)
            }
            guard active == requestID, !Task.isCancelled else { return }
            switch result {
            case .success(let payload):
                if let key = await onCompletion(payload), active == requestID, !Task.isCancelled {
                    state = .failed(messageKey: key)
                }
            case .failure(let key):
                state = .failed(messageKey: key)
            }
        }
    }

    private func stopRequest() {
        requestID = UUID()
        analysisTask?.cancel()
        analysisTask = nil
    }
}
