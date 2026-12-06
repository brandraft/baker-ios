import SwiftUI
import BakerLedger

struct NativeSettingsView: View {
    @Environment(BakerRouter.self) private var router
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var scheme
    @State private var diagnostics = false
    @State private var pendingDiagnosticsSent = false
    @State private var diagnosticsSentNotice = 0
    @State private var currentAppIcon = BakerAppIcon.current
    @State private var confirmingErase = false
    @State private var erasing = false
    @State private var eraseFailed = false
    @State private var erasedNotice = 0
    /// Room for "System · Light · Dark" and "kg · lb" with the segment padding, at the current text size.
    @ScaledMetric(relativeTo: .body) private var appearanceWidth: CGFloat = 228
    @ScaledMetric(relativeTo: .body) private var unitsWidth: CGFloat = 132

    let l10n: BakerLocalization
    @Binding var fontPreference: FontPreference
    @Binding var textSizePreference: TextSizePreference
    @Binding var theme: ThemePreference
    @Binding var photoAnalysisProvider: PhotoAnalysisProvider?
    let appleAnalysisAvailable: Bool
    let saveFailed: Bool
    /// Export/import for the on-device diary, which has no account to delete.
    var diaryBackup: NativeDiaryBackupActions?
    var onEraseAllData: (() async throws -> Void)? = nil
    var onReplayOnboarding: (() -> Void)? = nil
    var subscription: BakerPlusModel? = nil
    let proofScrollAnchor: DevProofScrollAnchor?
    var training: TrainingModel? = nil

    private var provider: PhotoAnalysisProvider {
        PhotoAnalysisProvider.effective(
            preference: photoAnalysisProvider,
            appleAvailable: appleAnalysisAvailable,
            subscriptionStatus: subscription?.status
        )
    }
    private var dailyCopies: Bool { diaryBackup?.iCloudSnapshots.wrappedValue == true }

    var body: some View {
        ScrollViewReader { proxy in
            YouPage(title: l10n.text("settings.title")) {
                settingsGroups
                if proofScrollAnchor == .bottom { Color.clear.frame(height: 1).id(proofBottomID).accessibilityHidden(true) }
            }
            .sheet(isPresented: $diagnostics, onDismiss: {
                if pendingDiagnosticsSent {
                    pendingDiagnosticsSent = false
                    diagnosticsSentNotice += 1
                }
            }) {
                NativeDiagnosticsSection(l10n: l10n, store: .shared, onSent: { _ in
                    pendingDiagnosticsSent = true
                }, subscription: subscription, onReplayOnboarding: onReplayOnboarding)
                    .dynamicTypeSize(typeSize).preferredColorScheme(scheme).presentationDragIndicator(.visible)
            }
            .overlay(alignment: .bottom) {
                if diagnosticsSentNotice > 0 {
                    BakerSaveNotice(l10n.text("settings.diagnosticsSentShort"), trigger: diagnosticsSentNotice)
                        .padding(.bottom, 18)
                }
            }
            .alert(l10n.text("settings.eraseTitle"), isPresented: $confirmingErase) {
                Button(l10n.text("settings.eraseConfirm"), role: .destructive) { eraseAllData() }
                Button(l10n.text("common.cancel"), role: .cancel) {}
            } message: {
                Text(l10n.text("settings.eraseMessage"))
            }
            .alert(l10n.text("settings.eraseFailed"), isPresented: $eraseFailed) {
                Button(l10n.text("common.ok"), role: .cancel) {}
            }
            .task {
                #if DEBUG
                if DevLaunchArguments.parse(CommandLine.arguments)?.screenName == "SettingsDiagnostics" { diagnostics = true }
                #endif
            }
            .onAppear {
                currentAppIcon = BakerAppIcon.current
                scrollProofToBottom(proxy)
            }
            .onChange(of: proofScrollAnchor) { _, _ in scrollProofToBottom(proxy) }
        }
    }

