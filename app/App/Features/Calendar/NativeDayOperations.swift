import BakerLedger
import SwiftUI

/// Production uses the diary actor. DEBUG diary fixtures use the same copy and move rules.
@MainActor
struct NativeDayOperations {
    let ledger: LocalLedger?
    let today: String
    let source: TodaySurfaceSnapshot
    let fixture: (Meal) -> SavedMealContents
    let applyFixture: (SavedMealContents, String) -> Void
    let didFinish: (_ destination: String, _ message: String, _ closeDetail: Bool) -> Void

    var now: Date {
        ledger == nil ? MealEntryDate.initialDate(selectedDay: today) : Date()
    }

    func move(_ expected: SavedMealContents, to date: Date, editor: SavedMealEditor) async throws -> LedgerMeal {
        var contents = expected
        contents.meal = try await editor.move(expected, to: date, now: now)
        if ledger == nil { applyFixture(contents, contents.meal.day) }
        return contents.meal
    }

    func copy(to date: Date, batchID: String, at time: Date) async throws {
        if let ledger {
            try await ledger.open().copyDay(source.dateString, to: date, batchID: batchID, now: time)
        } else {
            let copies = try source.meals.enumerated().map { index, meal in
                var contents = fixture(meal)
                contents.meal.day = source.dateString
                contents.meal = try LedgerDayOperations.copied(contents.meal, id: "\(batchID)-\(index)", to: .day(date), now: time)
                return contents
            }
            for copy in copies { applyFixture(copy, copy.meal.day) }
        }
    }

    func transfer(_ meal: Meal, action: DayDestinationSheet.Action, to date: Date, id: String, at time: Date) async throws {
        if let ledger {
            let store = try await ledger.open()
            guard let original = await store.meal(id: meal.id), original.day == source.dateString else {
                throw LedgerError.mealConflict(meal.id)
            }
            if action == .move {
                try await store.moveMeal(original, to: date, now: time)
            } else {
                let copy = try LedgerDayOperations.copied(original, id: id, to: .day(date), now: time)
                _ = try await store.insert(copy)
            }
        } else {
            var contents = fixture(meal)
            contents.meal.day = source.dateString
            contents.meal = action == .move
                ? try LedgerDayOperations.moved(contents.meal, to: date, now: time)
                : try LedgerDayOperations.copied(contents.meal, id: id, to: .day(date), now: time)
            applyFixture(contents, contents.meal.day)
        }
    }

    func logToday(_ meal: Meal) async throws {
        let time = now
        let id = UUID().uuidString
        if let ledger {
            try await ledger.open().logToday(mealID: meal.id, newID: id, now: time)
        } else {
            var contents = fixture(meal)
            contents.meal.day = source.dateString
            contents.meal = try LedgerDayOperations.copied(contents.meal, id: id, to: .now, now: time)
            applyFixture(contents, today)
        }
        didFinish(LedgerDay.string(for: time), "s3.saved", false)
    }
}

/// The detail screen already owns its optimistic move. The enclosing day supplies
/// the copy action and its return destination when presenting that same sheet.
struct DetailMealCopy {
    let meal: Meal
    let operations: NativeDayOperations
}

extension EnvironmentValues {
    @Entry var detailMealCopy: DetailMealCopy? = nil
}

struct DayDestinationSheet: View {
    enum Action: CaseIterable { case copy, move }
    let sourceDay: String
    @State private var now: Date
    let l10n: BakerLocalization
    let singleMeal: Bool
    /// Meal Detail's sheet: its closure only moves, so Copy needs `detailMealCopy` and is refused without it.
    private var movesOnly = false
    let save: (Action, Date) async throws -> Void
    @State private var action: Action
    @State private var selection: Date
    @State private var otherDate = false
    @State private var saving = false
    @State private var failed = false
    @State private var copyID = UUID()
    @Environment(\.detailMealCopy) private var detailCopy
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type

    init(action: Action, sourceDay: String, initial: Date, now: Date, l10n: BakerLocalization,
         singleMeal: Bool, save: @escaping (Action, Date) async throws -> Void) {
        _action = State(initialValue: action)
        self.sourceDay = sourceDay
        _now = State(initialValue: now)
        self.l10n = l10n
        self.singleMeal = singleMeal
        self.save = save
        let preferred = min(initial, now)
        let today = LedgerDay.string(for: now)
        let first = TodayTransferDates.recent(source: sourceDay, today: today).first ?? today
        _selection = State(initialValue: action == .copy
            ? MealEntryDate.initialDate(selectedDay: first, now: now) : preferred)
    }

    init(action: Action, sourceDay: String, initial: Date, now: Date, l10n: BakerLocalization,
         save: @escaping (Date) async throws -> Void) {
        self.init(action: action, sourceDay: sourceDay, initial: initial, now: now,
                  l10n: l10n, singleMeal: action == .move) { _, date in try await save(date) }
        movesOnly = true
    }

