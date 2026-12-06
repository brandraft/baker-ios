import SwiftUI

struct NativeManualEntryDraft: Equatable, Sendable {
    let id = UUID().uuidString
    var name = ""
    var calories = 0.0
    var protein = 0.0
    var carbs = 0.0
    var fat = 0.0
    var portionDescription = ""
    var storageMealType: MealType = .snack
    var loggedAt: Date

    init(loggedAt: Date = Date(timeIntervalSince1970: 0)) {
        self.loggedAt = loggedAt
    }

    init?(prefill: NewMeal?, loggedAt: Date) {
        guard let prefill else {
            return nil
        }

        self.loggedAt = loggedAt

        name = prefill.name
        calories = prefill.totals.calories
        protein = prefill.totals.protein
        carbs = prefill.totals.carbs
        fat = prefill.totals.fat
        portionDescription = prefill.portionDescription
        storageMealType = prefill.mealType
    }

    var totals: NutritionTotals {
        NutritionTotals(calories: calories, protein: protein, carbs: carbs, fat: fat)
    }

    var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && calories > 0
    }

    func displayName() -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return trimmed
        }

        return "Manual entry"
    }

    func portionDescriptionValue() -> String {
        let trimmed = portionDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return trimmed
        }

        return Self.defaultPortionDescription
    }

    /// What a Quick add stores when no portion is typed. The meal page doesn't show it.
    static let defaultPortionDescription = MealThumbnailKind.quickAddPortion  // the typed mark keys on it
}

/// A standalone Quick add owns its destination day, just as Quick add opened from Log does.
struct DatedQuickAddSheet<Content: View>: View {
    @State private var model: FoodLogModel
    let content: (FoodLogModel) -> Content

    init(model: @autoclosure @escaping () -> FoodLogModel, @ViewBuilder content: @escaping (FoodLogModel) -> Content) {
        _model = State(wrappedValue: model())
        self.content = content
    }

    var body: some View { content(model).environment(model) }
}

/// Quick add owns the typed numbers of both new and saved itemless meals.
struct NativeManualEntrySheet: View {
    let initialDraft: NativeManualEntryDraft?
    let isEditing: Bool
    let defaultLoggedAt: Date
    let l10n: BakerLocalization
    let formatter: NutritionFormatter
    let onSave: (NativeManualEntryDraft) async -> String?
    /// Closes the whole flow after a save; defaults to dismissing this screen.
    var onFinished: (() -> Void)?
    /// Editing: "Today · 12:30" for a time on the meal's day.
    var when: ((Date) -> String)?

    var body: some View {
        NativeQuickAddView(initial: initialDraft ?? NativeManualEntryDraft(loggedAt: defaultLoggedAt), isEditing: isEditing,
                           l10n: l10n, onSave: onSave, onFinished: onFinished, when: when)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("native-manual-entry-sheet")
    }
}

struct NativeQuickAddView: View {
    @Environment(FoodLogModel.self) private var foodLog: FoodLogModel?
    @Environment(\.dismiss) private var dismiss
    @State private var entry: QuickAddEntry
    @State private var name: String
    @State private var selectedPreset: Int? = 0
    /// Editing: the meal's own time; new meals default to the sheet's opening time.
    @State private var loggedAt: Date
    @State private var saveState = ScanReviewSaveState<NativeManualEntryDraft>()
    @State private var submittedSaveAction: ((NativeManualEntryDraft) async -> String?)?
    @State private var initial: NativeManualEntryDraft
    @State private var openingMoment: FoodLogMoment?
    @State private var openingPreset: Int?
    private let initialEntry: QuickAddEntry
    let isEditing: Bool
    let l10n: BakerLocalization
    let onSave: (NativeManualEntryDraft) async -> String?
    let onFinished: (() -> Void)?
    let when: ((Date) -> String)?

