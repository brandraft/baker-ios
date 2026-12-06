import BakerLedger
import SwiftUI

/// A routine's name and notes over all its movements: drag a handle to reorder, open a row for its sets.
struct NativeRoutineEditor: View {
    let model: TrainingModel
    @State var routine: TrainingRoutine
    var proofLibrary = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.trainingToasts) private var toasts
    @State private var originalRoutine: TrainingRoutine?
    @State private var picking = false
    @State private var open: String?
    @State private var localToasts = TrainingToasts()
    /// The movement just added from the library, scrolled into view above the toast.
    @State private var reveal: String?
    @FocusState private var naming: Bool
    @State private var reordering = false
    /// `openFirst` opens the first movement's sets; otherwise the editor opens on the overview of every movement.
    init(model: TrainingModel, routine: TrainingRoutine, proofLibrary: Bool = false, openFirst: Bool = false) {
        self.model = model
        self.proofLibrary = proofLibrary
        _routine = State(initialValue: routine)
        _open = State(initialValue: openFirst ? routine.movements.first?.id : nil)
    }
    @State private var confirmingDelete = false
    private var isNew: Bool { !model.state.routines.contains { $0.id == routine.id } }
    private var canSave: Bool {
        !routine.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !routine.movements.isEmpty
            && !routine.movements.contains { $0.sets.isEmpty } && !model.busy
    }
    var body: some View {
        let palette = trainingPalette(scheme)
        let sets = routine.movements.reduce(0) { $0 + $1.sets.count }
        NavigationStack {
            ScrollViewReader { proxy in
              Group {
                if reordering {
                    TrainingReorderList(movements: $routine.movements, supersets: true) {
                        BakerHaptic.selection.fire()
                        reordering = false
                    }
                } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        TrainingFramedGroup {
                            HStack(spacing: 10) {
                                TextField(trainingText("routineName"), text: $routine.name,
                                          prompt: Text(trainingText("routineName")).foregroundStyle(palette.ink3.color))
                                    .focused($naming)
                                    .textFieldStyle(.plain)
                                    .bakerType(BakerType.body)
                                    .bakerInputWell(focused: naming)
                                    .accessibilityLabel(trainingText("routineName"))
                                    .accessibilityIdentifier("training-routine-name")
                                TrainingMeta(TrainingFormat.sets(sets)).fixedSize()
                            }
                            .padding(.horizontal, 14).padding(.vertical, 10)
                            TrainingFramedDivider()
                            TrainingNotesField(text: $routine.note)
                        }
                        TrainingEditorCards(movements: $routine.movements, open: $open, unit: model.weightUnit, supersets: true, cascadePrescriptions: true,
                                            reorder: {
                                                naming = false
                                                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                                                BakerHaptic.selection.fire()
                                                reordering = true
                                            }) {
                            TrainingLogic.editorHistory(for: $0.exercise, workouts: model.state.workouts)
                        }
                        .padding(.top, 12)
                        VStack(spacing: 10) {
                            // Focus leaves the name first, so the keyboard doesn't come back when the library closes.
                            TrainingAddMovementButton { naming = false; picking = true }
                                .accessibilityIdentifier("training-routine-add-exercise")
                            if !isNew {
                                BakerActionButton(trainingText("deleteRoutineAction"), role: .destructive) { confirmingDelete = true }
                                    .accessibilityIdentifier("training-delete-routine")
                            }
                        }
                        .padding(.top, 14)
                        TrainingFailure(model: model)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .trainingMargins().padding(.vertical, 16)
                }
                }
              }
                .scrollDismissesKeyboard(.interactively)
                .trainingRevealsFields(proxy, reduceMotion: reduceMotion)
                .onChange(of: picking) { _, open in
                    guard !open, let id = reveal else { return }
                    reveal = nil
                    withAnimation(trainingLayoutMotion(BakerMotion.reveal, reduceMotion: reduceMotion)) { proxy.scrollTo(id, anchor: .bottom) }
                }
                .task {
                    if DevRouteGate.isEnabled {
                        let anchor = DevAccessibilityOptions.parse(CommandLine.arguments).scrollAnchor
                        if anchor == .working || anchor == .validation {
                            open = routine.movements.first?.id
                            try? await Task.sleep(for: .milliseconds(600))
                            proxy.scrollTo(anchor == .working ? "training-editor-actions" : "training-editor-first-set", anchor: .top)
                        }
                        if proofLibrary { picking = true }
                    }
                }
            }
            .foregroundStyle(palette.ink.color)
            .tint(palette.ink.color)
            .bakerPaperGround()
            .bakerFormSheetChrome(title: trainingText(isNew ? "newRoutine" : "fe.editRoutine"), canSave: canSave,
                                  saving: model.busy, isDirty: originalRoutine.map { routine != $0 } ?? false,
                                  saveIdentifier: "training-routine-save", cancelIdentifier: "training-sheet-cancel", onSave: save)
            .confirmationDialog(trainingText("deleteRoutineAction"), isPresented: $confirmingDelete, titleVisibility: .visible) {
                Button(trainingText("delete"), role: .destructive, action: delete)
            }
            .sheet(isPresented: $picking) {
                NativeExercisePicker(model: model) { exercises in
                    let added = exercises.map {
                        TrainingLogic.editorMovement($0, workouts: model.state.workouts, unit: model.weightUnit)
                    }
                    // The first card's actions row carries the proof anchor's id; later cards carry their own.
                    if let first = added.first { reveal = routine.movements.isEmpty ? "training-editor-actions" : first.id }
                    routine.movements.append(contentsOf: added)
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
        .onAppear { if originalRoutine == nil { originalRoutine = routine } }
    }
    private func delete() {
        guard let saved = originalRoutine, let index = model.state.routines.firstIndex(where: { $0.id == saved.id }) else { return }
        Task {
            if await model.deleteRoutine(saved.id) {
                BakerHaptic.warning.fire()
                toasts?.show(trainingS8("deletedToast", ["name": saved.name])) { _ = await model.restoreDeletedRoutine(saved, at: index) }
                dismiss()
            }
        }
    }
    private func save() {
        Task {
            routine.name = routine.name.trimmingCharacters(in: .whitespacesAndNewlines)
            if await model.saveRoutine(routine) {
                BakerHaptic.success.fire()
                toasts?.show(trainingS8("savedToast", ["name": routine.name]))
                dismiss()
            }
        }
    }
}

