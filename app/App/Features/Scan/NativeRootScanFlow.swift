import SwiftUI
import UIKit

extension NativeRootView {
    var describeProvider: PhotoAnalysisProvider {
        .effective(
            preference: environment.settings.photoAnalysisProvider,
            appleAvailable: ApplePhotoAnalysis.isTextAvailable,
            subscriptionStatus: subscription?.status,
            arguments: CommandLine.arguments
        )
    }

    func describeContext(foodService: FoodBankMealService) -> NativeDescribeContext? {
        let hasDevRoute = environment.currentDevRoute != nil
        return NativeDescribeContextFactory.make(
            service: foodService,
            provider: describeProvider,
            connection: subscription,
            analysisService: analysisService,
            hasDevRoute: hasDevRoute,
            requiresCloudConsent: { [subscription] in
                subscription != nil && subscription?.status != .inactive && CloudScanConsentStore.requiresConsent(for: .cloud, hasDevRoute: hasDevRoute)
            },
            onGrantCloudConsent: { CloudScanConsentStore.grant() },
            onSwitchToApple: { setting(\.photoAnalysisProvider).wrappedValue = .apple },
            failureKey: analysisFailureKey
        )
    }

    func analysisFailureKey(_ error: Error, provider: PhotoAnalysisProvider) -> String {
        if (error as? MealAnalysisError) == .notFood { return "scan.cloudNotFood" }
        if provider == .apple { return (error as? OnDeviceAnalysisError)?.messageKey ?? "scan.appleAnalysisFailed" }
        return CloudScanMessage.key(for: error)
    }

    @ViewBuilder
    func nativeCameraCaptureCover(
        moment: FoodLogMoment? = nil,
        appearance: BakerAppearance,
        l10n: BakerLocalization,
        formatter: NutritionFormatter
    ) -> some View {
        let seed = appRouteSeed(for: .today, appearance: appearance)
        let provider = selectedPhotoAnalysisProvider
        let cloudAvailable = subscription != nil && subscription?.status != .inactive
        NativeCaptureSurface(
            entry: cameraEntry, canReadPackets: barcodeLookup != nil,
            l10n: l10n, formatter: formatter, contentColorScheme: preferredColorScheme ?? colorScheme, provider: provider,
            changeProvider: (ApplePhotoAnalysis.isAvailable && cloudAvailable) ? { setting(\.photoAnalysisProvider).wrappedValue = provider == .apple ? .cloud : .apple } : nil,
            fixture: NativeCaptureFixture.logPhoto ?? NativeCameraCaptureProofState.from(seed.state).map { NativeCaptureFixture(proofState: $0) },
            onCancel: appRouter.dismissPresented,
            onManualEntry: {
                dismissCoverThenPresent(.manualEntry(ManualEntryPayload(moment: moment)))
            },
            onCapturedImage: { imageURI in
                appRouter.cover(.scanProcessing(localImageID: imageURI, moment: moment))
            },
            onFood: { food, grams in dismissCoverThenPresent(.manualEntry(ManualEntryPayload(moment: moment, selectedFood: food, selectedGrams: grams))) }
        )
        .preferredColorScheme(.dark)
    }

    @ViewBuilder
    func nativeScanProcessingCover(
        localImageID: String, moment: FoodLogMoment?,
        appearance: BakerAppearance,
        l10n: BakerLocalization,
        formatter: NutritionFormatter
    ) -> some View {
        let seed = appRouteSeed(for: .today, appearance: appearance)
        let hasDevRoute = environment.currentDevRoute != nil
        let provider = selectedPhotoAnalysisProvider
        NativeScanProcessingCover(
            imageURI: localImageID,
            l10n: l10n,
            initialState: seed.state == .error ? .failed(messageKey: "scan.analysisFailedMessage") : .analyzing,
            startsAutomatically: ScanProcessingPolicy.startsAutomatically(hasDevRoute: hasDevRoute) || (hasDevRoute && CommandLine.arguments.contains("-logPhotoFixture")),
            requiresCloudConsent: subscription != nil && subscription?.status != .inactive && CloudScanConsentStore.requiresConsent(for: provider, hasDevRoute: hasDevRoute),
            canSwitchToApple: ApplePhotoAnalysis.isAvailable,
            onGrantCloudConsent: { CloudScanConsentStore.grant() },
            onSwitchToApple: { setting(\.photoAnalysisProvider).wrappedValue = .apple },
            onAnalyze: { provider, reportStage in
                await analyzePhoto(localImageID: localImageID, seed: seed, provider: provider, reportStage: reportStage)
            },
            onCompletion: { payload in
                // Every analysis is reviewed before anything is saved.
                var review = payload
                review.moment = moment
                appRouter.cover(.scanResult(review))
                return nil
            },
            onCancel: {
                CapturedPhotoCleanup.removeTemporaryPhoto(uri: localImageID)
                appRouter.dismissPresented()
            },
            onManualEntry: {
                CapturedPhotoCleanup.removeTemporaryPhoto(uri: localImageID)
                dismissCoverThenPresent(.manualEntry(ManualEntryPayload(moment: moment)))
            },
            onOpenSettings: {
                CapturedPhotoCleanup.removeTemporaryPhoto(uri: localImageID)
                appRouter.dismissPresented()
                appRouter.open(.provider)
            },
            analysisProvider: provider
        )
        .preferredColorScheme(.dark)
    }

