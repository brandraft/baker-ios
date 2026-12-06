import SwiftUI

/// Welcome, setup (02–07) and Ready (08) on one navigation stack, so Begin pushes About you and
/// every back is the system's. The flow owns its path and its two endings: Reference's Start
/// saves the target; Ready's Start records a skipped setup (D1).
struct NativeEntryFlow: View {
    @EnvironmentObject private var environment: BakerAppEnvironment
    let profileService: (any ProfileService)?
    var subscription: BakerPlusModel? = nil
    var onSubscribed: (() -> Void)? = nil
    @State private var path: [OnboardingRoute] = []
    @State private var saving = false
    @State private var saveFailed = false
    @State private var showingPlus = false
    /// Set before a pop the flow makes itself, so the back haptic stays quiet.
    @State private var quietPop = false
    private let l10n = BakerLocalization()
    private let formatter = NutritionFormatter()

    /// Setup opened from the app (D1): About you is the first screen, with no Welcome beneath it.
    private var fromApp: Bool { environment.referenceSetupReturn != nil }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if fromApp {
                    screen(.gender)
                } else {
                    NativeWelcomeV2(l10n: l10n) { path.append(.gender) }
                }
            }
            .navigationDestination(for: OnboardingRoute.self) { route in screen(route) }
        }
        .scrollDismissesKeyboard(.interactively)
        .modifier(BakerPlusPresentation(subscription: subscription, presented: $showingPlus, l10n: l10n))
        .onChange(of: subscription?.isActive ?? false) { _, active in
            if active && showingPlus { onSubscribed?() }
        }
        .onChange(of: environment.rootDestination, initial: true) { _, destination in
            let next = Self.path(for: destination, fromApp: fromApp)
            if next.count < path.count { quietPop = true }
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { path = next }
        }
        .onChange(of: path.count) { previous, current in
            // Back is impact-light, for the back button and swipe-back alike.
            guard current < previous else { quietPop = false; return }
            if quietPop { quietPop = false } else { BakerHaptic.light.fire() }
        }
    }

    /// Welcome has nothing pushed; a step (a DEBUG route or unfinished setup) opens with the
    /// screens before it, so it has the real flow's back button. From the app, About you is the
    /// root, so it is not pushed.
    static func path(for destination: RootDestination, fromApp: Bool = false) -> [OnboardingRoute] {
        guard case .onboarding(let route) = destination else { return [] }
        let path = NativeOnboardingStep.path(to: route)
        return fromApp && path.first == .gender ? Array(path.dropFirst()) : path
    }

    @ViewBuilder private func screen(_ route: OnboardingRoute) -> some View {
        if let step = NativeOnboardingStep.step(for: route) {
            // From the app, Skip has nothing to skip to: Back on About you leaves setup instead.
            OnboardingStepScreen(title: l10n.text(Self.titleKey(step)), progress: step.progress, l10n: l10n,
                                 onSkip: fromApp ? nil : skipTapped,
                                 onLeave: fromApp && route == .gender ? leave : nil) {
                content(step)
            } footer: {
                footer(step)
            }
            // A container, so the screen's identifier does not replace its controls' own.
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("native-root-onboarding-\(route.rawValue)")
        } else {
            OnboardingStepScreen(title: nil, progress: nil, l10n: l10n, onSkip: nil) {
                VStack(spacing: 20) {
                    OnboardingReady(l10n: l10n)
                    onboardingPlusCard
                }
            } footer: {
                VStack(spacing: 8) {
                    failure
                    BakerPrimaryButton(l10n.text("v2.start"), loading: saving, action: skip)
                        .accessibilityIdentifier("native-onboarding-ready-start")
                }
            }
            // A container, so the screen's identifier does not replace its controls' own.
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("native-root-onboarding-\(route.rawValue)")
        }
    }

    static func titleKey(_ step: NativeOnboardingStep) -> String {
        switch step {
        case .aboutYou: "v2.aboutYou"
        case .activity: "s9.activityGroup"
        case .pace: "fe.entry.pace"
        case .floor: "fe.entry.floor"
        case .outlook: "fe.entry.outlook"
        case .reference: "fe.entry.reference"
        }
    }

    @ViewBuilder private func content(_ step: NativeOnboardingStep) -> some View {
        switch step {
        case .aboutYou:
            OnboardingAboutYou(l10n: l10n, formatter: formatter)
        case .activity:
            OnboardingActivity(l10n: l10n, advance: chooseActivity)
        case .pace:
            OnboardingPace(l10n: l10n, formatter: formatter)
        case .floor:
            OnboardingFloor(l10n: l10n, formatter: formatter)
        case .outlook:
            OnboardingOutlook(l10n: l10n, formatter: formatter)
        case .reference:
            VStack(spacing: 20) {
                OnboardingReference(l10n: l10n, formatter: formatter)
                onboardingPlusCard
            }
        }
    }

    @ViewBuilder private var onboardingPlusCard: some View {
        if let subscription, !subscription.isActive, !fromApp {
            OnboardingPlusCard(l10n: l10n) { showingPlus = true }
        }
    }

    @ViewBuilder private func footer(_ step: NativeOnboardingStep) -> some View {
        switch step {
        case .activity:
            EmptyView()  // A single tap advances (FE-RULINGS 03).
        case .floor:
            VStack(spacing: 13) {  // The gallery's two stacked actions, 8 px apart.
                if let keep = environment.onboardingDraft.calorieInput.flatMap({ PaceFloor.keep(for: $0) }) {
                    BakerPrimaryButton(l10n.text("fe.entry.keep", values: ["target": formatter.integer(keep.target)])) {
                        BakerHaptic.light.fire()
                        // The kept pace is stored with the target it calculates, never a clamped one.
                        environment.setOnboardingPace(keep.paceKg)
                        advance(.floor)
                    }
                    .accessibilityIdentifier("native-onboarding-floor-keep")
                }
                BakerOutlineButton(l10n.text("fe.entry.changePace"), action: changePace)
                    .accessibilityIdentifier("native-onboarding-floor-change")
            }
        case .reference:
            VStack(spacing: 8) {
                failure
                BakerPrimaryButton(l10n.text("v2.start"), loading: saving) { advance(.reference) }
                    .accessibilityIdentifier("native-onboarding-start")
            }
        case .aboutYou, .pace, .outlook:
            BakerPrimaryButton(l10n.text("v2.continue"), heldReason: heldReason(step)) {
                BakerHaptic.light.fire()
                advance(step)
            }
            .accessibilityIdentifier("native-onboarding-continue")
        }
    }

    @ViewBuilder private var failure: some View {
        if saveFailed {
            Text(l10n.text("onboarding.completionFailed"))
                .bakerGroupHeader()
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("native-onboarding-completion-error")
        }
    }

    /// Why Continue waits: the one answer the step still needs.
    private func heldReason(_ step: NativeOnboardingStep) -> String? {
        let draft = environment.onboardingDraft
        switch step {
        case .aboutYou where draft.gender == nil: return l10n.text("fe.entry.needSex")
        case .pace where draft.goal == nil: return l10n.text("fe.entry.needGoal")
        default: return step.routes.allSatisfy(environment.canAdvanceOnboarding(from:)) ? nil : l10n.text("fe.entry.needAnswer")
        }
    }

    private func advance(_ step: NativeOnboardingStep) {
        saveFailed = false
        guard step.routes.allSatisfy(environment.canAdvanceOnboarding(from:)) else { return }
        if let next = step.next(for: environment.onboardingDraft) {
            path.append(next)
        } else {
            finish { try await environment.completeOnboarding(profileService: profileService, allowLocalCompletion: environment.currentDevRoute != nil) }
        }
    }

    /// Activity's single tap: the check lands, then the next step pushes.
    private func chooseActivity() {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(BakerMotion.micro))
            guard path.last == .activity else { return }
            advance(.activity)
        }
    }

    private func changePace() {
        guard let pace = path.lastIndex(of: .goal), pace + 1 < path.endIndex else { return }
        path.removeSubrange((pace + 1)...)
    }

    private func leave() {
        BakerHaptic.light.fire()
        environment.cancelReferenceSetup()
    }

    private func skipTapped() {
        BakerHaptic.light.fire()
        saveFailed = false
        path.append(.ready)
    }

    private func skip() {
        finish { try await environment.skipOnboarding(profileService: profileService, allowLocalCompletion: environment.currentDevRoute != nil) }
    }

    private func finish(_ save: @escaping @MainActor () async throws -> Void) {
        guard !saving else { return }
        saving = true
        Task { @MainActor in
            do {
                try await save()
                BakerHaptic.success.fire()
            } catch {
                BakerHaptic.warning.fire()
                saveFailed = true
            }
            saving = false
        }
    }
}

/// App Loading (14): the canonical mark alone over a quiet rule, while the diary opens.
struct NativeAppLoading: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: 23) {
            BakerMark(size: 69)
            Rectangle().fill(scheme.entryPalette.ruleStrong.color).frame(width: 52, height: 1)
        }
        // Centred on the whole screen, as Welcome's composition is, not on the safe area.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
        .bakerPaperGround()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(BakerLocalization().text(.commonLoading))
        .accessibilityIdentifier("native-root-loading")
    }
}