    @ViewBuilder private var settingsGroups: some View {
        let summary = SettingsSummary(provider: provider, dailyCopies: dailyCopies,
                                      version: NativeAppVersion.display, l10n: l10n)
        header("settings.display")
        YouGroup {
            preference("s10.appearance", width: appearanceWidth) {
                BakerSegmentedControl([ThemePreference.system, .light, .dark], selection: $theme) { l10n.text("settings." + $0.rawValue) }
                    .accessibilityElement(children: .contain).accessibilityIdentifier("native-settings-appearance")
            }
            YouDivider()
            settingsRow("settings.appIcon", value: l10n.text(currentAppIcon.titleKey), page: .appIcon, id: "app-icon")
            YouDivider()
            menuRow("settings.font") {
                Picker(l10n.text("settings.font"), selection: $fontPreference) {
                    ForEach(FontPreference.allCases, id: \.self) { font in
                        Text(l10n.text("settings.font." + font.rawValue)).tag(font)
                    }
                }
                .pickerStyle(.menu).labelsHidden()
                .accessibilityIdentifier("native-settings-font")
            }
            YouDivider()
            textSizeRow
        }
        header("settings.preferences").padding(.top, BakerSpacing.screen)
        YouGroup {
            if let training {
                preference("s10.units", width: unitsWidth) {
                    BakerSegmentedControl(TrainingWeightUnit.allCases, selection: Binding(
                        get: { training.weightUnit }, set: { unit in Task { _ = await training.change { $0.weightUnit = unit } } }
                    )) { $0.symbol }
                    .accessibilityElement(children: .contain).accessibilityIdentifier("native-settings-weight-unit")
                }
                .disabled(training.busy || !training.loaded)
                .task { if !training.loaded { await training.load() } }
                if training.errorKey != nil { TrainingFailure(model: training) }
                YouDivider()
            }
            settingsRow("settings.photoAnalysis", value: summary.provider, page: .provider, id: "photo-analysis")
            if let subscription {
                YouDivider()
                settingsRow("plus.title", value: subscription.isActive ? l10n.text("plus.activeStatus") : "", page: .plus, id: "plus")
            }
        }
        if diaryBackup != nil || onEraseAllData != nil {
            header("settings.data").padding(.top, BakerSpacing.screen)
            YouGroup {
                if diaryBackup != nil {
                    settingsRow("s10.backups", page: .backups, id: "backups")
                }
                if onEraseAllData != nil {
                    if diaryBackup != nil { YouDivider() }
                    Button(role: .destructive) { confirmingErase = true } label: {
                        HStack {
                            Text(l10n.text("settings.eraseData")).bakerType(BakerType.body)
                                .foregroundStyle(Color.red)
                            Spacer(minLength: 0)
                            if erasing { ProgressView().controlSize(.small) }
                        }
                        .youRow(6).contentShape(Rectangle())
                    }
                    .buttonStyle(YouRowButtonStyle())
                    .disabled(erasing)
                    .accessibilityIdentifier("native-settings-erase-data-row")
                }
            }
            if erasedNotice > 0 {
                BakerSaveNotice(l10n.text("settings.eraseDone"), trigger: erasedNotice)
                    .padding(.horizontal, BakerSpacing.screen + 4).padding(.top, 8)
            }
        }
        header("v2.about").padding(.top, BakerSpacing.screen)
        YouGroup {
            YouLinkRow(title: l10n.text("settings.diagnosticsTitle")) { diagnostics = true }
                .accessibilityIdentifier("native-settings-diagnostics-row")
            YouDivider()
            settingsRow("v2.about", value: summary.version, page: .about, id: "about")
        }
        if saveFailed { YouFootnote(text: l10n.text("settings.saveFailed")) }
    }

    private func eraseAllData() {
        guard !erasing, let onEraseAllData else { return }
        erasing = true
        Task { @MainActor in
            defer { erasing = false }
            do {
                try await onEraseAllData()
                BakerHaptic.warning.fire()
                erasedNotice += 1
            } catch {
                BakerHaptic.warning.fire()
                eraseFailed = true
            }
        }
    }

    private func header(_ key: String) -> some View {
        BakerSectionHeader(l10n.text(key))
            .padding(.horizontal, BakerSpacing.screen).padding(.bottom, 6)
    }

    private var textSizeRow: some View {
        menuRow("settings.textSize") {
            Picker(l10n.text("settings.textSize"), selection: $textSizePreference) {
                ForEach(TextSizePreference.allCases, id: \.self) { size in
                    Text(l10n.text("settings.textSize." + size.rawValue)).tag(size)
                }
            }
            .pickerStyle(.menu).labelsHidden()
            .accessibilityIdentifier("native-settings-text-size")
        }
    }