    private var today: String { LedgerDay.string(for: now) }
    private var selected: String { LedgerDay.string(for: selection) }
    private var dates: [String] { TodayTransferDates.recent(source: sourceDay, today: today) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if singleMeal && (!movesOnly || detailCopy != nil) {
                        BakerSegmentedControl(Action.allCases, selection: $action) {
                            l10n.text($0 == .copy ? "feToday.copy" : "feToday.move")
                        }
                        .onChange(of: action) { _, new in
                            if new == .copy, selected == sourceDay, let first = dates.first { select(first) }
                        }
                    }
                    VStack(spacing: 0) {
                        ForEach(dates, id: \.self) { day in
                            Button { select(day); otherDate = false } label: {
                                HStack {
                                    Text(dateLabel(day)).bakerType(BakerType.body)
                                    Spacer()
                                    if selected == day { Image(systemName: "checkmark") }
                                }.padding(.horizontal, 16).padding(.vertical, type.isAccessibilitySize ? 10 : 0)
                                .frame(minHeight: 44).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(selected == day ? .isSelected : [])
                            .accessibilityIdentifier(day == today ? "native-day-today" :
                                day == YouDates.adding(-1, to: today) ? "native-day-yesterday" : "native-day-" + day)
                            Divider().padding(.leading, 16)
                        }
                        Button { otherDate.toggle() } label: {
                            HStack {
                                Text(l10n.text("feToday.otherDate")).bakerType(BakerType.body)
                                Spacer()
                                Image(systemName: otherDate ? "chevron.down" : "chevron.right")
                            }.padding(.horizontal, 16).padding(.vertical, type.isAccessibilitySize ? 10 : 0)
                            .frame(minHeight: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if otherDate {
                            DayPickerRow(title: l10n.text("day.date"), selection: $selection, latest: now)
                                .padding(12).accessibilityIdentifier("native-day-date")
                        }
                    }.bakerGroupCard()
                    if action == .move {
                        DatePicker(l10n.text("meals.timeEaten"), selection: $selection,
                                   in: SavedMealEdit.timeRange(of: selection, now: now), displayedComponents: .hourAndMinute)
                            .environment(\.locale, Locale(identifier: "en_GB"))  // 24-hour wheels, like every meal time label
                            .bakerType(BakerType.body).padding(12).bakerGroupCard()
                            .accessibilityIdentifier("native-day-time")
                    }
                    if failed { Text(l10n.text("meals.editFailed")).bakerType(BakerType.metadataItalic) }
                }
                .padding(BakerSpacing.screen)
            }
            .disabled(saving)
            .safeAreaInset(edge: .bottom) {
                BakerActionButton(l10n.text(action == .move ? "feToday.moveTo" : "feToday.copyTo",
                                    values: ["day": FoodLogMoment.label(selected, today: today, l10n: l10n)]),
                                   loading: saving, disabled: action == .copy && selected == sourceDay, action: commit)
                    .accessibilityHint(action == .copy && selected == sourceDay ? l10n.text("feToday.chooseAnother") : "")
                    .accessibilityIdentifier("native-day-save").padding(.horizontal, BakerSpacing.screen)
                    .padding(.vertical, 8).bakerFooterGround(BakerSemanticColor.page.color)
            }
            .bakerPaperGround()
            .bakerFlowSheetChrome(title: l10n.text(action == .move ? "day.move" : singleMeal ? "feToday.copyMeal" : "day.copy"))
            .disabled(saving)
            .interactiveDismissDisabled(saving)
        }
        .presentationDetents([.large]).presentationDragIndicator(.visible)
    }

    private func select(_ key: String) {
        let calendar = Calendar.current
        let day = MealEntryDate.initialDate(selectedDay: key, now: now)
        let clock = calendar.dateComponents([.hour, .minute], from: selection)
        selection = min(now, calendar.date(bySettingHour: clock.hour ?? 0, minute: clock.minute ?? 0, second: 0, of: day) ?? day)
    }

    private func dateLabel(_ key: String) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = YouDates.calendar.timeZone
        f.dateFormat = "EEE d MMM"
        let absolute = YouDates.date(key).map(f.string(from:)) ?? key
        guard key == today || key == YouDates.adding(-1, to: today) else { return absolute }
        return FoodLogMoment.label(key, today: today, l10n: l10n) + " · " + absolute
    }

    private func commit() {
        guard !saving else { return }
        saving = true
        Task {
            do {
                if action == .copy, let detailCopy {
                    try await detailCopy.operations.transfer(detailCopy.meal, action: .copy, to: selection, id: copyID.uuidString, at: now)
                    dismiss()
                    detailCopy.operations.didFinish(selected, "feToday.mealCopied", true)
                } else if action == .copy && movesOnly {
                    throw CancellationError()  // Never let Copy fall through to the move closure.
                } else {
                    try await save(action, selection)
                    dismiss()
                }
            } catch {
                failed = true
                saving = false
                BakerHaptic.warning.fire()
            }
        }
    }
}

/// At accessibility sizes each picker has the full line for its value.
struct DayPickerRow: View {
    let title: String
    @Binding var selection: Date
    let latest: Date
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        if type.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).accessibilityHidden(true)
                picker.labelsHidden()
            }
        } else {
            picker
        }
    }

    private var picker: some View {
        DatePicker(title, selection: $selection, in: ...latest, displayedComponents: .date)
            .environment(\.locale, Locale(identifier: "en_GB"))  // "14 Oct 2026": day-month like the app
            .accessibilityLabel(title)
    }
}
