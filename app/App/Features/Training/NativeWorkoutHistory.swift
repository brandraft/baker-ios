import BakerLedger
import SwiftUI

/// Sessions by week, Monday to Sunday, newest first, each with a monochrome volume strip.
struct NativeWorkoutHistory: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let model: TrainingModel
    @Environment(\.trainingToasts) private var toasts
    @State private var query = ""
    @State private var searching = false
    @State private var past = false
    @State private var selecting = false
    @State private var selection: Set<String> = []
    private var weeks: [TrainingHistoryWeek] {
        TrainingLogic.historyWeeks(model.state.workouts, live: model.state.active, query: query)
    }
    var body: some View {
        let weeks = weeks
        let unit = model.weightUnit
        let heaviest = (model.state.workouts + (model.state.active.map { [$0] } ?? []))
            .map { TrainingLogic.volume($0, unit: unit) }.max() ?? 0
        let first = weeks.first.flatMap { $0.live?.id ?? $0.workouts.first?.id }
        TrainingCenteredPage(title: trainingS8("history"), empty: !searching && model.state.workouts.isEmpty && model.state.active == nil) {
            TrainingFailure(model: model)
            if searching {
                BakerSearchField(trainingText("searchWorkouts"), text: $query)
                    .accessibilityIdentifier("training-history-search")
                    .padding(.bottom, 16)
            }
            if searching && !query.isEmpty && weeks.isEmpty {
                BakerEmptyStateView(title: trainingText("noMatchingWorkouts"), message: trainingText("tryDifferentSearch"),
                                    systemImage: "magnifyingglass")
            } else if model.state.workouts.isEmpty && model.state.active == nil {
                TrainingMeta(trainingText("noHistory"), ink: 3).frame(maxWidth: .infinity).multilineTextAlignment(.center)
            }
            ForEach(Array(weeks.enumerated()), id: \.element.id) { index, week in
                let count = week.workouts.count + (week.live == nil ? 0 : 1)
                VStack(alignment: .leading, spacing: 0) {
                    TrainingSectionHeader(title: label(week) + " · " + trainingText(count == 1 ? "fe.sessionOne" : "fe.sessions", ["count": count]))
                        .padding(.top, index == 0 ? 0 : 18)
                    TrainingFramedGroup {
                        if let live = week.live {
                            NavigationLink(value: BakerRoute.training(.active)) {
                                TrainingVolumeStripRow(date: trainingText("today"), name: TrainingLogic.title(live),
                                                       fraction: fraction(live, heaviest), latest: live.id == first).padding(.horizontal, 16)
                            }
                            .buttonStyle(TrainingRowStyle())
                            .simultaneousGesture(TapGesture().onEnded { BakerHaptic.selection.fire() })
                            .accessibilityLabel(trainingS8("liveLabel", ["name": TrainingLogic.title(live),
                                                                         "minutes": TrainingLogic.sessionMinutes(live, now: model.currentDate)]))
                            .accessibilityIdentifier("training-live")
                        }
                        ForEach(week.workouts) { workout in
                            if workout.id != week.workouts.first?.id || week.live != nil { TrainingFramedDivider() }
                            row(workout, fraction: fraction(workout, heaviest), latest: workout.id == first).padding(.horizontal, 16)
                        }
                    }
                }
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if selecting {
                    Button(BakerLocalization().text("common.done")) { selecting = false; selection = [] }
                        .accessibilityIdentifier("training-select-toggle")
                } else {
                    Button(trainingText("searchWorkouts"), systemImage: "magnifyingglass") {
                        withAnimation(trainingLayoutMotion(BakerMotion.snap, reduceMotion: reduceMotion)) { searching.toggle() }
                        if !searching { query = "" }
                    }
                    .labelStyle(.iconOnly)
                    .accessibilityIdentifier("training-history-search-toggle")
                    Button(trainingS8("logPast"), systemImage: "plus") { past = true }
                        .labelStyle(.iconOnly)
                        .accessibilityIdentifier("training-log-past")
                }
            }
        }
        .trainingDeleteSelection(selecting: $selecting, selection: $selection, countKey: "training.deleteWorkoutsCount") {
            await model.deleteWorkouts($0)
        }
        .sheet(isPresented: $past) {
            NativeWorkoutEditor(
                model: model,
                workout: TrainingWorkout(name: "", startedAt: model.currentDate.addingTimeInterval(-3600), endedAt: model.currentDate))
            .trainingDevSheetType()
        }
    }
    /// "This week", "Last week", or the week's dates.
    private func label(_ week: TrainingHistoryWeek) -> String {
        let calendar = TrainingLogic.historyCalendar()
        if let previous = calendar.date(byAdding: .weekOfYear, value: -1, to: model.currentDate),
           calendar.isDate(week.id, equalTo: previous, toGranularity: .weekOfYear) {
            return trainingText("fe.lastWeek")
        }
        if calendar.isDate(week.id, equalTo: model.currentDate, toGranularity: .weekOfYear) { return trainingS8("thisWeek") }
        // Day first, like the rows under it: "28 Sep – 4 Oct".
        // `end` is the week's Sunday.
        return TrainingFormat.dayMonth(week.id, timeZone: calendar.timeZone) + " – " + TrainingFormat.dayMonth(week.end, timeZone: calendar.timeZone)
    }
    private func fraction(_ workout: TrainingWorkout, _ heaviest: Double) -> Double {
        heaviest > 0 ? TrainingLogic.volume(workout, unit: model.weightUnit) / heaviest : 0
    }
    @ViewBuilder private func row(_ workout: TrainingWorkout, fraction: Double, latest: Bool) -> some View {
        let strip = TrainingVolumeStripRow(date: TrainingFormat.dayMonth(workout.startedAt), name: TrainingLogic.title(workout),
                                           fraction: fraction, latest: latest, selected: selecting ? selection.contains(workout.id) : nil)
        let label = trainingS8("sessionLabel", ["name": TrainingLogic.title(workout),
                                                "date": TrainingFormat.day(workout.startedAt),
                                                "volume": TrainingFormat.grouped(TrainingLogic.volume(workout, unit: model.weightUnit)),
                                                "unit": trainingText(model.weightUnit == .kilograms ? "kilograms" : "pounds")])
        Group {
            if selecting {
                Button {
                    BakerHaptic.selection.fire()
                    if !selection.insert(workout.id).inserted { selection.remove(workout.id) }
                } label: { strip }
                .buttonStyle(TrainingRowStyle())
                .accessibilityAddTraits(selection.contains(workout.id) ? [.isSelected] : [])
            } else {
                NavigationLink(value: BakerRoute.training(.saved(workout.id))) { strip }
                    .buttonStyle(TrainingRowStyle())
                    .simultaneousGesture(TapGesture().onEnded { BakerHaptic.selection.fire() })
                    .contextMenu {
                        Button(trainingText("select"), systemImage: "checkmark.circle") {
                            selecting = true
                            selection = [workout.id]
                        }
                        Button(trainingText("deleteWorkoutAction"), systemImage: "trash", role: .destructive) { delete(workout) }
                    }
            }
        }
        .accessibilityLabel(label)
        .accessibilityIdentifier("training-history-\(workout.id)")
    }
    private func delete(_ workout: TrainingWorkout) {
        Task {
            guard await model.deleteWorkout(workout.id) else { return }
            BakerHaptic.warning.fire()
            toasts?.show(trainingS8("deletedToast", ["name": TrainingLogic.title(workout)])) { _ = await model.restoreDeletedWorkout(workout) }
        }
    }
}