    private func menuRow<Control: View>(_ key: String, @ViewBuilder control: () -> Control) -> some View {
        let stacked = typeSize.isAccessibilitySize
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout())
        return layout {
            Text(l10n.text(key)).bakerType(BakerType.body)
            if !stacked { Spacer() }
            control()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .youRow(6)
    }

    /// A label and its control on one line when both fit, else stacked. The control's width scales with
    /// the text, so a segment such as "System" never wraps at any size.
    private func preference<Control: View>(_ key: String, width: CGFloat, @ViewBuilder control: () -> Control) -> some View {
        let label = Text(l10n.text(key)).bakerType(BakerType.body).fixedSize()
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                label
                Spacer(minLength: 0)
                control().frame(width: width)
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(l10n.text(key)).bakerType(BakerType.body)
                control().frame(maxWidth: .infinity)
            }
        }
        .youRow(6)
    }

    private func settingsRow(_ key: String, value: String = "", page: SettingsPage, id: String) -> some View {
        YouLinkRow(title: l10n.text(key), value: value) { open(page) }.accessibilityIdentifier("native-settings-" + id + "-row")
    }

    private func open(_ page: SettingsPage) {
        BakerHaptic.selection.fire()
        router.open(page)
    }

    private var proofBottomID: String { "native-settings-proof-bottom" }

    private func scrollProofToBottom(_ proxy: ScrollViewProxy) {
        guard proofScrollAnchor == .bottom else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 300_000_000)
            proxy.scrollTo(proofBottomID, anchor: .bottom)
        }
    }
}

// MARK: - Photo analysis

struct NativeProviderPage: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var scheme
    @State private var showingPlus = false
    let l10n: BakerLocalization
    @Binding var photoAnalysisProvider: PhotoAnalysisProvider?
    let appleAnalysisAvailable: Bool
    @Environment(BakerRouter.self) private var router
    let subscription: BakerPlusModel?

    private var palette: BakerPalette { scheme == .dark ? BakerColors.dark : BakerColors.light }
    private var cloudLocked: Bool { subscription?.status == .inactive }
    private var selected: PhotoAnalysisProvider {
        PhotoAnalysisProvider.effective(
            preference: photoAnalysisProvider,
            appleAvailable: appleAnalysisAvailable,
            subscriptionStatus: subscription?.status
        )
    }

    var body: some View {
        YouPage(title: l10n.text("settings.photoAnalysis")) {
            YouGroup {
                choice(.apple)
                if !appleAnalysisAvailable {
                    Text(l10n.text("settings.appleAnalysisUnavailable")).bakerType(BakerType.metadataItalic)
                        .foregroundStyle(palette.ink2.color).padding(.horizontal, 16).padding(.bottom, 8)
                }
                if subscription != nil {
                    YouDivider()
                    choice(.cloud)
                }
            }
        }
        .modifier(BakerPlusPresentation(subscription: subscription, presented: $showingPlus, l10n: l10n))
        .onChange(of: subscription?.isActive ?? false) { _, active in
            if active && showingPlus { photoAnalysisProvider = .cloud }
        }
        .task {
            #if DEBUG
            if DevLaunchArguments.parse(CommandLine.arguments) != nil, CommandLine.arguments.contains("-plusActive") {
                photoAnalysisProvider = .cloud
            }
            #endif
        }
    }

    private func choice(_ provider: PhotoAnalysisProvider) -> some View {
        let apple = provider == .apple
        let unavailable = apple ? !appleAnalysisAvailable : cloudLocked
        return Button {
            BakerHaptic.selection.fire()
            if !apple && cloudLocked {
                showingPlus = true
            } else {
                photoAnalysisProvider = provider
            }
        } label: {
            HStack {
                (typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(alignment: .center, spacing: 8))) {
                    Text(l10n.text(apple ? "settings.appleIntelligence" : "settings.cloud")).bakerType(BakerType.body)
                        .foregroundStyle(unavailable ? palette.ink2.color : palette.ink.color)
                    if !apple {
                        Text(l10n.text("plus.title"))
                            .bakerType(BakerType.cap)
                            .foregroundStyle(unavailable ? palette.ink.color : palette.ink2.color)
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(palette.paper2.color, in: Capsule())
                            .overlay { Capsule().strokeBorder(palette.ruleStrong.color, lineWidth: 0.5) }
                    }
                }
                Spacer()
                if selected == provider && !unavailable {
                    Image(systemName: "checkmark").accessibilityHidden(true)
                } else if !apple && cloudLocked {
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                        .foregroundStyle(palette.ink3.color).accessibilityHidden(true)
                }
            }
            .youRow(0).contentShape(Rectangle())
        }
        .buttonStyle(YouRowButtonStyle()).disabled(apple && !appleAnalysisAvailable)
        .accessibilityLabel(l10n.text(apple ? "s10.useApple" : "s10.useCloud"))
        .accessibilityAddTraits(selected == provider && !unavailable ? .isSelected : [])
        .accessibilityIdentifier(apple ? "native-settings-photo-analysis" : "native-settings-provider-cloud")
    }
}

