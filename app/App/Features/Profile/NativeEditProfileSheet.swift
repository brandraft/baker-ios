import SwiftUI

private enum NativeEditProfileRow: Hashable {
    case born, height, weight, pace, reference
}

/// Edit: body, activity and goal recalculate the target; a custom target is allowed.
struct NativeEditProfileSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.colorScheme) private var scheme
    let profile: Profile
    let l10n: BakerLocalization
    let formatter: NutritionFormatter
    let onSave: @MainActor (Profile) async throws -> Void

    @State private var draft: ProfileEditDraft
    @State private var open: NativeEditProfileRow?
    @State private var isSaving = false
    @State private var saveFailed = false
    @FocusState private var nameFocused: Bool

    init(profile: Profile, l10n: BakerLocalization, formatter: NutritionFormatter,
         onSave: @escaping @MainActor (Profile) async throws -> Void) {
        self.profile = profile
        self.l10n = l10n
        self.formatter = formatter
        self.onSave = onSave
        let initialDraft = ProfileEditDraft(profile: profile, formatter: formatter)
        _draft = State(initialValue: initialDraft)
        _open = State(initialValue: initialDraft.customTarget != nil ? .reference : nil)
    }

    private var palette: BakerPalette { scheme == .dark ? BakerColors.dark : BakerColors.light }
    /// Rows move with the sheet's navigation motion. Under Reduce Motion the layout swaps at once, with no slide.
    private var layoutMotion: Animation? { reduced ? nil : BakerMotion.navigation }
    /// A revealed ruler or picker fades in on its own clock. Under Reduce Motion it leaves at once, so it never
    /// fades over the rows that have already jumped into its place.
    private var revealed: AnyTransition {
        let fade = AnyTransition.opacity.animation(.easeOut(duration: BakerMotion.micro))
        return reduced ? .asymmetric(insertion: fade, removal: .identity) : fade
    }
    private var preview: Profile? { draft.updatedProfile(from: profile) }
    private var birthYear: Int { OnboardingNumericInput.birthYear(from: draft.birthYearInput) ?? profile.birthYear }
    private var heightCm: Double { OnboardingNumericInput.heightCm(from: draft.heightInput) ?? profile.heightCm }
    private var weightKg: Double { OnboardingNumericInput.weightKg(from: draft.weightInput) ?? profile.weightKg }
    private var breakdown: TargetBreakdown {
        TargetBreakdown(input: draft.calorieInput(birthYear: birthYear, heightCm: heightCm, weightKg: weightKg),
                        currentYear: NutritionCalendar.currentGregorianYear(), customTarget: draft.customTarget)
    }
    private var shownTarget: Int { preview?.calorieGoal ?? breakdown.target }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    YouGroup { nameRow; YouDivider(); bodyRows }
                    YouGroup { activityPicker; YouDivider(); goalPicker; YouDivider(); paceRow }.padding(.top, 12)
                    YouGroup { target }.padding(.top, 12).id("native-edit-profile-reference")
                    if saveFailed {
                        Text(l10n.text("s10.profileSaveError")).bakerType(BakerType.foot).foregroundStyle(palette.ink.color)
                            .padding(.top, 14)
                            .accessibilityIdentifier("native-edit-profile-save-error")
                    }
                    if preview == nil {
                        Text(l10n.text("profile.profileFieldsInvalid")).bakerType(BakerType.foot).foregroundStyle(palette.ink.color)
                            .padding(.top, 14)
                    }
                }
                .padding(.vertical, BakerSpacing.screen)
            }
            .scrollDismissesKeyboard(.interactively)
            .bakerPaperGround()
            .disabled(isSaving)
            .bakerFormSheetChrome(title: l10n.text("v2.edit"), canSave: preview != nil, saving: isSaving,
                                  isDirty: draft != ProfileEditDraft(profile: profile, formatter: formatter),
                                  saveIdentifier: "native-edit-profile-save", onSave: save)
            .onChange(of: nameFocused) { _, focused in
                guard focused else { return }
                withAnimation(layoutMotion) {
                    proxy.scrollTo("native-edit-profile-name-row", anchor: .center)
                }
            }
            // The reference row closes the sheet, so its custom ruler is scrolled into view when it opens.
            .onChange(of: draft.customTarget != nil) { _, custom in
                guard custom else { return }
                withAnimation(layoutMotion) {
                    proxy.scrollTo("native-edit-profile-reference", anchor: .bottom)
                }
            }
            .accessibilityIdentifier("native-edit-profile-form")
            .task {
                if DevRouteGate.isEnabled, DevAccessibilityOptions.parse(CommandLine.arguments).scrollAnchor == .bottom {
                    try? await Task.sleep(for: .milliseconds(400))
                    proxy.scrollTo("native-edit-profile-reference", anchor: .bottom)
                }
            }
        }
    }

    // MARK: Target

    private var target: some View {
        accordionRow(.reference, title: l10n.text("fe.profileReference"),
                     value: formatter.integer(shownTarget) + " " + l10n.text("scale.kcal"), number: Double(shownTarget)) {
            BakerSegmentedControl([false, true], selection: Binding(
                get: { draft.customTarget != nil },
                // The ruler, the equation and the centred composition move together with the thumb.
                set: { custom in
                    withAnimation(layoutMotion) {
                        draft.customTarget = custom ? breakdown.terms.target : nil
                    }
                }
            )) { l10n.text($0 ? "training.custom" : "s10.calculated") }
                // Its own thumb animation must not move the control when the sheet re-lays out.
                .geometryGroup()
                .accessibilityElement(children: .contain).accessibilityIdentifier("native-edit-profile-target-mode")
                .padding(.horizontal, 12)
            // One equation that changes its words in place; a cross-fade would draw both lines at once.
            YouEquation(breakdown: breakdown, formatter: formatter, l10n: l10n).contentTransition(.identity).padding(.vertical, 8)
            if let custom = draft.customTarget {
                BakerScale(value: Binding(get: { Double(draft.customTarget ?? custom) }, set: { draft.customTarget = Int($0.rounded()) }),
                           range: Double(min(1200, custom))...Double(max(4500, custom)), step: 10, major: 10,
                           label: l10n.text("s10.customTarget"), unit: .kcal)
                    .padding(.top, 8)
                    .transition(revealed)
            }
        }
        .foregroundStyle(palette.textPrimary.color)
        .frame(maxWidth: .infinity)
        .padding(.top, 6)
    }

    // MARK: Rows

    private var nameRow: some View {
        BakerFormField(l10n.text("profile.name"), text: $draft.nameInput, prompt: l10n.text("profile.name"),
                       accessibilityIdentifier: "native-edit-profile-name")
            .textContentType(.name)
            .textInputAutocapitalization(.words)
            .focused($nameFocused)
            .onSubmit { nameFocused = false }
            .id("native-edit-profile-name-row")
    }

    @ViewBuilder private var bodyRows: some View {
        (dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(spacing: 12))) {
            Text(l10n.text("s10.sex")).bakerType(BakerType.body)
            if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 8) }
            // A new sex clears Custom: the ruler goes with the sheet's own motion.
            BakerSegmentedControl(Gender.allCases, selection: Binding(get: { draft.gender }, set: { gender in
                withAnimation(layoutMotion) { draft.gender = gender }
            })) { nativeProfileGenderTitle($0, l10n: l10n) }
                .geometryGroup()
                .frame(maxWidth: dynamicTypeSize.isAccessibilitySize ? .infinity : 180)
            .accessibilityIdentifier("native-edit-profile-sex")
        }
        .padding(.horizontal, 16).padding(.vertical, 10).frame(minHeight: 52)
        YouDivider(inset: 16)
        accordionRow(.born, title: l10n.text("s10.born"), value: formatter.year(birthYear)) {
            Picker(l10n.text("onboarding.birthYear"), selection: Binding(get: { birthYear }, set: { draft.birthYearInput = formatter.year($0) })) {
                ForEach(Array(OnboardingDraft.birthYearRange), id: \.self) { year in
                    Text(formatter.year(year)).bakerType(BakerType.section).monospacedDigit().tag(year)
                }
            }.pickerStyle(.wheel)
        }
        YouDivider(inset: 16)
        accordionRow(.height, title: l10n.text("s10.height"), value: formatter.number(heightCm) + " " + l10n.text("s10.cm")) {
            BakerScale(value: Binding(get: { heightCm.rounded() }, set: { draft.heightInput = formatter.number($0) }),
                       range: min(120, heightCm.rounded())...max(220, heightCm.rounded()), step: 1, major: 10,
                       label: l10n.text("s10.heightLabel"), unit: .centimetres)
                .padding(.bottom, 8)
        }
        YouDivider(inset: 16)
        accordionRow(.weight, title: l10n.text("v2.weight"), value: YouFormat.kg(weightKg) + " " + l10n.text("s10.kg")) {
            BakerScale(value: Binding(get: { (weightKg * 10).rounded() / 10 }, set: { draft.weightInput = formatter.number($0) }),
                       range: min(35, weightKg)...max(200, weightKg), step: 0.1, major: 10,
                       label: l10n.text("s10.weightLabel"), unit: .kilograms)
                .padding(.bottom, 8)
        }
    }

    /// One measurement ruler opens at a time.
    /// `number` rolls the value's digits in place, so a changed value never shows twice; other values swap at once.
    /// A row with `fixedValue` (Pace on Keep) has no control and reads that value instead of open or closed.
    private func accordionRow<Control: View>(_ row: NativeEditProfileRow, title: String, value: String,
                                             number: Double? = nil, fixedValue: String? = nil,
                                             @ViewBuilder control: () -> Control) -> some View {
        let isOpen = open == row && fixedValue == nil
        return VStack(spacing: 0) {
            Button {
                guard fixedValue == nil else { return }
                BakerHaptic.selection.fire()
                nameFocused = false
                withAnimation(layoutMotion) { open = isOpen ? nil : row }
            } label: {
                (dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(spacing: 12))) {
                    Text(title).bakerType(BakerType.body)
                    if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 8) }
                    Text(value).bakerType(BakerType.section).monospacedDigit()
                        .contentTransition(number.map { reduced ? .identity : .numericText(value: $0) } ?? .identity)
                        .foregroundStyle(isOpen ? palette.ink.color : palette.ink2.color)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16).padding(.vertical, 10).frame(minHeight: 52)
                .contentShape(Rectangle())
            }
            .buttonStyle(YouRowButtonStyle())
            // Pace on Keep is a plain row: no press state and no button trait.
            .allowsHitTesting(fixedValue == nil)
            .accessibilityElement(children: .combine)
            .accessibilityRemoveTraits(fixedValue == nil ? [] : .isButton)
            .accessibilityLabel(title)
            .accessibilityValue(fixedValue ?? (value + ", " + l10n.text(isOpen ? "s10.expanded" : "s10.collapsed")))
            .accessibilityIdentifier("native-edit-profile-row-\(row)")
            if isOpen { control().transition(revealed) }
        }
        .clipped()
    }

    private var activityPicker: some View {
        Menu {
            ForEach(ActivityLevel.allCases, id: \.self) { level in
                Button {
                    withAnimation(layoutMotion) { draft.activityLevel = level }
                    BakerHaptic.selection.fire()
                } label: {
                    if draft.activityLevel == level { Label(l10n.text("s10.activity." + level.rawValue), systemImage: "checkmark") }
                    else { Text(l10n.text("s10.activity." + level.rawValue)) }
                }
                .accessibilityIdentifier("native-edit-activity-" + level.rawValue)
            }
        } label: {
            YouRowLabel(title: l10n.text("onboarding.activity"), value: l10n.text("s10.activity." + draft.activityLevel.rawValue), chevron: true)
        }
        .accessibilityIdentifier("native-edit-activity")
    }

    private var goalPicker: some View {
        BakerSegmentedControl(Goal.allCases, selection: Binding(get: { draft.goal }, set: { goal in
            withAnimation(layoutMotion) {
                draft.goal = goal
                if goal == .maintain, open == .pace { open = nil }
            }
        })) { l10n.text("s10.goal." + $0.rawValue) }
        .geometryGroup()
        .padding(8)
        .accessibilityElement(children: .contain).accessibilityLabel(l10n.text("onboarding.goal"))
        .accessibilityIdentifier("native-edit-goal")
    }

    /// The stored pace on the onboarding scale for Lose and Gain; Keep has none and shows a dash.
    /// One row for every goal, so a goal change updates its value in place instead of swapping rows.
    private var paceRow: some View {
        let range = OnboardingPresentation.paceRange(for: draft.goal)
        let pace = range == nil ? nil : draft.pace
        return accordionRow(.pace, title: l10n.text("s10.paceLabel"),
                            value: pace.map { l10n.text("s10.pace", values: ["pace": formatter.number($0)]) } ?? l10n.text("fe.profileNoPace"),
                            fixedValue: pace == nil ? l10n.text("s10.keepWeight") : nil) {
            if let pace, let range {
                BakerScale(value: Binding(get: { draft.pace ?? pace }, set: { draft.setPace($0) }),
                           range: range, step: OnboardingPresentation.paceStepKg, major: 10,
                           label: l10n.text("s9.pace"), unit: .kilogramsPerWeek)
                    .padding(.bottom, 8)
                    .accessibilityIdentifier("native-edit-profile-pace")
            }
        }
    }

    private func save() {
        guard !isSaving else { return }
        nameFocused = false
        guard let preview else {
            saveFailed = true
            BakerHaptic.warning.fire()
            return
        }
        isSaving = true
        saveFailed = false
        Task { @MainActor in
            do {
                try await onSave(preview)
                BakerHaptic.success.fire()
                isSaving = false
                dismiss()
            } catch {
                BakerHaptic.warning.fire()
                isSaving = false
                saveFailed = true
            }
        }
    }
}
