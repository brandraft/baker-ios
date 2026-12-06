import BakerLedger
import SwiftUI

/// The movement library as a sheet for adding: search, filters, a choice of movements, Add.
struct NativeExercisePicker: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let model: TrainingModel
    var toastOnAdd = true
    var successOnAdd = true
    let onAdd: ([TrainingExercise]) async -> Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.trainingToasts) private var toasts
    @State private var selected: [String] = []
    var body: some View {
        NavigationStack {
            TrainingLibraryList(model: model, selected: $selected)
                .bakerFlowSheetChrome(title: trainingText("fe.exercises"), isDirty: !selected.isEmpty,
                                      cancelIdentifier: "training-library-close")
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if !selected.isEmpty {
                        BakerActionButton(trainingS8("addCount", ["count": selected.count]), disabled: model.busy) { add() }
                            .trainingMargins().padding(.vertical, 8)
                            .accessibilityIdentifier("training-add-selected")
                            .transition(.opacity)
                    }
                }
                .animation(trainingLayoutMotion(BakerMotion.reveal, reduceMotion: reduceMotion), value: selected.isEmpty)
        }
        .presentationDragIndicator(.visible)
        .disabled(model.busy)
        .interactiveDismissDisabled(model.busy || !selected.isEmpty)
    }
    private func add() {
        let exercises = selected.compactMap { id in model.exercises.first { $0.id == id } }
        Task {
            guard await onAdd(exercises) else { return }
            if successOnAdd { BakerHaptic.success.fire() }
            if toastOnAdd { toasts?.show(exercises.count == 1 ? trainingS8("addedOne") : trainingS8("addedMany", ["count": exercises.count])) }
            dismiss()
        }
    }
}