// MARK: - App icon

enum BakerAppIcon: String, CaseIterable, Identifiable {
    case automatic
    case paper
    case dark
    case sage
    case ochre
    case obsidian
    case chalk

    var id: String { rawValue }

    var alternateName: String? {
        switch self {
        case .automatic: nil
        case .paper: "AppIconPaper"
        case .dark: "AppIconDark"
        case .sage: "AppIconSage"
        case .ochre: "AppIconOchre"
        case .obsidian: "AppIconObsidian"
        case .chalk: "AppIconChalk"
        }
    }

    var titleKey: String { "settings.appIcon." + rawValue }

    @MainActor static var current: Self {
        let name = UIApplication.shared.alternateIconName
        return allCases.first { $0.alternateName == name } ?? .automatic
    }

    func palette(for scheme: ColorScheme) -> (background: Color, left: Color, topRight: Color, bottomRight: Color) {
        switch self {
        case .automatic:
            return (scheme == .dark ? Self.dark : Self.paper).palette(for: scheme)
        case .paper:
            return (Color(hex: "F5F5F4"), Color(hex: "C4492D"), Color(hex: "C99020"), Color(hex: "3A5F46"))
        case .dark:
            return (Color(hex: "000000"), Color(hex: "E87458"), Color(hex: "EBC05B"), Color(hex: "6FAF84"))
        case .sage:
            return (Color(hex: "000000"), Color(hex: "6FAF84"), Color(hex: "E87458"), Color(hex: "EBC05B"))
        case .ochre:
            return (Color(hex: "000000"), Color(hex: "EBC05B"), Color(hex: "6FAF84"), Color(hex: "E87458"))
        case .obsidian:
            return (Color(hex: "000000"), Color(hex: "EAE5DC"), Color(hex: "B5AEA3"), Color(hex: "90897F"))
        case .chalk:
            return (Color(hex: "F5F5F4"), Color(hex: "1C1B1A"), Color(hex: "6B6660"), Color(hex: "A39E96"))
        }
    }
}

private struct BakerAppIconTile: View {
    @Environment(\.colorScheme) private var scheme
    let icon: BakerAppIcon
    let size: CGFloat

    var body: some View {
        let colors = icon.palette(for: scheme)
        let border = scheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.08)
        Canvas { context, canvasSize in
            let s = canvasSize.width / 160
            context.fill(Path(CGRect(origin: .zero, size: canvasSize)), with: .color(colors.background))
            context.fill(Path(CGRect(x: 30 * s, y: 30 * s, width: 60 * s, height: 100 * s)), with: .color(colors.left))
            context.fill(Path(CGRect(x: 93.6 * s, y: 30 * s, width: 36.4 * s, height: 60 * s)), with: .color(colors.topRight))
            context.fill(Path(CGRect(x: 93.6 * s, y: 93.6 * s, width: 36.4 * s, height: 36.4 * s)), with: .color(colors.bottomRight))
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.2237, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: size * 0.2237, style: .continuous)
                .strokeBorder(border, lineWidth: 0.5)
        }
        .accessibilityHidden(true)
    }
}

struct NativeAppIconPage: View {
    @Environment(\.colorScheme) private var scheme
    @State private var selected = BakerAppIcon.current
    @State private var failed = false
    let l10n: BakerLocalization

