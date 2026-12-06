import SwiftUI
import BakerNutrition
import BakerLedger

/// A saved meal and its editable snapshot.
struct NativeMealDetailView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var palette: BakerPalette { colorScheme == .dark ? BakerColors.dark : BakerColors.light }
    let meal: Meal
    /// "Today · 13:05", or the date and time of an earlier day, for a time on the meal's day.
    let when: (Date) -> String
    /// Items already on hand (fixtures, or a meal saved this session) until the diary's arrive.
    let initialItems: [MealItem]
    let l10n: BakerLocalization
    let formatter: NutritionFormatter
    /// The diary operations behind the page's item edits; nil where the meal can't change.
    let dayActions: NativeDayOperations
    let operations: SavedMealOperations?
    /// Edit on a Quick add: the Quick add sheet, with its numbers.
    let onEditQuickAdd: (() -> Void)?
    /// A saved edit: the caller refreshes Today (Undo for an item lives in the Edit sheet).
    var onItemsEdited: (SavedMealEditor.Event) -> Void = { _ in }
    /// The meal as saved after any change (an edit or its Undo), for a Today kept in memory.
    var onSaved: (Meal) -> Void = { _ in }
    var onRepeat: (([FoodSelection], Meal) -> Void)?
    /// Whether a deletion comes with Undo; without it, deleting asks first.
    var deleteUndoes = true
    let onDelete: () async -> Bool
    /// The pop's transition is over (the zoom has landed in Today's row).
    var onLeft: () -> Void = {}

    @State private var editor: SavedMealEditor?
    @State private var edit: EditRequest?
    @State private var confirmingDelete = false
    @State private var repeating = false
    @State private var moving: SavedMealContents?
    @State private var movedDay: String?
    @State private var repeatFailed = false
    @State private var deleting = false
    @State private var deleteFailed = false

    private struct EditRequest: Identifiable {
        let id = UUID()
        let draft: SavedMealDraft
        let itemID: String?
    }

    private var items: [MealItem] { editor?.contents?.items ?? initialItems }
    private var shown: Meal {
        guard let saved = editor?.contents, !saved.meal.items.isEmpty else { return meal }
        var result = meal
        result.name = saved.meal.name
        result.portionDescription = saved.meal.portionDescription
        result.totals = saved.displayMeal.totals
        return result
    }
    private var shownTime: Date { editor?.contents?.meal.createdAt ?? BakerTimestamp.date(from: meal.createdAt) ?? Date() }

    private var timeIdentifier: String {
        #if DEBUG
        // The photo fixture checks the saved seconds. The visible clock only displays minutes.
        if NativeCaptureFixture.logPhoto != nil {
            return "native-entry-detail-time-" + BakerTimestamp.string(from: shownTime)
        }
        #endif
        return "native-entry-detail-time"
    }
    private var photo: UIImage? { localMealPhotoImage(for: meal.photoURL) }
    /// Until the diary's copy is read, the page can't tell a Quick add from a meal whose items
    /// haven't arrived, so it offers no edit yet.
    private var isLoaded: Bool { operations == nil || editor?.contents != nil }
    private var editMode: MealEditMode {
        guard isLoaded else { return .none }
        if let editor { return editor.editMode(source: meal.source) }
        return MealEditMode.mode(itemCount: initialItems.count, source: meal.source)
    }
    private var canEditItems: Bool { editMode == .inPlace && editor != nil }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let photo { hero(photo).padding(.top, BakerSpacing.screen) }
                titleBlock
                    .padding(.top, 12)
                // F-IMP: edits keep the import ID, while Again gives the copy a new ID.
                if meal.isMacroFactorEntry {
                    Text(l10n.text("mf.source")).bakerType(BakerType.sub)
                        .foregroundStyle(palette.textSecondary.color).padding(.horizontal, BakerSpacing.screen)
                        .accessibilityIdentifier("mf-detail-source")
                }
                numbers
                ingredients
                    .padding(.top, 26)
                // At accessibility sizes Repeat scrolls with the page: a floating bar that tall would
                // cover a third of the screen and sit over Delete meal.
                if dynamicTypeSize.isAccessibilitySize, onRepeat != nil {
                    repeatControl
                        .padding(.horizontal, BakerSpacing.screen)
                        .padding(.top, 22)
                }
                deleteButton
                    .padding(.top, 14)
            }
            .padding(.bottom, 18)
            // A new name ("+ 1 more" to one line) moves the page with the list, not in a jump.
            .animation(BakerMotion.resolved(BakerMotion.listChange, reduceMotion: reduceMotion), value: shown.name)
        }
        .accessibilityIdentifier("native-entry-detail")
        .scrollDismissesKeyboard(.interactively)
        .background(palette.background.color.ignoresSafeArea())
        // The inset keeps Delete meal above the Repeat button’s hit area.
        .safeAreaInset(edge: .bottom, spacing: 0) { againBar }
        .navigationTitle(when(shownTime))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if editor?.contents != nil {
                    Button {
                        guard let contents = editor?.contents else { return }
                        BakerHaptic.light.fire()
                        moving = contents
                    } label: {
                        Image(systemName: "calendar")
                    }
                    .accessibilityLabel(l10n.text("day.move"))
                    .accessibilityIdentifier(timeIdentifier)
                }
                editButton
            }
        }
        .task(id: meal.id) {
            guard let operations else { editor = nil; return }
            let editor = SavedMealEditor(operations: operations, onEvent: onItemsEdited)
            self.editor = editor
            await editor.load()
            #if DEBUG
            if DevRouteGate.isEnabled && CommandLine.arguments.contains("-editMeal") { beginEdit() }
            #endif
        }
        // A Quick add saved from its sheet comes back as a new `meal`.
        .onChange(of: meal) { _, _ in Task { await editor?.load() } }
        .background(NavigationPop(onCommit: {}, onEnd: onLeft))
        .alert(l10n.text("meals.detailDelete"), isPresented: $confirmingDelete) {
            Button(l10n.text("common.delete"), role: .destructive) { delete() }
            Button(l10n.text("common.cancel"), role: .cancel) {}
        } message: {
            Text(l10n.text("meals.detailDeleteMessage"))
        }
        .sheet(item: $edit) { request in
            if let editor {
                NativeMealEditSheet(draft: request.draft, itemID: request.itemID, l10n: l10n,
                                    formatter: formatter, when: when, now: { dayActions.now }) { updated in
                    try await editor.commit(updated, replacing: request.draft.original)
                    var saved = shown
                    saved.createdAt = BakerTimestamp.string(from: updated.createdAt)
                    onSaved(saved)
                    edit = nil
                }
                .presentationDragIndicator(.visible)
            }
        }
        .sheet(isPresented: Binding(get: { moving != nil }, set: { if !$0 { moving = nil } }), onDismiss: {
            if let movedDay {
                self.movedDay = nil
                dayActions.didFinish(movedDay, "day.moved", true)
            } else {
                Task { await editor?.load() }
            }
        }) {
            if let moving, let editor {
                DayDestinationSheet(action: .move, sourceDay: dayActions.source.dateString,
                                    initial: moving.meal.createdAt, now: dayActions.now, l10n: l10n) { date in
                    let saved = try await dayActions.move(moving, to: date, editor: editor)
                    if saved.day == moving.meal.day {
                        onItemsEdited(.detailsChanged)
                    } else {
                        movedDay = saved.day
                    }
                }
                .preferredColorScheme(colorScheme)
                .environment(\.locale, Locale(identifier: "en"))
                .dynamicTypeSize(dynamicTypeSize)
            }
        }
    }

    // MARK: Top

    private func hero(_ photo: UIImage) -> some View {
        Color.clear.frame(height: 205)
            .overlay { Image(uiImage: photo).resizable().scaledToFill() }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .padding(.horizontal, BakerSpacing.screen)
            .accessibilityLabel(l10n.text("camera.yourPhoto"))
    }

    private func beginEdit(itemID: String? = nil) {
        guard let draft = editor?.makeDraft() else { return }
        edit = EditRequest(draft: draft, itemID: itemID)
    }

    @ViewBuilder
    private var editButton: some View {
        if canEditItems || editMode == .quickAdd && onEditQuickAdd != nil {
            Button(l10n.text("camera.edit")) {
                if canEditItems { beginEdit() } else { onEditQuickAdd?() }
            }
            .accessibilityIdentifier("native-entry-detail-edit-button")
        }
    }

    private var titleBlock: some View {
        let meal = shown
        let portion = meal.portionDescription == NativeManualEntryDraft.defaultPortionDescription ? "" : meal.portionDescription
        return VStack(alignment: .leading, spacing: 4) {
            Text(meal.name).bakerType(BakerType.large)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("native-entry-detail-name")
            if items.isEmpty && !portion.isEmpty {
                Text(portion)
                    .bakerType(BakerType.sub)
                    .foregroundStyle(palette.textSecondary.color)
            }
        }
        .padding(.horizontal, BakerSpacing.screen)
        .padding(.bottom, 10)
    }

    private var numbers: some View {
        let totals = shown.totals
        return LogNutritionHero(totals: NutritionValues(calories: totals.calories, protein: totals.protein,
                                                        carbs: totals.carbs, fat: totals.fat),
                                formatter: formatter, l10n: l10n)
        .padding(.horizontal, BakerSpacing.screen)
        .accessibilityIdentifier("native-entry-detail-nutrients")
    }

    // MARK: Ingredients

    @ViewBuilder
    private var ingredients: some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                BakerSectionHeader(l10n.text("library.ingredients")).padding(.horizontal, BakerSpacing.screen)
                VStack(spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        ingredientRow(item)
                            .overlay(alignment: .top) { if index > 0 { NativeScanHairline(inset: 14, palette: palette) } }
                            .transition(.opacity)
                    }
                }
                // The card clips its rows: a row leaving or arriving never draws past its edge.
                .bakerGroupCard()
                .padding(.horizontal, BakerSpacing.screen)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("native-entry-detail-items")
        } else if editor?.failed == true, editMode != .quickAdd {
            HStack(spacing: 12) {
                Label(l10n.text("meals.detailItemsFailed"), systemImage: "exclamationmark.circle")
                    .bakerType(BakerType.sub)
                    .foregroundStyle(palette.textSecondary.color)
                Spacer(minLength: 8)
                Button(l10n.text("common.retry")) { Task { await editor?.load() } }
                    .bakerType(BakerType.body).frame(minHeight: 44)
            }
            .padding(.horizontal, BakerSpacing.screen)
        }
    }

    private func ingredientRow(_ item: MealItem) -> some View {
        let amount = FoodServingText.detail(label: item.servingLabel, quantity: item.servingQuantity, grams: item.grams, formatter: formatter)
        return HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(item.displayName)
                    .bakerType(BakerType.bodyMedium)
                    .foregroundStyle(palette.textPrimary.color)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                    .fixedSize(horizontal: false, vertical: true)
                Text(amount)
                    .monospacedDigit()
                    .bakerType(BakerType.foot)
                    .foregroundStyle(palette.textSecondary.color)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(formatter.calories(item.totals.calories))
                .bakerType(BakerType.bodyMedium.weight(600)).monospacedDigit()
                .foregroundStyle(palette.textPrimary.color)
                .fixedSize()
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("native-entry-detail-item-\(item.id)")
        .padding(.leading, 14).padding(.trailing, 16).padding(.vertical, 9)
        .frame(minHeight: 62)
    }

    // MARK: Delete and again

    private var deleteButton: some View {
        VStack(spacing: 8) {
            BakerActionButton(l10n.text("camera.deleteMeal"), role: .destructive, systemImage: "trash",
                              loading: deleting, tapHaptic: .warning) {
                if deleteUndoes { delete() } else { confirmingDelete = true }
            }
            .disabled(deleting)
            .accessibilityIdentifier("native-entry-detail-delete-button")
            if deleteFailed {
                Text(l10n.text("meals.detailDeleteFailed"))
                    .bakerType(BakerType.foot)
                    .foregroundStyle(palette.ink.color)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("native-entry-detail-delete-error")
            }
        }
        .padding(.horizontal, BakerSpacing.screen)
    }

    /// Repeat floats at standard sizes; at accessibility sizes it scrolls inline above Delete meal.
    @ViewBuilder
    private var againBar: some View {
        if onRepeat != nil, !dynamicTypeSize.isAccessibilitySize {
            repeatControl
            .padding(.horizontal, BakerSpacing.screen)
            .padding(.top, 26)
            .padding(.bottom, 8)
            .background {
                VStack(spacing: 0) {
                    LinearGradient(colors: [palette.background.color.opacity(0), palette.background.color], startPoint: .top, endPoint: .bottom)
                        .frame(height: 26)
                    palette.background.color
                }
                .ignoresSafeArea(edges: .bottom)
                // The bar takes its own taps: nothing scrolled under it can be pressed through it.
            }
        }
    }

    @ViewBuilder
    private var repeatControl: some View {
        if let onRepeat {
            VStack(spacing: 8) {
                if repeatFailed {
                    Text(l10n.text("camera.repeatFailed")).bakerType(BakerType.foot).foregroundStyle(palette.ink.color)
                }
                BakerActionButton(l10n.text("rep.repeat"), systemImage: "repeat", loading: repeating, tapHaptic: nil) {
                    guard !repeating else { return }
                    repeating = true
                    repeatFailed = false
                    Task { @MainActor in
                        defer { repeating = false }
                        if editor?.contents == nil { await editor?.load() }
                        guard let basket = editor?.repeatBasket else { repeatFailed = true; return }
                        BakerHaptic.light.fire()
                        onRepeat(basket, shown)
                    }
                }
                .disabled(repeating || deleting)
                .accessibilityIdentifier("native-entry-detail-again-button")
            }
        }
    }

    private func delete() {
        guard !deleting else { return }
        deleting = true
        deleteFailed = false
        Task { @MainActor in
            let deleted = await onDelete()
            deleting = false
            deleteFailed = !deleted
        }
    }
}