/// A saved workout, centered: the day, its duration and volume, and each movement as it was lifted.
struct NativeSavedWorkout: View {
    let model: TrainingModel
    let id: String
    @Environment(\.dismiss) private var dismiss
    @Environment(\.trainingZoom) private var zoom
    @State private var editing = false
    @State private var proofOpened = false
    let openLogger: () -> Void
    private var editorProof: Bool {
        DevRouteGate.isEnabled
            && ["WorkoutEditor", "WorkoutEditorNoHistory"].contains(DevLaunchArguments.parse(CommandLine.arguments)?.screenName ?? "")
    }
    var body: some View {
        if let w = model.state.workouts.first(where: { $0.id == id }) {
            let unit = model.weightUnit
            let line = [TrainingFormat.shortDay(w.startedAt), trainingS8("minutes", ["count": TrainingLogic.sessionMinutes(w, now: model.currentDate)]),
                        TrainingFormat.grouped(TrainingLogic.volume(w, unit: unit)) + " " + unit.symbol].joined(separator: " · ")
            // The sets that set a weight record, by movement: the receipt marks them in ink.
            let records = TrainingLogic.sessionSummary(w, history: model.state.workouts, unit: unit, now: model.currentDate).recordSetByMovement
            TrainingCenteredPage(title: TrainingLogic.title(w)) {
                TrainingFailure(model: model)
                VStack(alignment: .leading, spacing: 4) {
                    Text(TrainingFormat.grouped(TrainingLogic.volume(w, unit: unit)) + " " + unit.symbol)
                        .bakerType(BakerType.large).monospacedDigit()
                    TrainingMeta([TrainingFormat.shortDay(w.startedAt),
                                  trainingS8("minutes", ["count": TrainingLogic.sessionMinutes(w, now: model.currentDate)]),
                                  TrainingFormat.sets(w.completedSets)].joined(separator: " · "))
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(16).bakerGroupCard()
                .accessibilityElement(children: .ignore).accessibilityLabel(line)
                .padding(.bottom, 14)
                TrainingFramedGroup {
                    ForEach(Array(w.movements.enumerated()), id: \.element.id) { index, movement in
                        if index > 0 { TrainingFramedDivider() }
                        let record = records[movement.id] != nil
                        TrainingFramedRow {
                            // A record is italic "Record" in ink beside the movement (under it at accessibility sizes): no colour, no trophy.
                            TrainingNameMeta(name: TrainingCatalog.displayName(movement.exercise)) {
                                if record { TrainingMeta(trainingS8("record"), ink: 1).accessibilityIdentifier("training-receipt-record") }
                            }
                        } trailing: {
                            TrainingMeta(trainingReceiptLine(movement, unit: unit)).multilineTextAlignment(.trailing)
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(TrainingCatalog.displayName(movement.exercise) + ", " + trainingReceiptLine(movement, unit: unit)
                                            + (record ? ", " + trainingS8("record") : ""))
                    }
                }
                if !w.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    TrainingMeta(w.note).padding(.horizontal, 4).padding(.top, 12)
                }
                Group {
                    if model.hasSavedRoutine(for: w.id) {
                        TrainingMeta(trainingText("routineSaved"), ink: 3).frame(minHeight: 44)
                            .accessibilityIdentifier("training-routine-saved")
                    } else {
                        TrainingInlineLink(title: trainingText("saveAsRoutine"), sign: .plus) {
                            BakerHaptic.light.fire()
                            Task { _ = await model.saveRoutine(fromWorkoutID: w.id) }
                        }
                        .disabled(model.busy)
                        .accessibilityIdentifier("training-save-as-routine")
                    }
                }
                .padding(.horizontal, 2).padding(.top, 6)
            } bottom: {
                if model.state.active == nil {
                    BakerActionButton(trainingS8("repeat"), tapHaptic: .medium) {
                        Task { if await model.start(TrainingLogic.routine(from: w)) { openLogger() } }
                    }
                    .accessibilityIdentifier("training-repeat")
                } else {
                    BakerActionButton(trainingS8("continue"), tapHaptic: .medium) {
                        openLogger()
                    }
                    .accessibilityIdentifier("training-continue")
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(trainingText("edit")) { BakerHaptic.selection.fire(); editing = true }
                        .accessibilityIdentifier("training-edit-workout")
                }
            }
            .task {
                if editorProof && !proofOpened {
                    proofOpened = true
                    editing = true
                }
            }
            // The editor proofs (and the UI tests built on them) start inside the first movement's sets.
            .sheet(isPresented: $editing) { NativeWorkoutEditor(model: model, workout: w, openFirst: editorProof) { dismiss() }.trainingDevSheetType() }
            .disabled(model.busy)
        }
    }
}

/// Whether a logged session can be saved: named, with sets in every movement.
func trainingCanSave(_ workout: TrainingWorkout) -> Bool {
    // An unnamed workout without a routine is titled by what it trains, so only a routine's workout needs a name.
    (workout.routineID == nil || !workout.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) && !workout.movements.isEmpty
        && !workout.movements.contains { $0.sets.isEmpty }
}

/// Saves a corrected or past session: every set counts, the duration sets the end.
@MainActor func trainingSaveWorkout(_ model: TrainingModel, _ draft: TrainingWorkout, minutes: Int) async -> Bool {
    var workout = draft
    let typed = workout.name.trimmingCharacters(in: .whitespacesAndNewlines)
    // Unnamed: the stored placeholder, never shown; the title comes from what it trains.
    workout.name = typed.isEmpty ? TrainingLogic.defaultName : typed
    let original = model.state.workouts.first { $0.id == workout.id }
    workout.endedAt = TrainingLogic.editedEnd(original: original, start: workout.startedAt, minutes: minutes, now: model.currentDate)
    workout.updatedAt = Date()
    workout.restEndsAt = nil
    for i in workout.movements.indices {
        for j in workout.movements[i].sets.indices { workout.movements[i].sets[j].completed = true }
    }
    return await model.change { state in
        if let i = state.workouts.firstIndex(where: { $0.id == workout.id }) {
            state.workouts[i] = workout
        } else {
            state.workouts.append(workout)
        }
    }
}

/// A session's lifted volume as the editor shows it: every set of its weighted movements.
func trainingDraftVolume(_ workout: TrainingWorkout, unit: TrainingWeightUnit) -> Double {
    workout.movements.filter { $0.exercise.mode == .weighted }.flatMap(\.sets)
        .reduce(0) { $0 + unit.displayed($1.weightKg) * Double($1.reps) }
}

/// The fields of a logged session: name, every movement and its sets, date, duration and note.
struct TrainingWorkoutFields: View {
    let model: TrainingModel
    @Binding var workout: TrainingWorkout
    @Binding var minutes: String
    @Binding var open: String?
    let excluding: String
    /// A past workout being logged now, rather than a saved one being corrected.
    var isNew = false
    /// Deletes a saved session; nil while logging a new one.
    var delete: (() -> Void)? = nil
    /// Opens reorder mode in the sheet that owns these fields.
    var reorder: () -> Void = {}
    let addMovement: () -> Void
    @State private var choosingDate = false
    @FocusState private var naming: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    var body: some View {
        let palette = trainingPalette(scheme)
        TrainingFramedGroup {
            VStack(alignment: .leading, spacing: 6) {
                TextField(trainingText("workoutName"), text: $workout.name,
                          prompt: Text(TrainingLogic.title(workout)).foregroundStyle(palette.ink3.color))
                    .textFieldStyle(.plain)
                    .focused($naming)
                    .bakerType(BakerType.body)
                    .bakerInputWell(focused: naming)
                    .accessibilityIdentifier("training-workout-name")
                TrainingMeta(TrainingFormat.dayMonth(workout.startedAt) + " · "
                             + TrainingFormat.grouped(trainingDraftVolume(workout, unit: model.weightUnit)) + " " + model.weightUnit.symbol, ink: 3)
                    .padding(.leading, 4)
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
        }
        TrainingEditorCards(movements: $workout.movements, open: $open, unit: model.weightUnit, session: true, reorder: reorder) {
            TrainingLogic.editorHistory(for: $0.exercise, workouts: model.state.workouts, excluding: excluding, before: workout.startedAt)
        }
        .padding(.top, 12)
        TrainingAddMovementButton(title: trainingS8("addMovement"), action: addMovement)
            .accessibilityLabel(trainingS8("addMovement"))
            .accessibilityIdentifier("training-workout-editor-add-exercise")
            .padding(.top, 12)
        TrainingFramedGroup {
            // The app's one date form ("Monday 30 November, 18:05"); the calendar opens under it.
            Button {
                BakerHaptic.selection.fire()
                withAnimation(trainingLayoutMotion(BakerMotion.snap, reduceMotion: reduceMotion)) { choosingDate.toggle() }
            } label: {
                TrainingFramedRow {
                    Text(trainingS8("date")).bakerType(BakerType.body)
                } trailing: {
                    Text(TrainingFormat.dayTime(workout.startedAt))
                        .bakerType(TrainingType.meta).monospacedDigit()
                        .foregroundStyle(choosingDate ? palette.ink.color : palette.ink2.color)
                        .multilineTextAlignment(typeSize.isAccessibilitySize ? .leading : .trailing)
                        .fixedSize(horizontal: !typeSize.isAccessibilitySize, vertical: true)
                }
            }
            .buttonStyle(TrainingRowStyle())
            // Never squeezed while the calendar is inserted, so Duration can't ride up over the date.
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel(trainingText("p4.dateValue", ["value": TrainingFormat.dayTime(workout.startedAt)]))
            .accessibilityValue(choosingDate ? trainingS8("expanded") : trainingS8("collapsed"))
            .accessibilityIdentifier("training-workout-date")
            // The calendar stays mounted and opens by height and opacity, clipped to the group.
            DatePicker(trainingS8("date"), selection: $workout.startedAt, in: ...model.currentDate)
                .datePickerStyle(.graphical)
                .labelsHidden()
                .padding(.horizontal, 12)
                .opacity(choosingDate ? 1 : 0)
                .frame(height: choosingDate ? nil : 0, alignment: .top)
                .clipped()
                .allowsHitTesting(choosingDate)
                .accessibilityHidden(!choosingDate)
            TrainingFramedDivider()
            BakerNumberField(trainingText("duration"), text: $minutes, prompt: "0", unit: trainingText("minutesShort"),
                             keyboardType: .numberPad, accessibilityIdentifier: "training-workout-duration")
            TrainingFramedDivider()
            TrainingNotesField(text: $workout.note)
        }
        .padding(.top, 14)
        if let delete {
            BakerActionButton(trainingText("fe.deleteSession"), role: .destructive, action: delete)
                .accessibilityIdentifier("training-delete-workout")
                .padding(.top, 14)
        }
    }
}

/// Edit session, or log a past workout: one sheet with Cancel and Save. Corrections never touch a routine.
struct NativeWorkoutEditor: View {
    let model: TrainingModel
    @State private var workout: TrainingWorkout
    @State private var minutes: String
    @State private var initialMinutes: String
    private let isNew: Bool
    /// Runs after a saved session is deleted, so the page under the sheet can leave too.
    var deleted: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.trainingToasts) private var toasts
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var localToasts = TrainingToasts()
    @State private var original: TrainingWorkout?
    @State private var open: String?
    @State private var picking = false
    @State private var reordering = false
    /// `openFirst` opens the first movement's sets; otherwise the sheet opens on every movement's total.
    init(model: TrainingModel, workout: TrainingWorkout, openFirst: Bool = false, deleted: (() -> Void)? = nil) {
        self.model = model
        self.deleted = deleted
        _open = State(initialValue: openFirst ? workout.movements.first?.id : nil)
        let saved = model.state.workouts.contains { $0.id == workout.id }
        var draft = workout
        // The stored default name never becomes text; the field shows what it trains as its prompt.
        if saved, workout.routineID == nil, TrainingLogic.isPlaceholder(workout.name) { draft.name = "" }
        isNew = !saved
        _workout = State(initialValue: draft)
        let duration = String(saved ? TrainingLogic.editMinutes(workout, now: model.currentDate) : 45)
        _minutes = State(initialValue: duration)
        _initialMinutes = State(initialValue: duration)
    }
    var body: some View {
        let palette = trainingPalette(scheme)
        NavigationStack {
            ScrollViewReader { proxy in
                Group {
                    if reordering {
                        TrainingReorderList(movements: $workout.movements, supersets: false) {
                            BakerHaptic.selection.fire()
                            reordering = false
                        }
                    } else {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 0) {
                                TrainingWorkoutFields(model: model, workout: $workout, minutes: $minutes, open: $open, excluding: workout.id,
                                                      isNew: isNew, delete: isNew ? nil : delete,
                                                      reorder: {
                                                          UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                                                          BakerHaptic.selection.fire()
                                                          reordering = true
                                                      }) { picking = true }
                                TrainingFailure(model: model)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .trainingMargins().padding(.vertical, 16)
                        }
                    }
                }
                .scrollDismissesKeyboard(.interactively)
                .trainingRevealsFields(proxy, reduceMotion: reduceMotion)
            }
            .foregroundStyle(palette.ink.color)
            .tint(palette.ink.color)
            .bakerPaperGround()
            .bakerFormSheetChrome(title: isNew ? trainingS8("logPast") : trainingText("fe.editSession"),
                                  canSave: trainingCanSave(workout) && validMinutes != nil, saving: model.busy,
                                  isDirty: minutes != initialMinutes || original.map { workout != $0 } == true,
                                  saveIdentifier: "training-workout-save", cancelIdentifier: "training-sheet-cancel", onSave: save)
            .sheet(isPresented: $picking) {
                NativeExercisePicker(model: model) { es in
                    let added = es.map {
                        TrainingLogic.editorMovement($0, workouts: model.state.workouts, count: 1, excluding: workout.id, before: workout.startedAt,
                                                     unit: model.weightUnit)
                    }
                    workout.movements.append(contentsOf: added)
                    if let first = added.first { open = first.id }
                    return true
                }
                .trainingDevSheetType()
            }
            .environment(\.trainingToasts, localToasts)
            .safeAreaInset(edge: .bottom, spacing: 0) { BakerToastHost(state: localToasts.state) }
        }
        .disabled(model.busy)
        .presentationDragIndicator(.visible)
        .onAppear { if original == nil { original = workout } }
    }
    private var validMinutes: Int? { Int(minutes).flatMap { (1...TrainingCanvas.maximumMinutes).contains($0) ? $0 : nil } }

    private func save() {
        guard let minutes = validMinutes else { return }
        Task {
            if await trainingSaveWorkout(model, workout, minutes: minutes) {
                BakerHaptic.success.fire()
                toasts?.show(isNew ? trainingS8("savedToast", ["name": TrainingLogic.title(workout)]) : trainingS8("changesSaved"))
                dismiss()
            }
        }
    }
    private func delete() {
        guard let saved = model.state.workouts.first(where: { $0.id == workout.id }) else { return }
        Task {
            guard await model.deleteWorkout(saved.id) else { return }
            BakerHaptic.warning.fire()
            toasts?.show(trainingS8("deletedToast", ["name": TrainingLogic.title(saved)])) { _ = await model.restoreDeletedWorkout(saved) }
            dismiss()
            deleted?()
        }
    }
}