    var body: some View {
        let palette = scheme == .dark ? BakerColors.dark : BakerColors.light
        YouPage(title: l10n.text("settings.appIcon")) {
            YouGroup {
                ForEach(Array(BakerAppIcon.allCases.enumerated()), id: \.element.id) { index, icon in
                    if index > 0 { YouDivider(inset: 72) }
                    Button { choose(icon) } label: {
                        HStack(spacing: 14) {
                            BakerAppIconTile(icon: icon, size: 42)
                            Text(l10n.text(icon.titleKey))
                                .bakerType(BakerType.body)
                                .foregroundStyle(palette.textPrimary.color)
                            Spacer(minLength: 0)
                            if selected == icon {
                                Image(systemName: "checkmark")
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(palette.accent.color)
                            }
                        }
                        .youRow(8)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(YouRowButtonStyle())
                    .accessibilityAddTraits(selected == icon ? .isSelected : [])
                    .accessibilityIdentifier("native-settings-app-icon-\(icon.rawValue)")
                }
            }
            if failed {
                YouFootnote(text: l10n.text("settings.appIconFailed"))
            }
        }
        .onAppear { selected = BakerAppIcon.current }
    }

    private func choose(_ icon: BakerAppIcon) {
        guard icon != selected else { return }
        guard UIApplication.shared.supportsAlternateIcons else {
            failed = true
            return
        }
        failed = false
        BakerHaptic.selection.fire()
        Task { @MainActor in
            do {
                try await UIApplication.shared.setAlternateIconName(icon.alternateName)
                selected = BakerAppIcon.current
            } catch {
                selected = BakerAppIcon.current
                failed = true
            }
        }
    }
}

// MARK: - About

struct NativeAboutPage: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(BakerRouter.self) private var router
    let l10n: BakerLocalization
    let colophon: SettingsColophon?

    var body: some View {
        let palette = scheme == .dark ? BakerColors.dark : BakerColors.light
        YouPage(title: l10n.text("v2.about")) {
            VStack(spacing: 6) {
                BakerMark(size: 88).accessibilityHidden(true)
                Text(l10n.text("brand.name")).bakerType(BakerType.large).accessibilityAddTraits(.isHeader)
                Text(l10n.text("mark.aboutVersion", values: ["version": NativeAppVersion.display]))
                    .bakerType(BakerType.metadata).foregroundStyle(palette.ink2.color)
            }
            .frame(maxWidth: .infinity).padding(.top, 18)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("native-settings-colophon")
            if let colophon {
                (typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(alignment: .top, spacing: 10))) {
                    stat(colophon.foodCount, "s10.foods", l10n.text("s10.foodsLabel", values: ["count": colophon.foodCount.formatted()]))
                    stat(colophon.meals, colophon.meals == 1 ? "fe.profileMeal" : "s10.meals",
                         l10n.text(colophon.meals == 1 ? "fe.profileMealOne" : "fe.profileMealCount", values: ["count": colophon.meals.formatted()]))
                    stat(colophon.sessions, colophon.sessions == 1 ? "fe.profileWorkout" : "s10.workouts",
                         l10n.text(colophon.sessions == 1 ? "fe.profileWorkoutOne" : "fe.profileWorkoutCount", values: ["count": colophon.sessions.formatted()]))
                }
                .padding(BakerSpacing.screen).bakerGroupCard()
                .padding(.horizontal, BakerSpacing.screen).padding(.top, BakerSpacing.screen)
            }
            YouGroup {
                YouLinkRow(title: l10n.text("fe.profileLicences")) {
                    BakerHaptic.selection.fire()
                    router.open(.licences)
                }
                .accessibilityIdentifier("native-settings-data-sources")
                YouDivider()
                NativeLegalRows(l10n: l10n, prefix: "native-about")
                if let url = URL(string: NativeAppVersion.supportURL) {
                    YouDivider()
                    Link(destination: url) { YouRowLabel(title: l10n.text("v2.reportABug"), chevron: true) }
                        .accessibilityIdentifier("native-settings-support")
                }
            }
            .buttonStyle(YouRowButtonStyle())
            .padding(.top, 22)
        }
    }

    private func stat(_ count: Int, _ key: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(count.formatted()).bakerType(BakerType.large).monospacedDigit()
            Text(l10n.text(key)).bakerType(BakerType.metadataItalic)
        }
        .frame(maxWidth: .infinity).accessibilityElement(children: .ignore).accessibilityLabel(label)
    }
}