/// Exercises: rounded search with filters, and grouped rows of exercise names and equipment.
struct TrainingLibraryList: View {
    let model: TrainingModel
    @Binding var selected: [String]
    @Environment(\.colorScheme) private var scheme
    @State private var query = ""
    @State private var muscle = ""
    @State private var equipment = ""
    @State private var custom = false
    private var filtered: [TrainingExercise] {
        TrainingCatalog.filtered(model.exercises, query: query, category: muscle, equipment: equipment)
    }
    var body: some View {
        let p = trainingPalette(scheme)
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                BakerSearchField(trainingText("fe.searchLibrary"), text: $query)
                    .accessibilityIdentifier("training-exercise-search")
                filters
            }
            .trainingMargins().padding(.top, 8).padding(.bottom, 4)
            TrainingFailure(model: model)
            Group {
                if filtered.isEmpty {
                    BakerCenterField {
                        Button { custom = true } label: {
                            TrainingMeta(query.trimmingCharacters(in: .whitespaces).isEmpty ? trainingText("noExercises")
                                         : trainingS8("noMatch", ["query": query.trimmingCharacters(in: .whitespaces)]), ink: 3)
                                .multilineTextAlignment(.center).frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("training-library-create")
                        .trainingMargins()
                    }
                } else {
                    ScrollView {
                        TrainingFramedGroup(lazy: true) {
                            ForEach(Array(filtered.enumerated()), id: \.element.id) { index, exercise in
                                if index > 0 { TrainingFramedDivider() }
                                row(exercise)
                            }
                        }
                        .trainingMargins().padding(.vertical, 14)
                    }
                }
            }
            .scrollDismissesKeyboard(.immediately)
        }
        .foregroundStyle(p.ink.color)
        .tint(p.ink.color)
        .bakerPaperGround()
        .navigationTitle(trainingText("fe.exercises"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(trainingText("customExercise"), systemImage: "plus") { custom = true }
                    .labelStyle(.iconOnly)
                    .accessibilityIdentifier("training-custom-exercise")
            }
        }
        .sheet(isPresented: $custom) { NativeCustomExercise(model: model, name: query.trimmingCharacters(in: .whitespaces)).trainingDevSheetType() }
    }

    /// Muscle group and equipment, the library's two existing filters, in one native menu.
    private var filters: some View {
        let on = !muscle.isEmpty || !equipment.isEmpty
        return Menu {
            Picker(trainingText("fe.muscles"), selection: $muscle) {
                Text(trainingS8("all")).tag("")
                ForEach(TrainingCatalog.muscleGroups(model.exercises), id: \.self) { Text($0).tag($0) }
            }
            Picker(trainingText("equipment"), selection: $equipment) {
                Text(trainingText("allEquipment")).tag("")
                ForEach(Array(Set(model.exercises.map(\.equipment))).sorted(), id: \.self) { Text($0).tag($0) }
            }
        } label: {
            Image(systemName: on ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                .font(.system(size: 22, weight: .light))
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .onChange(of: muscle) { BakerHaptic.selection.fire() }
        .onChange(of: equipment) { BakerHaptic.selection.fire() }
        .accessibilityLabel(trainingText("fe.filters"))
        .accessibilityValue([muscle, equipment].filter { !$0.isEmpty }.joined(separator: ", "))
        .accessibilityIdentifier("training-equipment")
    }

    @ViewBuilder private func row(_ exercise: TrainingExercise) -> some View {
        let kind = trainingLibraryKind(exercise)
        let on = selected.contains(exercise.id)
        Button {
            BakerHaptic.selection.fire()
            if on { selected.removeAll { $0 == exercise.id } } else { selected.append(exercise.id) }
        } label: {
            TrainingFramedRow {
                Text(exercise.name).bakerType(BakerType.body).fixedSize(horizontal: false, vertical: true)
            } trailing: {
                HStack(spacing: 10) {
                    TrainingMeta(kind)
                    Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.system(size: 20, weight: .light))
                        .foregroundStyle(on ? trainingPalette(scheme).ink.color : trainingPalette(scheme).ink3.color)
                }
            }
        }
        .buttonStyle(TrainingRowStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(exercise.name + ", " + kind)
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("training-pick-\(exercise.id)")
    }
}

/// A library row's one column: "Timed", "Bodyweight", or the equipment.
func trainingLibraryKind(_ exercise: TrainingExercise) -> String {
    switch exercise.mode {
    case .timed: return trainingText("fe.modeTimed")
    case .bodyweight: return trainingText("fe.modeBodyweight")
    case .weighted, .assisted: return exercise.equipment.replacingOccurrences(of: " / ", with: " · ")
    }
}

struct NativeCustomExercise: View {
    let model: TrainingModel
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var mode = TrainingMode.weighted
    private let initialName: String
    init(model: TrainingModel, name: String = "") {
        self.model = model
        initialName = name
        _name = State(initialValue: name)
    }
    private var canSave: Bool { !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !model.busy }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 0) {
                    BakerFormField(BakerLocalization().text("common.name"), text: $name,
                                   prompt: trainingText("exerciseNamePlaceholder"),
                                   accessibilityIdentifier: "training-custom-name")
                    Divider().padding(.leading, 16)
                    HStack(spacing: 12) {
                        Text(trainingText("loggingMode")).bakerType(BakerType.body).fixedSize()
                        Spacer(minLength: 8)
                        Picker(trainingText("loggingMode"), selection: $mode) {
                            ForEach(TrainingMode.allCases, id: \.self) { Text(trainingText($0.rawValue)).tag($0) }
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                        .fixedSize(horizontal: true, vertical: false)
                    }
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .frame(maxWidth: .infinity, minHeight: 48)
                }
                .bakerGroupCard()
                .trainingMargins().padding(.vertical, 16)
                TrainingFailure(model: model)
            }
            .bakerFormSheetChrome(title: trainingText("customExercise"), canSave: canSave, saving: model.busy,
                                  isDirty: name != initialName || mode != .weighted, saveIdentifier: "training-custom-save",
                                  cancelIdentifier: "training-sheet-cancel", onSave: save)
        }
        .presentationDragIndicator(.visible)
        .presentationBackground(BakerSemanticColor.page.color)
    }
    private func save() {
        Task {
            let e = TrainingExercise(
                id: "custom-" + UUID().uuidString,
                name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                category: trainingText("custom"), equipment: trainingText("custom"), mode: mode)
            if await model.change({ $0.exercises.append(e) }) { BakerHaptic.success.fire(); dismiss() }
        }
    }
}