    init(initial: NativeManualEntryDraft, isEditing: Bool = false, l10n: BakerLocalization,
         onSave: @escaping (NativeManualEntryDraft) async -> String?, onFinished: (() -> Void)?, when: ((Date) -> String)? = nil) {
        var entry = QuickAddEntry(calories: initial.calories, protein: initial.protein, carbs: initial.carbs, fat: initial.fat)
        _initial = State(initialValue: initial)
        self.isEditing = isEditing
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-activeEmptyMacro") {
            entry = QuickAddEntry(calories: 450, protein: 32)
            entry.active = .carbs
        }
        #endif
        initialEntry = entry
        _entry = State(initialValue: entry)
        _name = State(initialValue: initial.name)
        _loggedAt = State(initialValue: initial.loggedAt)
        self.when = when
        self.l10n = l10n
        self.onSave = onSave
        self.onFinished = onFinished
    }

    private var canSave: Bool { entry.canSave }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                BakerFormSection(l10n.text("meals.timeEaten")) {
                    timeControls.padding(.horizontal, 12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                BakerNumberField(l10n.text("log.caloriesKcal"), text: $entry.calories,
                                 prompt: entry.isFromMacros ? CustomFoodDraft.format(entry.total) : "0",
                                 keyboardType: .numberPad, accessibilityIdentifier: "native-manual-kcal")
                    .bakerGroupCard()
                BakerFormSection(l10n.text("log.macrosGrams")) {
                    BakerNumberField(l10n.text("dashboard.protein"), text: $entry.protein, prompt: "0",
                                     accessibilityIdentifier: "native-manual-protein")
                    Divider()
                    BakerNumberField(l10n.text("dashboard.carbs"), text: $entry.carbs, prompt: "0",
                                     accessibilityIdentifier: "native-manual-carbs")
                    Divider()
                    BakerNumberField(l10n.text("dashboard.fat"), text: $entry.fat, prompt: "0",
                                     accessibilityIdentifier: "native-manual-fat")
                }
                BakerFormField(l10n.text("common.name"), text: $name, prompt: l10n.text("common.optional"),
                               accessibilityIdentifier: "native-manual-name").bakerGroupCard()
                if let error = saveState.errorKey {
                    Label(l10n.text(error), systemImage: "exclamationmark.circle")
                        .accessibilityIdentifier("native-manual-save-error")
                }
            }
            .padding(BakerSpacing.screen)
            .disabled(saveState.isEditingLocked)
        }
        .bakerFormSheetChrome(title: l10n.text(isEditing ? "meals.editQuickAdd" : "foods.quickAdd"),
                              canSave: canSave, saving: saveState.isSaving,
                              isDirty: entry != initialEntry || name != initial.name || effectiveTime != initial.loggedAt,
                              saveIdentifier: "native-manual-save", cancelIdentifier: "native-manual-cancel",
                              onCancel: cancel, onSave: commit)
        .onAppear {
            if openingMoment == nil { openingMoment = foodLog?.moment; openingPreset = foodLog?.minutesAgo }
        }
    }

    private var effectiveTime: Date { isEditing ? loggedAt : foodLog?.loggedAt ?? loggedAt }

    @ViewBuilder
    private var timeControls: some View {
        if isEditing {
            BakerMealTimeControl(time: $loggedAt, range: { SavedMealEdit.timeRange(of: initial.loggedAt, now: Date()) },
                                  text: when?(loggedAt) ?? EntryTimestampFormatter.clockString(for: loggedAt),
                                  identifier: "native-quick-add-time", pickerIdentifier: "native-meal-time-picker")
        } else {
            ViewThatFits(in: .horizontal) {
                HStack { dateChip; timeMenu }
                VStack { dateChip; timeMenu }
            }
        }
    }

    @ViewBuilder private var dateChip: some View {
        if let foodLog { LogDestinationChip(model: foodLog, l10n: l10n, identifier: "native-quick-add-destination") }
    }

    private var timeMenu: some View {
        let preset = foodLog != nil ? foodLog?.minutesAgo : selectedPreset
        let showsPresets = foodLog.map { $0.destinationDay == $0.today } ?? Calendar.current.isDateInToday(initial.loggedAt)
        let currentRange: () -> ClosedRange<Date> = {
            foodLog?.timeRange() ?? SavedMealEdit.timeRange(of: initial.loggedAt, now: max(Date(), initial.loggedAt))
        }
        let binding = Binding(get: { effectiveTime }, set: { chosen in
            if let foodLog { foodLog.selectTime(chosen) }
            else { selectedPreset = nil; loggedAt = chosen }
        })
        return BakerMealTimeControl(time: binding, range: currentRange, selectedPreset: showsPresets ? preset : nil,
                                    onSelectPreset: showsPresets ? { choice in
            if let foodLog { foodLog.selectMinutesAgo(choice) }
            else {
                selectedPreset = choice
                loggedAt = FoodLogMoment.earlier(than: initial.loggedAt, minutes: choice)
            }
        } : nil)
    }

    private func cancel() {
        if let foodLog, let openingMoment, foodLog.moment != openingMoment || foodLog.minutesAgo != openingPreset {
            foodLog.selectDay(openingMoment.day)
            if let openingPreset { foodLog.selectMinutesAgo(openingPreset) }
            else { foodLog.selectTime(openingMoment.time) }
        }
        dismiss()
    }

    private func commit() {
        guard canSave else { return }
        var payload = initial
        payload.calories = entry.total
        payload.protein = entry.number(.protein)
        payload.carbs = entry.number(.carbs)
        payload.fat = entry.number(.fat)
        let typedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        payload.name = typedName.isEmpty ? l10n.text("foods.quickAdd") : typedName
        payload.loggedAt = effectiveTime
        guard let submitted = saveState.begin(payload) else { return }
        if submittedSaveAction == nil { submittedSaveAction = onSave }
        let action = submittedSaveAction ?? onSave
        Task { @MainActor in
            let error = await action(submitted)
            saveState.finish(errorKey: error)
            guard error == nil else {
                BakerHaptic.warning.fire()
                return
            }
            BakerHaptic.success.fire()
            if let onFinished { onFinished() } else { dismiss() }
        }
    }
}