    var selectedPhotoAnalysisProvider: PhotoAnalysisProvider {
        .effective(
            preference: environment.settings.photoAnalysisProvider,
            appleAvailable: ApplePhotoAnalysis.isAvailable,
            subscriptionStatus: subscription?.status,
            arguments: CommandLine.arguments
        )
    }

    @MainActor
    func analyzePhoto(
        localImageID: String,
        seed: DevRouteSeed,
        provider: PhotoAnalysisProvider,
        reportStage: @escaping @MainActor (ScanProcessingStage) -> Void = { _ in }
    ) async -> NativeScanProcessingAnalysisResult {
        if ScanProcessingPolicy.canUseOfflineFixtures(hasDevRoute: environment.currentDevRoute != nil) {
            if seed.state == .error {
                return .failure("scan.analysisFailedMessage")
            }
            // Deterministic dev-route stage walk so screenshots render the ring
            // stack mid-pipeline rather than snapping straight to done.
            reportStage(.uploaded)
            reportStage(.providerResponded)
            return .success(ScanReviewPayload(analysis: ScanDevFixtures.annotatedPhotoAnalysis(provider: provider),
                                              imageURI: ScanDevFixtures.photoURI, regions: ScanDevFixtures.annotatedPhotoRegions))
        }

        guard let analysisService else {
            return .failure("scan.analysisUnavailableMessage")
        }

        do {
            guard let url = URL(string: localImageID), url.isFileURL else { throw MealAnalysisError.invalidInput }
            let processed = try MealPhotoPreprocessor.process(imageData: Data(contentsOf: url))
            let scale = CapturedPhotoScaleStore.load(for: url)
            reportStage(.uploaded)
            let analysis = try await analysisService.analyze(.photo(processed.data, scale: scale), provider: provider)
            reportStage(.providerResponded)
            return .success(ScanReviewPayload(analysis: analysis, imageURI: localImageID, storageMealType: .lunch))
        } catch {
            return .failure(analysisFailureKey(error, provider: provider))
        }
    }

    func reviewAnalysis(_ payload: ScanReviewPayload) -> MealAnalysis {
        var analysis = payload.analysis
        if environment.currentDevRoute != nil {
            // Fixture routes show the provider the capture asked for (`--analysis=apple`).
            analysis.provider = selectedPhotoAnalysisProvider
            analysis.model = ScanDevFixtures.model(for: selectedPhotoAnalysisProvider)
        }
        return analysis
    }

    @ViewBuilder
    func nativeScanResultCover(
        payload: ScanReviewPayload,
        appearance: BakerAppearance,
        l10n: BakerLocalization,
        formatter: NutritionFormatter
    ) -> some View {
        let seed = appRouteSeed(for: .today, appearance: appearance)
        let day = payload.moment?.day ?? todaySnapshot(for: seed).dateString
        let snapshot = todaySnapshot(for: seed, day: day)
        let loggedAt = payload.moment?.time ?? manualEntryLoggedAt(payload: ManualEntryPayload(), seed: seed)
        if let foodService {
            NativeScanReviewView(
                model: ScanReviewModel(analysis: self.reviewAnalysis(payload), service: foodService, day: day,
                                       loggedAt: loggedAt, mealType: payload.storageMealType),
                source: payload.imageURI.map { .photo(imageURI: $0) } ?? .description(payload.analysis.text ?? ""),
                loggedAt: loggedAt, daySummary: snapshot.summary, devStage: payload.devStage, regions: payload.regions,
                l10n: l10n, formatter: formatter, proofScrollAnchor: devAccessibilityOptions.scrollAnchor,
                onCancel: {
                    CapturedPhotoCleanup.removeTemporaryPhoto(uri: payload.imageURI)
                    appRouter.dismissPresented()
                },
                onRetake: payload.imageURI == nil ? nil : {
                    CapturedPhotoCleanup.removeTemporaryPhoto(uri: payload.imageURI)
                    if !NativeScannerFixture.isActive { NativeCaptureSession.shared.open() }
                    cameraEntry = .today
                    appRouter.cover(payload.moment.map(BakerCover.logCamera) ?? .cameraCapture)
                },
                onSaved: { meal in
                    CapturedPhotoCleanup.removeTemporaryPhoto(uri: payload.imageURI)
                    BakerHaptic.success.fire()
                    mealSavedFromSheet(meal, seed: seed, day: day)
                    appRouter.dismissPresented()
                }
            )
            .environment(\.colorScheme, preferredColorScheme ?? colorScheme)
        } else {
            Text(l10n.text("scan.analysisUnavailableMessage"))
                .padding()
                .onTapGesture { appRouter.dismissPresented() }
        }
    }
}


/// Confidence is surfaced as a coarse high/medium/low label, never a
/// raw percentage: the model's 0-1 score is not calibrated enough to show
/// two-digit precision to users (QA: bare "90%" read as fake precision).
func scanConfidenceLabel(_ confidence: Double, l10n: BakerLocalization) -> String {
    l10n.text(ScanConfidenceLevel(confidence: confidence).localizationKey)
}