/// Version and support link shown in Settings → About.
enum NativeAppVersion {
    /// Public support and bug-report guide on GitHub.
    static let supportURL = "https://github.com/brandraft/baker-ios/blob/main/SUPPORT.md"

    /// `CFBundleShortVersionString`, e.g. `1.0.0`; Open Food Facts sees it in the User-Agent.
    static var short: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
    }

    static var display: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info?["CFBundleVersion"] as? String ?? "0"
        return "\(short) (\(build))"
    }
}

/// One Settings page, pushed on the root path by `BakerRouter.open(_:)`. Settings, You and the
/// pages themselves push only through the router, so every page lands on top of the one it came from.
struct NativeSettingsPageView: View {
    let page: SettingsPage
    let l10n: BakerLocalization
    @Binding var photoAnalysisProvider: PhotoAnalysisProvider?
    let appleAnalysisAvailable: Bool
    let diaryBackup: NativeDiaryBackupActions?
    let subscription: BakerPlusModel?
    let dailyCopy: Bool
    /// Loaded by Settings before any page is pushed, so Backups and About never pop their counts in.
    let colophon: SettingsColophon?

    var body: some View {
        switch page {
        case .plus:
            if let subscription { NativeBakerPlusPage(model: subscription, l10n: l10n) }
        case .appIcon:
            NativeAppIconPage(l10n: l10n)
                .accessibilityIdentifier("native-settings-app-icon-page")
        case .provider:
            NativeProviderPage(l10n: l10n, photoAnalysisProvider: $photoAnalysisProvider,
                               appleAnalysisAvailable: appleAnalysisAvailable, subscription: subscription)
                .accessibilityIdentifier("native-settings-provider-page")
        case .backups:
            if let diaryBackup {
                NativeBackupPage(l10n: l10n, actions: diaryBackup, counts: colophon)
                    .accessibilityIdentifier("native-settings-backups-page")
            }
        case .about:
            NativeAboutPage(l10n: l10n, colophon: colophon)
                .accessibilityIdentifier("native-settings-about-page")
        case .licences:
            NativeLegalInfoView(title: l10n.text("fe.profileLicences"), message: ([l10n.text("settings.trademarksDetail"), l10n.text("settings.dataSourcesDetail")] + ["InstrumentSerif", "Newsreader"].compactMap { family in
                Bundle.main.url(forResource: family + "-OFL", withExtension: "txt", subdirectory: "Fonts")
                    .flatMap { try? String(contentsOf: $0, encoding: .utf8) }.map(BakerLicenceText.unwrapped)
            }).joined(separator: "\n\n"),
                                accessibilityIdentifier: "native-licences-info")
        case .privacy, .privacyPolicy:
            NativeLegalInfoView(title: l10n.text("settings.privacyPolicy"), message: l10n.text("settings.privacyPolicyBody"),
                                linkTitle: l10n.text("settings.privacyPolicyOnline"), linkURL: URL(string: "https://github.com/brandraft/baker-ios/blob/main/PRIVACY.md"),
                                accessibilityIdentifier: "native-privacy-info")
        case .terms:
            NativeLegalInfoView(title: l10n.text("settings.terms"), message: l10n.text("settings.termsBody"),
                                linkTitle: l10n.text("settings.appleStandardEula"),
                                linkURL: URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/"),
                                accessibilityIdentifier: "native-terms-info")
        }
    }
}

/// Privacy Policy and Terms & Conditions, as Privacy and About both list them.
struct NativeLegalRows: View {
    @Environment(BakerRouter.self) private var router
    let l10n: BakerLocalization
    let prefix: String

    var body: some View {
        YouLinkRow(title: l10n.text("settings.privacyPolicy")) { open(.privacyPolicy) }
            .accessibilityIdentifier(prefix + "-policy")
        YouDivider()
        YouLinkRow(title: l10n.text("settings.terms")) { open(.terms) }
            .accessibilityIdentifier(prefix + "-terms")
    }