/// The notes row under a routine's or a session's name.
struct TrainingNotesField: View {
    @Binding var text: String
    @FocusState private var isFocused: Bool
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let palette = trainingPalette(scheme)
        TextField(trainingS8("notes"), text: $text, prompt: Text(trainingS8("notes")).foregroundStyle(palette.ink3.color), axis: .vertical)
            .textFieldStyle(.plain)
            .focused($isFocused)
            .bakerType(BakerType.body).lineLimit(1...4)
            .foregroundStyle(palette.ink.color)
            .bakerInputWell(focused: isFocused)
            .padding(.horizontal, 14).padding(.vertical, 10)
            .accessibilityIdentifier("training-routine-note")
    }
}

/// `+ Add movement`: idiomatic bordered capsule button opening the exercise picker.
struct TrainingAddMovementButton: View {
    var title = trainingS8("addMovement")
    let action: () -> Void
    var body: some View {
        BakerActionButton(title, role: .secondary, systemImage: "plus") {
            // Every editor field (name, notes, set numbers) lets go first, so nothing refocuses when the
            // library closes.
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            action()
        }
    }
}

/// All movements of a routine or a logged session in one group. A routine row reorders by its handle;
/// a session row shows what the movement contributed. Either opens for its sets.
struct TrainingEditorCards: View {
    @Binding var movements: [TrainingMovement]
    @Binding var open: String?
    let unit: TrainingWeightUnit
    var supersets = false
    var cascadePrescriptions = false
    /// A session's rows: the movement's volume instead of its prescription, a chevron instead of a handle.
    var session = false
    /// Opens reorder mode: the native list with its drag handles (`TrainingReorderList`).
    var reorder: () -> Void = {}
    let history: (TrainingMovement) -> [TrainingSet]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let labels = supersets ? trainingSupersetLabels(movements) : [:]
        if !movements.isEmpty {
            TrainingFramedGroup {
                ForEach($movements) { $movement in
                    let index = movements.firstIndex { $0.id == movement.id } ?? 0
                    VStack(spacing: 0) {
                        if index > 0 { TrainingFramedDivider() }
                        TrainingEditorMovement(
                            movement: $movement, history: history(movement), unit: unit, proofAnchor: index == 0, cascadePrescriptions: cascadePrescriptions,
                            session: session, superset: labels[movement.id],
                            open: open == movement.id,
                            toggle: {
                                BakerHaptic.selection.fire()
                                // No layout animation: the centered field re-centers in one step, and an animated
                                // header would slide through the new set rows. Only the chevron turns.
                                var still = Transaction()
                                still.disablesAnimations = true
                                withTransaction(still) { open = open == movement.id ? nil : movement.id }
                            },
                            canMoveUp: index > 0, canMoveDown: index + 1 < movements.count,
                            moveUp: { move(index, to: index - 1) }, moveDown: { move(index, to: index + 1) },
                            remove: {
                                movements.removeAll { $0.id == movement.id }
                                movements = TrainingCanvas.normalizedSupersets(movements)
                            },
                            joined: supersets && index > 0 ? supersetBinding(index) : nil,
                            reorder: movements.count > 1 ? reorder : nil
                        )
                    }
                    .background(trainingPalette(scheme).surfaceCard.color)
                }
            }
        }
    }
    private func move(_ source: Int, to destination: Int) {
        BakerHaptic.selection.fire()
        withAnimation(trainingLayoutMotion(BakerMotion.snap, reduceMotion: reduceMotion)) {
            TrainingLogic.moveMovement(&movements, from: source, to: destination)
            movements = TrainingCanvas.normalizedSupersets(movements)
        }
    }
    private func supersetBinding(_ index: Int) -> Binding<Bool> {
        Binding(
            get: {
                movements.indices.contains(index) && movements[index].supersetID != nil
                    && movements[index].supersetID == movements[index - 1].supersetID
            },
            set: { on in
                guard movements.indices.contains(index) else { return }
                let id = movements[index].id
                let edited = on ? TrainingCanvas.linkingWithPrevious(id, in: movements) : TrainingCanvas.unlinkingFromPrevious(id, in: movements)
                if let edited { movements = edited }
            })
    }
}

