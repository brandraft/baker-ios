import SwiftUI
import BakerLedger

extension NativeRootView {
    func nativeProfileScreen(
        seed: DevRouteSeed,
        l10n: BakerLocalization,
        formatter: NutritionFormatter
    ) -> some View {
        let profile = environment.currentDevRoute == nil ? environment.profile ?? .withoutReference : seed.profile
        return NativeProfileView(
            profile: profile,
            onSave: { kg, day in
                if skippedDiary {
                    environment.beginReferenceSetup(from: .profile)
                    environment.setOnboardingWeightKg(kg)
                    environment.onboardingDraft.pendingWeighIn = LedgerWeightEntry(day: day, kg: kg, updatedAt: Date())
                } else {
                    let current = environment.currentDevRoute == nil ? environment.profile ?? profile : profile
                    try await saveEditedProfile(WeighInPreview.saving(kg, on: day, to: current))
                }
            },
            today: YouDates.today(fixtureDay: environment.currentDevRoute == nil ? nil : seed.todayLog.date),
            ledger: diaryLedger,
            fixture: environment.currentDevRoute != nil ? YouDevFixtures.history(seed: seed, gaps: true) : nil,
            l10n: l10n,
            formatter: formatter,
            onEditProfile: editProfileTapped,
            proofScrollAnchor: devAccessibilityOptions.scrollAnchor,
            proofSection: YouDevFixtures.profileAnchor(environment.currentDevRoute?.screenName),
            forceContrast: usesIncreasedContrast
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("native-profile-list")
    }

    var diaryBackupActions: NativeDiaryBackupActions? {
        backupService.map { service in
            NativeDiaryBackupActions(
                export: { try await service.exportBackup(settings: environment.settings) },
                importBackup: { url in
                    let summary = try await service.importBackup(from: url, preserving: environment.settings)
                    if let profile = try? await profileService?.fetchProfile() {
                        if case .app = environment.rootDestination {
                            environment.profile = profile
                        } else {
                            environment.completeBootstrap(profile: profile)
                        }
                    }
                    todayModel.visibility.reset()
                    todayModel.refresh(profile: environment.profile)
                    await todayModel.awaitCurrentLoad()
                    // Training reads the restored diary too, which also drops a rest alert the import ended.
                    await trainingModel.load()
                    return summary
                },
                iCloudSnapshots: setting(\.iCloudSnapshots), settings: { environment.settings }, historyChanged: {
                    todayModel.visibility.reset()
                    todayModel.refresh(profile: environment.profile ?? environment.currentDevRouteSeed?.profile, mealChanged: true)
                    await todayModel.awaitCurrentLoad()
                    await loadSettingsColophon()
                }
            )
        }
    }

    func nativeSettingsScreen(
        l10n: BakerLocalization
    ) -> some View {
        NativeSettingsView(
            l10n: l10n,
            fontPreference: setting(\.fontPreference),
            textSizePreference: setting(\.textSizePreference),
            theme: setting(\.theme),
            photoAnalysisProvider: setting(\.photoAnalysisProvider),
            appleAnalysisAvailable: ApplePhotoAnalysis.isAvailable || ApplePhotoAnalysis.isTextAvailable,
            saveFailed: settingsSaveFailed,
            diaryBackup: diaryBackupActions,
            onEraseAllData: backupService.map { service in
                {
                    try await service.eraseAllData(preserving: environment.settings)
                    CapturedPhotoCleanup.eraseAllTemporaryPhotos()
                    CloudScanConsentStore.reset()
                    environment.profile = nil
                    environment.onboardingDraft = OnboardingDraft()
                    todayUndo = nil
                    todayUndoFailed = false
                    locallySavedMeals = []
                    repeatedFixtureItems = [:]
                    todayModel.visibility.reset()
                    todayModel.refresh(profile: nil, mealChanged: true)
                    await todayModel.awaitCurrentLoad()
                    await trainingModel.load()
                    await loadSettingsColophon()
                }
            },
            onReplayOnboarding: {
                #if DEBUG
                appRouter.dismissPresented()
                appRouter.popToRoot()
                environment.replayOnboarding()
                #endif
            },
            subscription: subscription,
            proofScrollAnchor: devAccessibilityOptions.scrollAnchor,
            training: trainingModel
        )
        .accessibilityIdentifier("native-settings-form")
        .task { await loadSettingsColophon() }
    }

    func loadSettingsColophon() async {
        settingsColophon = try? await foodService?.colophon()
    }

    func setting<Value>(_ key: WritableKeyPath<AppSettings, Value>) -> Binding<Value> {
        Binding(get: { environment.settings[keyPath: key] }, set: { value in updateSettings { $0[keyPath: key] = value } })
    }

    func updateSettings(_ mutate: (inout AppSettings) -> Void) {
        var settings = environment.settings
        mutate(&settings)
        environment.settings = settings
        settingsSaveFailed = false

        guard let settingsStore else {
            return
        }

        let previousSaveTask = settingsSaveTask
        settingsSaveTask = Task {
            await previousSaveTask?.value
            do {
                try await settingsStore.save(settings)
                await MainActor.run {
                    settingsSaveFailed = false
                }
            } catch {
                await MainActor.run {
                    settingsSaveFailed = true
                }
            }
        }
    }

    func editableProfile(
        appearance: BakerAppearance
    ) -> Profile {
        environment.profile ?? appRouteSeed(for: .profile, appearance: appearance).profile
    }

    /// A skipped diary (D1) has no profile to edit, so Edit starts setup instead of a sample sheet.
    var skippedDiary: Bool { environment.profile == nil && environment.currentDevRoute == nil }

    func editProfileTapped() {
        if skippedDiary { environment.beginReferenceSetup(from: .profile) } else { appRouter.present(.editProfile) }
    }

    @MainActor
    func saveEditedProfile(_ profile: Profile) async throws {
        guard !skippedDiary else {
            appRouter.dismissPresented()
            environment.beginReferenceSetup(from: .profile)
            return
        }
        let savedProfile: Profile
        if let profileService {
            savedProfile = try await profileService.saveProfile(profile)
        } else {
            savedProfile = profile
        }

        environment.profile = savedProfile
        environment.onboardingDraft = OnboardingDraft(profile: savedProfile)
    }

}

func nativeProfileGenderTitle(_ gender: Gender, l10n: BakerLocalization) -> String {
    switch gender {
    case .male:
        return l10n.text("onboarding.male")
    case .female:
        return l10n.text("onboarding.female")
    }
}

func nativeProfileGoalTitle(_ goal: Goal, l10n: BakerLocalization) -> String {
    switch goal {
    case .lose:
        return l10n.text("onboarding.lose")
    case .maintain:
        return l10n.text("onboarding.maintain")
    case .gain:
        return l10n.text("onboarding.gain")
    }
}