    private func open(_ page: SettingsPage) {
        BakerHaptic.selection.fire()
        router.open(page)
    }
}

struct NativeLegalInfoView: View {
    let title: String
    let message: String
    var linkTitle: String?
    var linkURL: URL?
    var accessibilityIdentifier = "native-legal-info"

    var body: some View {
        YouPage(title: title) {
            if let linkTitle, let linkURL {
                YouGroup {
                    Link(destination: linkURL) { YouRowLabel(title: linkTitle, chevron: true) }
                        .buttonStyle(YouRowButtonStyle())
                }
                .padding(.top, 18)
            }
            Text(message)
                .bakerType(BakerType.body)
                .foregroundStyle(BakerSemanticColor.primaryLabel.color)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .bakerGroupCard()
                .padding(.horizontal, BakerSpacing.screen).padding(.top, 22)
        }
        .accessibilityIdentifier(accessibilityIdentifier)
    }
}

struct YouPage<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0, content: content).padding(.vertical, 16)
        }
        .bakerPaperGround().navigationTitle(title).navigationBarTitleDisplayMode(.inline)
    }
}

struct YouGroup<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0, content: content)
            .frame(maxWidth: .infinity, alignment: .leading).bakerGroupCard().padding(.horizontal, BakerSpacing.screen)
    }
}

/// A grouped row's insets: 16 pt sides, the row's own vertical padding, a 44 pt target. At accessibility
/// sizes the text grows past 44 pt, so the padding is at least 12 pt and type never touches a hairline.
private struct YouRowInsets: ViewModifier {
    let vertical: CGFloat
    @Environment(\.dynamicTypeSize) private var typeSize
    func body(content: Content) -> some View {
        content.padding(.horizontal, 16)
            .padding(.vertical, typeSize.isAccessibilitySize ? max(vertical, 12) : vertical)
            .frame(minHeight: 44)
    }
}

extension View {
    func youRow(_ vertical: CGFloat) -> some View { modifier(YouRowInsets(vertical: vertical)) }
}

struct YouDivider: View {
    var inset: CGFloat = 16
    var body: some View { Divider().padding(.leading, inset).accessibilityHidden(true) }
}

struct YouRowLabel: View {
    let title: String
    var value = ""
    var chevron = false
    /// A token value (an address, a version) that must not break mid-word: it scales to one line instead.
    var oneLine = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack {
            (typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())) {
                Text(title).bakerType(BakerType.body)
                if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                if !value.isEmpty {
                    Text(value).bakerType(BakerType.metadataItalic).monospacedDigit()
                        .lineLimit(oneLine ? 1 : nil).minimumScaleFactor(oneLine && typeSize.isAccessibilitySize ? 0.5 : 1)
                        .foregroundStyle(BakerSemanticColor.secondaryLabel.color)
                }
            }
            if chevron {
                if typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                Image(systemName: "chevron.right").imageScale(.small).accessibilityHidden(true)
            }
        }
        .youRow(6).contentShape(Rectangle())
    }
}

/// A tappable row whose background shows the press, as `.row.tap:active` does.
struct YouRowButtonStyle: ButtonStyle {
    @Environment(\.colorScheme) private var scheme
    func makeBody(configuration: Configuration) -> some View {
        let palette = scheme == .dark ? BakerColors.dark : BakerColors.light
        configuration.label.background(configuration.isPressed ? palette.fill.color : .clear)
    }
}

struct YouLinkRow: View {
    let title: String
    var value: String = ""
    let action: () -> Void
    var body: some View {
        Button(action: action) { YouRowLabel(title: title, value: value, chevron: true) }
            .buttonStyle(YouRowButtonStyle())
            .accessibilityElement(children: .combine)
    }
}

/// The one line of helper copy a You page may carry, under its last group.
struct YouFootnote: View {
    var symbol: String? = nil
    let text: String
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let palette = scheme == .dark ? BakerColors.dark : BakerColors.light
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if let symbol { Image(systemName: symbol).bakerType(BakerType.foot).accessibilityHidden(true) }
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .bakerType(BakerType.foot)
        .foregroundStyle(palette.textSecondary.color)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, BakerSpacing.screen + 16).padding(.top, 10)
    }
}
