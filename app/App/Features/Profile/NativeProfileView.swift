import SwiftUI
import BakerLedger

/// You: the person, their daily target and how it is built, their weight and their month of training.
struct NativeProfileView: View {
    @Environment(\.locale) private var locale
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(BakerRouter.self) private var router
    @State private var model: YouHistoryModel
    @State private var months = 3
    @State private var loggingWeight = false
    let onSave: @MainActor (Double, String) async throws -> Void
    let profile: Profile
    let today: String
    let l10n: BakerLocalization
    let formatter: NutritionFormatter
    let onEditProfile: () -> Void
    let proofScrollAnchor: DevProofScrollAnchor?
    let proofSection: String?
    let forceContrast: Bool

    /// `ledger` is the app's own diary, the one every save writes through, so You reads what was just logged.
    init(profile: Profile, onSave: @escaping @MainActor (Double, String) async throws -> Void, today: String, ledger: LocalLedger?, fixture: YouHistory?,
         l10n: BakerLocalization, formatter: NutritionFormatter, onEditProfile: @escaping () -> Void,
         proofScrollAnchor: DevProofScrollAnchor?, proofSection: String? = nil, forceContrast: Bool = false) {
        self.onSave = onSave
        self.profile = profile; self.today = today; self.l10n = l10n; self.formatter = formatter
        self.onEditProfile = onEditProfile; self.proofScrollAnchor = proofScrollAnchor; self.proofSection = proofSection; self.forceContrast = forceContrast
        _loggingWeight = State(initialValue: DevRouteGate.isEnabled && DevLaunchArguments.parse(CommandLine.arguments)?.screenName == "ProfileWeight")
        _model = State(initialValue: ledger.map { YouHistoryModel(ledger: $0, fixture: fixture) } ?? YouHistoryModel(fixture: fixture))
    }