/// One movement row: name and prescription (or volume); open, its sets with last time and its actions.
struct TrainingEditorMovement: View {
    @Binding var movement: TrainingMovement
    let history: [TrainingSet]
    let unit: TrainingWeightUnit
    var proofAnchor = false
    var cascadePrescriptions = false
    var session = false
    var superset: String?
    let open: Bool
    let toggle: () -> Void
    let canMoveUp: Bool
    let canMoveDown: Bool
    let moveUp: () -> Void
    let moveDown: () -> Void
    let remove: () -> Void
    var joined: Binding<Bool>?
    /// Reorder mode; nil with a single movement.
    var reorder: (() -> Void)?
    @State private var removing = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var type
    private var name: String { TrainingCatalog.displayName(movement.exercise) }
    /// "4×8 · A1" for a routine; "1,024 kg" or "3 × 60 s" for a session.
    private var summary: String {
        if session {
            let volume = movement.sets.reduce(0.0) { total, set in
                total + (movement.exercise.mode == .weighted ? unit.displayed(set.weightKg) * Double(set.reps) : 0)
            }
            // An unloaded weighted movement shows its sets × reps, not "0 kg".
            return movement.exercise.mode == .weighted && volume > 0 ? TrainingFormat.grouped(volume) + " " + unit.symbol
                : trainingReceiptLine(movement, unit: unit)
        }
        return trainingCompactPrescription(movement, tight: true) + (superset.map { " · " + $0 } ?? "")
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if open {
                ForEach($movement.sets) { $set in
                    let index = movement.sets.firstIndex { $0.id == set.id } ?? 0
                    TrainingFramedDivider()
                    TrainingEditorSetRow(set: $set, number: index + 1, mode: movement.exercise.mode, unit: unit,
                                         last: history.indices.contains(index) ? history[index] : nil,
                                         matchingFollowers: { cascadePrescriptions ? TrainingLogic.matchingFollowers(after: index, in: movement) : [] },
                                         applyToFollowers: { values, ids in
                                             TrainingLogic.applyPrescription(values, to: ids, in: &movement)
                                         })
                        .id(proofAnchor && index == 0 ? "training-editor-first-set" : set.id)
                        .accessibilityIdentifier("training-editor-set-\(index + 1)")
                        .contextMenu {
                            Button(trainingText("removeSet"), systemImage: "minus", role: .destructive) {
                                movement.sets.removeAll { $0.id == set.id }
                            }
                        }
                }
                TrainingFramedDivider()
                actions.id(proofAnchor ? "training-editor-actions" : movement.id)
            }
        }
        .modifier(TrainingSupersetRule(on: superset != nil && !session))
        .frame(maxWidth: .infinity, alignment: .leading)
        .confirmationDialog(trainingText("removeExerciseConfirm"), isPresented: $removing, titleVisibility: .visible) {
            Button(trainingText("remove"), role: .destructive, action: remove)
        }
        .onChange(of: movement.restSeconds) { BakerHaptic.selection.fire() }
    }
    private var header: some View {
        let palette = trainingPalette(scheme)
        return HStack(spacing: 4) {
            Button(action: toggle) {
                let layout = type.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 6))
                // A session row is one target: name, volume and chevron all open it. At accessibility sizes the
                // volume goes under the name and the chevron stays beside them.
                HStack(spacing: 8) {
                    layout {
                        Text(name).bakerType(BakerType.body).fixedSize(horizontal: false, vertical: true)
                        if session && !type.isAccessibilitySize { Spacer(minLength: 8) }
                        TrainingMeta(summary, ink: session ? 2 : 3)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if session { TrainingChevron(open: open).padding(.trailing, 11) }
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            // The row style has no press animation, so the label can't carry the open/close into motion.
            .buttonStyle(TrainingRowStyle())
            .accessibilityLabel(name + ", " + summary)
            .accessibilityValue(open ? trainingS8("expanded") : trainingS8("collapsed"))
            .accessibilityIdentifier("training-editor-movement-" + movement.exercise.id)
            if !session {
                // The handle opens reorder mode, the native list whose handles drag; VoiceOver moves in place.
                Button { reorder?() } label: {
                    Image(systemName: "line.3.horizontal")
                        .font(.system(size: 17, weight: .regular)).foregroundStyle(palette.ink2.color)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(reorder == nil)
                .opacity(reorder == nil ? 0.4 : 1)
                .accessibilityLabel(trainingS8("reorderMovement", ["name": name]))
                .accessibilityAction(named: trainingText("moveUp")) { if canMoveUp { moveUp() } }
                .accessibilityAction(named: trainingText("moveDown")) { if canMoveDown { moveDown() } }
                .accessibilityIdentifier("training-editor-reorder-" + movement.exercise.id)
            }
        }
        .foregroundStyle(palette.ink.color)
        .padding(.leading, 15).padding(.trailing, 4).padding(.vertical, 2)
    }
    private var actions: some View {
        let palette = trainingPalette(scheme)
        let rest = TrainingFormat.totalMinutesClock(movement.restSeconds)
        return HStack(spacing: 4) {
            Button {
                BakerHaptic.light.fire()
                movement.sets.append(TrainingLogic.editorSet(previous: movement.sets.last, history: history))
            } label: {
                HStack(spacing: 8) {
                    Text(trainingText("addSet")).bakerType(TrainingType.meta)
                    Image(systemName: "plus").font(.system(size: 16, weight: .light))
                }
                .foregroundStyle(palette.ink2.color)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(trainingText("addSet"))
            .accessibilityIdentifier("training-editor-add-set")
            Menu {
                Picker(trainingText("rest"), selection: $movement.restSeconds) {
                    ForEach(TrainingLogic.restOptions(including: movement.restSeconds), id: \.self) { Text(TrainingFormat.totalMinutesClock($0)).tag($0) }
                }
            } label: {
                TrainingMeta(BakerLocalization().text("training.restValue", values: ["value": rest]))
                    .padding(.horizontal, 6).frame(minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityLabel(BakerLocalization().text("training.restValue", values: ["value": rest]))
            Menu {
                Picker(trainingText("loggingMode"), selection: $movement.exercise.mode) {
                    ForEach(TrainingMode.allCases, id: \.self) { Text(trainingText($0.rawValue)).tag($0) }
                }
            } label: {
                Image(systemName: "slider.horizontal.3").font(.system(size: 17, weight: .light))
                    .foregroundStyle(palette.ink2.color).frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel(trainingText("loggingMode") + ", " + trainingText(movement.exercise.mode.rawValue))
            Menu {
                Button(trainingText("moveUp"), systemImage: "arrow.up", action: moveUp).disabled(!canMoveUp)
                Button(trainingText("moveDown"), systemImage: "arrow.down", action: moveDown).disabled(!canMoveDown)
                if let reorder {
                    Button(trainingText("canvas.reorder"), systemImage: "line.3.horizontal", action: reorder)
                        .accessibilityIdentifier("training-editor-reorder")
                }
                if let joined {
                    Toggle(isOn: joined) {
                        Text(trainingText("canvas.superset"))
                        Text(trainingText("canvas.supersetSubtitle"))
                        Image(systemName: "link")
                    }
                }
                Divider()
                Button(trainingText("canvas.removeShort"), systemImage: "trash", role: .destructive) { removing = true }
                    .accessibilityIdentifier("training-editor-remove-" + movement.exercise.id)
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 17, weight: .regular))
                    .foregroundStyle(palette.ink2.color).frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel(trainingS8("movementActions"))
            .accessibilityIdentifier("training-editor-actions-" + movement.exercise.id)
        }
        .padding(.leading, 15).padding(.trailing, 4)
    }
}

/// A set in the editor: its number (tap for the kind), the values, and last time beside them in monochrome.
struct TrainingEditorSetRow: View {
    @Binding var set: TrainingSet
    let number: Int
    let mode: TrainingMode
    let unit: TrainingWeightUnit
    let last: TrainingSet?
    let matchingFollowers: () -> Set<String>
    let applyToFollowers: (TrainingSet, Set<String>) -> Void
    @State private var followers: Set<String> = []

    private func edit<Value: Equatable>(_ key: WritableKeyPath<TrainingSet, Value>, to value: Value) {
        guard set[keyPath: key] != value else { return }
        set[keyPath: key] = value
        if !followers.isEmpty { applyToFollowers(set, followers) }
    }

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var type
    var body: some View {
        let palette = trainingPalette(scheme)
        let layout = type.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 10))
        VStack(alignment: .leading, spacing: 0) {
            layout {
                Menu {
                    Picker(trainingText("setKind"), selection: $set.kind) {
                        ForEach(TrainingSetKind.allCases, id: \.self) { Text(trainingText($0.rawValue)).tag($0) }
                    }
                } label: {
                    // A work set shows its number; another kind its initial, framed by a hairline.
                    Text(set.kind == .work ? "\(number)" : String(trainingText(set.kind.rawValue).prefix(1)))
                        .bakerType(set.kind == .work ? BakerType.body : BakerType.bodyMedium).monospacedDigit()
                        .foregroundStyle(set.kind == .work ? palette.ink2.color : palette.ink.color)
                        .frame(minWidth: 28, minHeight: 28)
                        .overlay { if set.kind != .work { Capsule().strokeBorder(palette.ruleStrong.color, lineWidth: 1) } }
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(trainingText("setKind") + ", " + trainingText(set.kind.rawValue))
                .accessibilityHint(BakerLocalization().text("training.setNumber", values: ["number": number]))
                .onChange(of: set.kind) { BakerHaptic.selection.fire() }
                (type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 6))) {
                    if mode == .weighted || mode == .assisted {
                        HStack(spacing: 6) {
                            TrainingValueField(value: Binding(get: { unit.displayed(set.weightKg) }, set: { edit(\.weightKg, to: unit.kilograms($0)) }),
                                               decimal: true, width: 66, reveal: revealID, beginEditing: { followers = matchingFollowers() },
                                               label: trainingText("setWeightSpoken", ["number": number, "unit": trainingText(unit == .kilograms ? "kilograms" : "pounds")]))
                            unitLabel(unit.symbol)
                        }
                    }
                    if mode == .timed {
                        HStack(spacing: 6) {
                            TrainingValueField(value: Binding(get: { Double(set.seconds) }, set: { edit(\.seconds, to: max(0, Int($0))) }),
                                               decimal: false, width: 66, reveal: revealID, beginEditing: { followers = matchingFollowers() },
                                               label: trainingText("setSecondsSpoken", ["number": number]))
                            unitLabel(trainingText("secondsSymbol"))
                        }
                    } else {
                        HStack(spacing: 6) {
                            TrainingValueField(value: Binding(get: { Double(set.reps) }, set: { edit(\.reps, to: max(0, Int($0))) }),
                                               decimal: false, width: 52, reveal: revealID, beginEditing: { followers = matchingFollowers() },
                                               label: trainingText("setRepsSpoken", ["number": number]))
                            unitLabel(trainingText("reps"))
                        }
                    }
                }
                if !type.isAccessibilitySize { Spacer(minLength: 0) }
            }
            .frame(minHeight: 44)
            // Last time sits under the fields: beside them it would push the row past a 44 pt margin.
            // Ink3 for the old set, ink for a gain ("+2.5"); a drop stays neutral (no sign, no colour).
            if last != nil { lastLine(palette).padding(.leading, type.isAccessibilitySize ? 9 : 54).padding(.bottom, 4) }
        }
        .padding(.leading, 6).padding(.trailing, 15).padding(.vertical, 4)
        .frame(minHeight: 52)
        .background { Color.clear.id(revealID) }
        .accessibilityElement(children: .contain)
    }
    @ViewBuilder private func lastLine(_ palette: BakerPalette) -> some View {
        if let last {
            // "Last 100 × 5" and the gain stay two texts; side by side when they fit, otherwise the gain goes under
            // and each wraps inside the card's padding (accessibility sizes).
            let previous = Text(BakerLocalization().text("training.editorLast", values: ["value": TrainingFormat.compactSet(last, mode: mode, unit: unit)]))
                .foregroundStyle(palette.ink3.color)
            let gain = TrainingLogic.editorImprovement(set, over: last, mode: mode, unit: unit)
                .map { Text("+" + TrainingFormat.number($0)).foregroundStyle(palette.ink.color) }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    previous
                    if let gain { gain }
                }
                .fixedSize()
                VStack(alignment: .leading, spacing: 2) {
                    previous.fixedSize(horizontal: false, vertical: true)
                    if let gain { gain.fixedSize(horizontal: false, vertical: true) }
                }
            }
            .bakerType(TrainingType.meta).monospacedDigit()
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    private var revealID: String { "training-editor-field-" + set.id }
    private func unitLabel(_ text: String) -> some View {
        TrainingMeta(text).fixedSize()
    }
}

/// A number field on paper with a rule hairline that turns ink while focused. Typing replaces a value the
/// user hasn't typed into (or a zero): focus empties it and shows it as the prompt (`TrainingFieldEntry`).
/// It has no title, so no word ever stands in for a number; VoiceOver reads `label`.
struct TrainingValueField: View {
    @Binding var value: Double
    let decimal: Bool
    var width: CGFloat = 66
    /// The scroll id brought above the keyboard when the field takes focus.
    var reveal: String?
    var beginEditing: () -> Void = {}
    let label: String
    @State private var text = ""
    @State private var held: String?
    @State private var typed = false
    /// The value when focus arrived: what an empty or invalid entry goes back to.
    @State private var start: Double?
    @FocusState private var focused: Bool
    @Environment(\.trainingRevealField) private var revealField
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var type
    var body: some View {
        let palette = trainingPalette(scheme)
        TextField("", text: $text, prompt: Text(held ?? "0").foregroundStyle(palette.textTertiary.color))
            .focused($focused)
            .textFieldStyle(.plain)
            .keyboardType(decimal ? .decimalPad : .numberPad)
            .multilineTextAlignment(.center)
            .bakerType(BakerType.bodyMedium).monospacedDigit()
            .frame(minHeight: type.isAccessibilitySize ? 44 : 36)
            .frame(width: type.isAccessibilitySize ? nil : width)
            .frame(maxWidth: type.isAccessibilitySize ? .infinity : nil)
            .lineLimit(1)
            .background(palette.paper.color, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(focused ? palette.ink.color : palette.rule.color, lineWidth: focused ? 1.5 : 0.5) }
            .accessibilityLabel(label)
            // Out of focus, VoiceOver (and the UI tests) read the number that is saved.
            .accessibilityValue(focused ? TrainingFieldEntry(text: text, held: held).shown : TrainingFormat.number(value))
            .onAppear { text = TrainingFormat.number(value) }
            .onChange(of: value) { _, now in if !focused { text = TrainingFormat.number(now) } }
            .onChange(of: focused) { _, now in
                if now {
                    beginEditing()
                    start = value
                    // A run-loop turn later: the field writes its own text back as it becomes first responder.
                    DispatchQueue.main.async {
                        guard focused else { return }
                        let entry = TrainingFieldEntry.focused(text, typed: typed)
                        text = entry.text
                        held = entry.held
                    }
                    if let reveal { revealField?(reveal) }
                } else {
                    // Shown and saved must match: write what the field ends on, or put the old value back.
                    if let number = Self.parse(TrainingFieldEntry(text: text, held: held).ended, decimal: decimal) {
                        value = number
                    } else if let start {
                        value = start
                    }
                    text = TrainingFormat.number(value)
                    held = nil
                    start = nil
                }
            }
            .onChange(of: text) { old, now in
                guard focused, old != now, let number = Self.parse(now, decimal: decimal) else { return }
                typed = true
                value = number
            }
    }

    /// A number the field can hold, or nil for empty or invalid text.
    static func parse(_ text: String, decimal: Bool) -> Double? {
        guard !text.isEmpty, let number = BakerDecimalParser.parse(text), number < Double(Int.max)
        else { return nil }
        return decimal ? number : number.rounded(.down)
    }
}

private struct TrainingRevealFieldKey: EnvironmentKey { static let defaultValue: ((String) -> Void)? = nil }
extension EnvironmentValues {
    /// Scrolls a focused field's row above the keyboard; set by each editor's scroll view.
    var trainingRevealField: ((String) -> Void)? {
        get { self[TrainingRevealFieldKey.self] }
        set { self[TrainingRevealFieldKey.self] = newValue }
    }
}

extension View {
    /// Brings a focused field's row to the middle of the visible area once the keyboard has risen.
    func trainingRevealsFields(_ proxy: ScrollViewProxy, reduceMotion: Bool) -> some View {
        environment(\.trainingRevealField) { id in
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(BakerMotion.keyboardRise))
                withAnimation(trainingLayoutMotion(BakerMotion.reveal, reduceMotion: reduceMotion)) { proxy.scrollTo(id, anchor: .center) }
            }
        }
    }
}