/// The page's pop, from UIKit's own transition. `onCommit` runs as the pop commits: at once for
/// Back, and for a back swipe once the finger lifts and the pop goes on; a swipe that springs back
/// runs nothing. `onEnd` runs when the transition is over. SwiftUI's `onDisappear` comes after
/// both, and later still when a touch lands during the zoom.
private struct NavigationPop: UIViewControllerRepresentable {
    let onCommit: () -> Void
    let onEnd: () -> Void

    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.onCommit = onCommit
        controller.onEnd = onEnd
    }

    final class Controller: UIViewController {
        var onCommit: () -> Void = {}
        var onEnd: () -> Void = {}

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            guard let coordinator = transitionCoordinator else {
                onCommit()
                onEnd()
                return
            }
            if coordinator.isInteractive {
                coordinator.notifyWhenInteractionChanges { [weak self] context in
                    if !context.isCancelled { self?.onCommit() }
                }
            } else {
                onCommit()
            }
            coordinator.animate(alongsideTransition: nil) { [weak self] context in
                if !context.isCancelled { self?.onEnd() }
            }
        }
    }
}

private struct NativeMealEditSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    private var palette: BakerPalette { colorScheme == .dark ? BakerColors.dark : BakerColors.light }
    @Bindable var draft: SavedMealDraft
    let l10n: BakerLocalization
    let formatter: NutritionFormatter
    let when: (Date) -> String
    let now: () -> Date
    let commit: (LedgerMeal) async throws -> Void

    @State private var typedName: String?
    @State private var time: Date
    @State private var target: ScanReviewItemTarget?
    @State private var nextTarget: ScanReviewItemTarget?
    @State private var finding = false
    @State private var adding: FoodSelection?
    @State private var saveFailed = false
    @FocusState private var nameFocused: Bool

    init(draft: SavedMealDraft, itemID: String?, l10n: BakerLocalization, formatter: NutritionFormatter,
         when: @escaping (Date) -> String, now: @escaping () -> Date, commit: @escaping (LedgerMeal) async throws -> Void) {
        self.draft = draft
        self.l10n = l10n
        self.formatter = formatter
        self.when = when
        self.now = now
        self.commit = commit
        _time = State(initialValue: draft.original.createdAt)
        _target = State(initialValue: itemID.map(ScanReviewItemTarget.weigh))
    }

    private var dirty: Bool {
        draft.meal != draft.original || time != draft.original.createdAt ||
            (typedName.map { $0 != draft.meal.name } ?? false)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 10) {
                        TextField(l10n.text("meals.mealName"), text: Binding(
                            get: { typedName ?? draft.meal.name },
                            set: { value in
                                // The field wraps, so Return arrives as a line break: drop it and finish editing.
                                typedName = value.replacingOccurrences(of: "\n", with: "")
                                if value.contains("\n") { nameFocused = false }
                            }), prompt: Text(l10n.text("meals.mealName")).foregroundStyle(palette.ink3.color), axis: .vertical)
                            .textFieldStyle(.plain)
                            .focused($nameFocused)
                            .submitLabel(.done)
                            .bakerType(BakerType.body)
                            .bakerInputWell(focused: nameFocused)
                            .accessibilityLabel(l10n.text("meals.mealName"))
                            .accessibilityIdentifier("native-entry-detail-name-field")
                        BakerMealTimeControl(time: $time, range: { SavedMealEdit.timeRange(of: draft.original.createdAt, now: now()) },
                                              text: when(time), identifier: "native-entry-edit-time", pickerIdentifier: "native-meal-time-picker")
                    }.padding(14).bakerGroupCard()
                    BakerSectionHeader(l10n.text("library.ingredients"))
                    VStack(spacing: 0) {
                        ForEach(draft.meal.items, id: \.id) { item in
                            Button { target = .weigh(item.id) } label: {
                                HStack(spacing: 8) {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(item.name).bakerType(BakerType.body)
                                        Text(formatter.number(item.grams) + " " + l10n.text("meals.gramUnit") + " · " +
                                             l10n.text("log.kcalValue", values: ["calories": formatter.calories(item.totals.calories)]))
                                            .bakerType(BakerType.metadataItalic)
                                    }
                                    Spacer(minLength: 8)
                                    Image(systemName: "chevron.right").imageScale(.small).foregroundStyle(palette.textTertiary.color)
                                }
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                .padding(.horizontal, 14).padding(.vertical, 6)
                                .contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier("native-entry-edit-item-\(item.id)")
                            .overlay(alignment: .top) { if item.id != draft.meal.items.first?.id { NativeScanHairline(inset: 14, palette: palette) } }
                        }
                    }.bakerGroupCard()
                    if draft.canAdd {
                        BakerActionButton(l10n.text("feLog.addItem"), role: .secondary, systemImage: "plus") { finding = true }
                    }
                    if draft.undoMeal != nil {
                        Button(l10n.text("log.undo")) { BakerHaptic.light.fire(); draft.undo() }
                            .bakerType(BakerType.body).frame(minHeight: 44)
                            .accessibilityIdentifier("native-entry-edit-undo")
                    }
                    if draft.meal.items.isEmpty {
                        Text(l10n.text("feLog.emptyEdit")).bakerType(BakerType.metadataItalic)
                    }
                    if draft.failed {
                        Text(l10n.text("meals.editFailed")).bakerType(BakerType.metadata)
                    }
                }.padding(BakerSpacing.screen)
            }
            .disabled(draft.isEditingLocked)
            .bakerFormSheetChrome(title: l10n.text("feLog.editMeal"), canSave: !draft.meal.items.isEmpty,
                                  saving: draft.isEditingLocked, isDirty: dirty,
                                  saveIdentifier: "native-entry-edit-save", cancelIdentifier: "native-entry-edit-cancel",
                                  onSave: save)
            .alert(l10n.text("meals.editFailed"), isPresented: $saveFailed) {
                Button(l10n.text("common.ok"), role: .cancel) {}
            }
            .sheet(item: $target, onDismiss: {
                if let nextTarget { self.nextTarget = nil; target = nextTarget }
            }) { target in
                NativeScanItemSheet(model: draft, target: target, imageURI: nil, regions: [:],
                                    l10n: l10n, formatter: formatter, onRemoved: {},
                                    onChangeFood: { nextTarget = .item($0) })
                    .presentationDragIndicator(.visible)
            }
            .navigationDestination(isPresented: $finding) {
                NativeDescribeFindView(query: "", l10n: l10n, formatter: formatter,
                                       search: { draft.search($0) }) { food in
                    adding = .defaultSelection(of: food)
                }
                .sheet(item: $adding) { selection in
                    NavigationStack {
                        NativeFoodPortionSheet(initial: selection, l10n: l10n, formatter: formatter) {
                            draft.add($0)
                            adding = nil
                            finding = false
                        }
                    }
                }
            }
        }
    }

    private func save() {
        guard !draft.isEditingLocked else { return }
        guard dirty else { dismiss(); return }
        draft.isEditingLocked = true
        Task {
            defer { draft.isEditingLocked = false }
            do {
                try await commit(draft.submission(name: typedName, time: time, now: now()))
            } catch {
                saveFailed = true
            }
        }
    }
}