    private var palette: BakerPalette { colorScheme == .dark ? BakerColors.dark : BakerColors.light }
    private var year: Int { Int(today.prefix(4)) ?? NutritionCalendar.currentGregorianYear() }
    private var input: CalorieInput { CalorieInput(profile: profile) }
    /// D1: a skipped diary has no reference, so nothing below reads its zero goal or empty body.
    private var hasReference: Bool { profile.hasReferenceTarget }
    private var referenceTarget: Int { profile.calorieGoal }
    private var breakdown: TargetBreakdown {
        TargetBreakdown(input: input, currentYear: year, customTarget: profile.calorieTargetCustomised == true ? referenceTarget : nil)
    }
    private var entries: [LedgerWeightEntry] { profile.weightEntries ?? [] }
    private var displayName: String { profile.name.isEmpty ? l10n.text("profile.tapToSetName") : profile.name }
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: BakerSpacing.screen) {
                    VStack(alignment: .leading, spacing: 6) {
                        BakerSectionHeader(l10n.text("v2.weight")).id("profile-weight-start")
                        VStack(alignment: .leading, spacing: 0) {
                            weightCard.padding(BakerSpacing.screen)
                            YouDivider()
                            Button { loggingWeight = true } label: {
                                HStack {
                                    Text(l10n.text("fe.profileWeigh"))
                                    Spacer()
                                    Image(systemName: "plus").accessibilityHidden(true)
                                }
                                .bakerType(BakerType.body).padding(.horizontal, 16).frame(minHeight: 44).contentShape(Rectangle())
                            }
                            .buttonStyle(YouRowButtonStyle()).accessibilityIdentifier("native-profile-log-weight")
                        }.bakerGroupCard()
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        BakerSectionHeader(l10n.text("fe.profileReference"))
                        VStack(alignment: .leading, spacing: 0) {
                            if hasReference {
                                targetCard
                                YouDivider()
                                paceLine
                            } else {
                                setReferenceRow
                            }
                            YouDivider()
                            YouLinkRow(title: l10n.text("fe.profileEdit"), value: profile.name, action: onEditProfile)
                                .accessibilityIdentifier("native-profile-edit-identity")
                        }.bakerGroupCard()
                    }
                    if profile.name.isEmpty {
                        BakerActionButton(displayName, role: .secondary, size: .compact, action: onEditProfile)
                            .accessibilityIdentifier("native-profile-set-name")
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        BakerSectionHeader(l10n.text("dashboard.calories")).id("profile-diary-start")
                        diaryCard.bakerGroupCard()
                    }
                    if model.loaded {
                        VStack(alignment: .leading, spacing: 6) {
                            BakerSectionHeader(l10n.text("training.training"))
                            trainingCard.bakerGroupCard()
                        }
                    }
                    if proofScrollAnchor == .bottom { Color.clear.frame(height: 1).id("native-profile-proof-bottom") }
                }
                .padding(.horizontal, BakerSpacing.screen).padding(.vertical, 16)
            }
            .bakerPaperGround()
            .sheet(isPresented: $loggingWeight) {
                NativeWeightSheet(profile: profile, today: today, l10n: l10n, onSave: onSave)
                    .dynamicTypeSize(dynamicTypeSize)
                    .preferredColorScheme(colorScheme)
                    .presentationDragIndicator(.visible)
            }
            .navigationTitle(l10n.text("fe.profileTitle"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(l10n.text("settings.title")) { router.push(.settings) }
                        .accessibilityIdentifier("native-profile-settings-link")
                }
            }
            .task {
                await model.load()
                if let proofSection {
                    try? await Task.sleep(for: .milliseconds(300)); proxy.scrollTo(proofSection, anchor: .top)
                } else if proofScrollAnchor == .bottom {
                    try? await Task.sleep(for: .milliseconds(300)); proxy.scrollTo("native-profile-proof-bottom", anchor: .bottom)
                }
            }
        }
    }

    private var paceLine: some View {
        let pace = abs(GoalValidationPolicy.weeklyWeightChangeKg(for: profile))
        let text = profile.goal == .maintain ? l10n.text("s10.keepWeight") : l10n.text("s10.pace", values: ["pace": formatter.number(pace)])
        return YouRowLabel(title: l10n.text("s10.paceLabel"), value: text)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(nativeProfileGoalTitle(profile.goal, l10n: l10n) + (profile.goal == .maintain ? "" : ", " + text))
        .accessibilityIdentifier("native-profile-pace")
    }

    // MARK: Target

    /// A skipped diary (D1): one quiet row that opens setup with a blank draft.
    private var setReferenceRow: some View {
        YouLinkRow(title: l10n.text("feInteg.setReference"), value: "", action: onEditProfile)
            .accessibilityIdentifier("native-profile-set-reference")
    }

    private var targetCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            (dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())) {
                if breakdown.isCustom {
                    Text(l10n.text("training.custom")).bakerType(BakerType.body)
                        .accessibilityIdentifier("native-profile-reference-custom")
                } else {
                    Text(l10n.text("s10.calculated")).bakerType(BakerType.body)
                }
                if !dynamicTypeSize.isAccessibilitySize { Spacer() }
                Text(formatter.integer(referenceTarget) + " " + l10n.text("scale.kcal"))
                    .bakerType(BakerType.section).monospacedDigit().accessibilityIdentifier("native-profile-target")
            }
            Text(l10n.text("fe.macroGrams", values: ["p": formatter.integer(profile.proteinGoal),
                "c": formatter.integer(profile.carbsGoal), "f": formatter.integer(profile.fatGoal)]))
                .bakerType(BakerType.foot).monospacedDigit()
                .foregroundStyle(palette.ink2.color)
        }
        .youRow(10)
    }

    // MARK: Weight

    private var weightCard: some View {
        let weight = WeightCard(entries: entries)
        let layout = WeightChartLayout(entries: entries, today: today, months: months, locale: locale)
        return VStack(alignment: .leading, spacing: 4) {
            if let latest = weight.latest {
                (dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(alignment: .center))) {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text(YouFormat.kg(latest.kg)).bakerType(BakerType.heroCompact)
                        Text(l10n.text("s10.kg")).bakerType(BakerType.metadataItalic)
                    }.monospacedDigit().accessibilityElement(children: .combine)
                    if !dynamicTypeSize.isAccessibilitySize { Spacer() }
                    BakerSegmentedControl([1, 3], selection: $months) { l10n.text($0 == 1 ? "s10.oneMonth" : "s10.threeMonths") }
                        .frame(maxWidth: dynamicTypeSize.isAccessibilitySize ? .infinity : 112)
                        .accessibilityElement(children: .contain)
                        .accessibilityLabel(l10n.text("s10.range"))
                        .accessibilityIdentifier("native-profile-weight-range")
                }
                if let delta = weight.delta(l10n: l10n, locale: locale) {
                    Text(delta).bakerType(BakerType.metadataItalic).monospacedDigit()
                }
                if hasReference && !layout.points.isEmpty { NativeWeightTrend(layout: layout, l10n: l10n) }
            } else {
                Text(l10n.text("s10.noWeight")).bakerType(BakerType.body)
            }
        }
    }

    // MARK: Training

    @ViewBuilder private var trainingCard: some View {
        if model.loaded {
            let month = TrainingMonth(history: model.history, today: today, l10n: l10n, locale: locale)
            DisclosureGroup {
                NativeTrainingMonth(month: month, l10n: l10n).padding(.leading, 16).padding(.bottom, 12)
            } label: {
                YouRowLabel(title: month.name, value: formatter.integer(month.sessions) + " " + l10n.text(month.sessions == 1 ? "s10.session" : "s10.sessions"))
            }
            .tint(palette.ink.color)
            .padding(.trailing, 16)
            .accessibilityIdentifier("native-profile-training")
        }
    }

    // MARK: Last seven days (native, not in the prototype)

    @ViewBuilder private var diaryCard: some View {
        if model.error {
            VStack(alignment: .leading) {
                Text(l10n.text("you.loadFailed")).bakerType(BakerType.body)
                BakerCapsuleButton(l10n.text("common.retry"), systemImage: "arrow.clockwise", role: .paper) { Task { await model.load() } }
                    .padding(.top, 12)
            }
            .padding(16)
        } else if model.loaded {
            let days = model.history.lastSevenDays(today: today)
            let summary = SevenDaySummary(days: days, today: today)
            DisclosureGroup {
                NativeSevenDayBars(days: days, today: today, target: hasReference ? referenceTarget : nil, palette: palette, l10n: l10n, formatter: formatter, forceContrast: forceContrast)
                    .padding(.leading, 16).padding(.bottom, 12)
            } label: {
                YouRowLabel(title: l10n.text("s10.lastSeven"), value: summary.average.map {
                    formatter.calories($0) + " " + l10n.text("s10.kcalAverage")
                } ?? l10n.text("you.noMeals"))
            }
            .tint(palette.ink.color)
            .padding(.trailing, 16)
            .accessibilityIdentifier("native-profile-seven-days")
        } else {
            ProgressView().frame(maxWidth: .infinity, minHeight: 44)
        }
    }

}

/// A weigh-in for the chosen day, with the preceding readings for comparison.
private struct NativeWeightSheet: View {
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    let profile: Profile
    let today: String
    let l10n: BakerLocalization
    let onSave: @MainActor (Double, String) async throws -> Void
    @State private var reading: String
    private var value: Double? {
        guard let kg = BakerDecimalParser.parse(reading), OnboardingDraft.weightRange.contains(kg) else { return nil }
        return kg
    }
    @State private var date: Date
    @State private var saving = false
    @State private var failed = false

    init(profile: Profile, today: String, l10n: BakerLocalization, onSave: @escaping @MainActor (Double, String) async throws -> Void) {
        self.profile = profile
        self.today = today
        self.l10n = l10n
        self.onSave = onSave
        _date = State(initialValue: YouDates.date(today) ?? Date())
        _reading = State(initialValue: YouFormat.kg(WeighInPreview.prefill(on: today, profile: profile)))
    }

    /// The chosen day in the picker's date style. At accessibility sizes the bar drops the year, which
    /// the Date row below still shows, so the title never truncates.
    private var title: String {
        // Day-month like every other date in the app ("14 Oct 2026", "14 Oct").
        let locale = Locale(identifier: "en_GB")
        var style = Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale,
                                     calendar: YouDates.calendar, timeZone: YouDates.calendar.timeZone)
        if typeSize.isAccessibilitySize {
            style = Date.FormatStyle(locale: locale, calendar: YouDates.calendar, timeZone: YouDates.calendar.timeZone).month(.abbreviated).day()
        }
        return date.formatted(style)
    }

    var body: some View {
        let palette = scheme == .dark ? BakerColors.dark : BakerColors.light
        let day = YouDates.string(date)
        let preview = WeighInPreview(entries: profile.weightEntries ?? [], today: today, selectedDay: day,
                                     reading: value ?? WeighInPreview.prefill(on: day, profile: profile), locale: locale, l10n: l10n)
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    BakerFormSection(l10n.text("v2.weight"), footer: value == nil ? nil : preview.delta(l10n: l10n, locale: locale)) {
                        BakerNumberField(l10n.text("v2.weight"), text: $reading, unit: l10n.text("s10.kg"),
                                         accessibilityIdentifier: "native-weight-value")
                        Divider()
                        DayPickerRow(title: l10n.text("day.date"), selection: $date, latest: YouDates.date(today) ?? Date())
                            .environment(\.timeZone, YouDates.calendar.timeZone)
                            .padding(.horizontal, 16).padding(.vertical, 6)
                            .accessibilityIdentifier("native-weight-when")
                            .onChange(of: date) { old, day in
                                if reading == YouFormat.kg(WeighInPreview.prefill(on: YouDates.string(old), profile: profile)) {
                                    reading = YouFormat.kg(WeighInPreview.prefill(on: YouDates.string(day), profile: profile))
                                }
                                failed = false
                            }
                    }
                    if !preview.past.isEmpty {
                        DisclosureGroup {
                            NativeWeighInChart(preview: preview)
                        } label: {
                            Text(l10n.text("history.title")).bakerType(BakerType.body).frame(minHeight: 44)
                        }
                        .tint(palette.ink.color).padding(.horizontal, BakerSpacing.screen)
                    }
                    if failed {
                        Text(l10n.text("s10.profileSaveError")).bakerType(BakerType.foot).foregroundStyle(palette.ink.color).padding(.top, 16)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(BakerSpacing.screen)
            }
            .disabled(saving)
            .bakerFormSheetChrome(title: title, canSave: value != nil, saving: saving,
                                  isDirty: YouDates.string(date) != today || reading != YouFormat.kg(WeighInPreview.prefill(on: today, profile: profile)),
                                  saveIdentifier: "native-weight-save", onSave: save)
        }
    }

    private func save() {
        guard !saving, let value else { return }
        let day = YouDates.string(date)
        saving = true
        Task { @MainActor in
            defer { saving = false }
            do {
                try await onSave(value, day)
                BakerHaptic.success.fire()
                dismiss()
            } catch {
                BakerHaptic.warning.fire()
                failed = true
            }
        }
    }
}
