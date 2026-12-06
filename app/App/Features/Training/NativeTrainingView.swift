import BakerLedger
import SwiftUI

/// The training stack: home, routines, the library, exercises, history and saved sessions.
struct NativeTrainingView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let model: TrainingModel
    var proofScreen: String?
    let route: TrainingRoute
    let router: BakerRouter
    let draft: TrainingFinishDraft
    let zoom: Namespace.ID
    let toasts: TrainingToasts
    let discardLogger: () -> Void
    let finishDisappeared: () -> Void
    let onSaved: (String) -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var editingRoutine: TrainingRoutine?
    @State private var initializedProof = false
    @State private var selecting = false
    @State private var selection: Set<String> = []
    @State private var emptyWorkout = false
    var body: some View {
        Group {
            switch route {
            case .hub: home
            case .routine(let id):
                NativeTrainingRoutine(model: model, id: id, router: router) { editingRoutine = $0 }
                    .trainingZoomDestination(id, in: reduceMotion ? nil : zoom)
            case .active:
                NativeWorkoutLogger(model: model, router: router, draft: draft, discardLogger: discardLogger).environment(\.trainingZoom, nil)
            case .finish:
                NativeWorkoutFinish(model: model, draft: draft, onSaved: onSaved)
                    .background(FinishDisappearance(completed: finishDisappeared))
            case .history: NativeWorkoutHistory(model: model)
            case .saved(let id): NativeSavedWorkout(model: model, id: id) { router.push(.training(.active)) }
            case .exercise: home
            }
        }
        .onChange(of: model.state.routines.map(\.id)) { _, ids in router.removeMissingRoutine(from: ids) }
        .overlayPreferenceValue(TodayDockBounds.self) { dock in
            if route != .active && router.path.last == .training(route) {
                GeometryReader { geometry in
                    BakerToastHost(state: toasts.state)
                        .padding(.bottom, dock.map { max(0, geometry.size.height - geometry[$0].minY) } ?? 12)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                }
            }
        }
        .sheet(item: $editingRoutine) {
            // The editor proofs (and the UI tests built on them) start inside the first movement's sets.
            NativeRoutineEditor(model: model, routine: $0, proofLibrary: proofScreen == "ExercisePicker",
                                openFirst: ["RoutineEditor", "RoutineEditorNoHistory", "RoutineEditorOpenSession"].contains(proofScreen ?? ""))
            .trainingDevSheetType()
        }
        .sheet(isPresented: $emptyWorkout) {
            NativeExercisePicker(model: model, toastOnAdd: false, successOnAdd: false) { exercises in
                guard await model.start() else { return false }
                let movements = exercises.map {
                    TrainingSeed.movement($0, workouts: model.state.workouts, unit: model.weightUnit, bar: TrainingPlateInventory.defaults(for: model.weightUnit).bar)
                }
                let started = await model.updateActive { $0.movements = movements }
                if started { router.push(.training(.active)) }
                return started
            }
            .trainingDevSheetType()
        }
        .disabled(model.busy)
        .task { if route == .hub, proofScreen != nil { await openProof() } }
        .environment(\.trainingToasts, toasts)
        .environment(\.trainingZoom, reduceMotion ? nil : zoom)
    }

    // MARK: Home

    private var home: some View {
        TrainingCenteredPage(title: trainingText("training")) {
            TrainingFailure(model: model)
            if !model.loaded {
                ProgressView().frame(maxWidth: .infinity).task { await model.load() }
            } else {
                routines
            }
        } bottom: {
            // While selecting, the delete pill (trainingDeleteSelection) owns the bottom; this slot draws nothing,
            // and the page leaves its inset out entirely so the field keeps its height.
            if !selecting, let active = model.state.active {
                let sets = active.movements.flatMap(\.sets)
                BakerActionButton(trainingText("canvas.continueNamed", ["name": TrainingLogic.title(active)]), tapHaptic: .medium) {
                    router.push(.training(.active))
                }
                .accessibilityLabel(trainingS8("continueLabel", ["name": TrainingLogic.title(active), "done": sets.filter(\.completed).count, "total": sets.count]))
                .accessibilityIdentifier("training-resume")
            } else if !selecting, model.loaded {
                // VoiceOver reads the visible words once; Voice Control answers to them or to the old "Empty workout".
                BakerActionButton(trainingText("canvas.startEmpty")) {
                    emptyWorkout = true
                }
                .accessibilityInputLabels([trainingText("canvas.startEmpty"), trainingText("fe.startEmpty"), trainingS8("emptyWorkout")])
                .accessibilityIdentifier("training-start-empty")
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if selecting {
                    Button(BakerLocalization().text("common.done")) { selecting = false; selection = [] }
                        .accessibilityIdentifier("training-select-toggle")
                } else {
                    Button(trainingS8("history")) { BakerHaptic.selection.fire(); router.push(.training(.history)) }
                        .accessibilityIdentifier("training-history")
                }
            }
        }
        .trainingDeleteSelection(selecting: $selecting, selection: $selection, countKey: "training.deleteRoutinesCount") {
            await model.deleteRoutines($0)
        }
    }

    /// The session in progress and every routine with the day it was last trained.
    @ViewBuilder private var routines: some View {
        let active = model.state.active
        if let active, !selecting {
            TrainingSectionHeader(title: trainingText("canvas.inProgress"))
            TrainingFramedGroup { liveRow(active) }
                .padding(.bottom, 18)
        }
        TrainingSectionHeader(title: trainingText("canvas.routines")) {
            if !selecting {
                TrainingInlineLink(title: trainingText("newAction"), sign: .plus) { editingRoutine = TrainingRoutine(name: "") }
                    .accessibilityLabel(trainingText("newRoutine"))
                    .accessibilityIdentifier("training-create-routine")
            }
        }
        if model.state.routines.isEmpty {
            TrainingMeta(trainingText("noRoutines"), ink: 3)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 2)
                .padding(.bottom, 12)
        } else {
            TrainingFramedGroup {
                ForEach(Array(model.state.routines.enumerated()), id: \.element.id) { index, routine in
                    if index > 0 { TrainingFramedDivider() }
                    routineRow(routine, index: index)
                }
            }
        }
    }

    /// The live workout: name, minutes and sets, and Continue.
    private func liveRow(_ active: TrainingWorkout) -> some View {
        let sets = active.movements.flatMap(\.sets)
        return Button {
            BakerHaptic.selection.fire()
            router.push(.training(.active))
        } label: {
            TrainingFramedRow() {
                VStack(alignment: .leading, spacing: 2) {
                    Text(TrainingLogic.title(active)).bakerType(BakerType.bodyMedium).fixedSize(horizontal: false, vertical: true)
                    TimelineView(.periodic(from: .now, by: 30)) { _ in
                        TrainingMeta(trainingS8("minutes", ["count": TrainingLogic.sessionMinutes(active, now: model.currentDate)])
                                     + " · " + trainingText("canvas.tallySets", ["done": sets.filter(\.completed).count, "total": sets.count]))
                    }
                }
            } trailing: {
                Text(trainingS8("continue")).bakerType(BakerType.foot.weight(600))
                    .foregroundStyle(trainingPalette(scheme).onAccent.color)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(trainingPalette(scheme).ink.color, in: Capsule())
            }
        }
        .buttonStyle(TrainingRowStyle())
        .accessibilityLabel(trainingS8("liveLabel", ["name": TrainingLogic.title(active),
                                                     "minutes": TrainingLogic.sessionMinutes(active, now: model.currentDate)]))
        .accessibilityHint(trainingS8("continue"))
        .accessibilityIdentifier("training-live-row")
    }

    private func routineRow(_ routine: TrainingRoutine, index: Int) -> some View {
        let chosen = selection.contains(routine.id)
        let last = TrainingLogic.lastSession(of: routine, in: model.state.workouts)
        return Button {
            BakerHaptic.selection.fire()
            if selecting {
                if !selection.insert(routine.id).inserted { selection.remove(routine.id) }
            } else {
                router.push(.training(.routine(routine.id)))
            }
        } label: {
            TrainingFramedRow(stacks: false) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(routine.name).bakerType(BakerType.bodyMedium)
                    let facts = TrainingRoutineFacts(routine: routine, workouts: model.state.workouts)
                    TrainingMeta(([TrainingFormat.movements(routine.movements.count), TrainingFormat.sets(facts.sets)]
                        + (last.map { [trainingShortDate($0.startedAt, today: model.currentDate)] } ?? [])).joined(separator: " · "))
                }
            } trailing: {
                if selecting {
                    Image(systemName: chosen ? "checkmark.circle.fill" : "circle").font(.system(size: 20, weight: .light))
                        .foregroundStyle(chosen ? trainingPalette(scheme).ink.color : trainingPalette(scheme).ink3.color)
                        .accessibilityHidden(true)
                } else {
                    TrainingChevron()
                }
            }
        }
        .buttonStyle(TrainingRowStyle())
        .trainingZoomSource(routine.id, in: reduceMotion ? nil : zoom)
        .accessibilityLabel(routine.name + (last.map { ", " + trainingS8("lastDone", ["date": TrainingFormat.day($0.startedAt)]) } ?? ""))
        .accessibilityAddTraits(selecting && chosen ? .isSelected : [])
        .accessibilityIdentifier("training-routine-\(index)")
        .contextMenu {
            if !selecting {
                Button(trainingText("select"), systemImage: "checkmark.circle") {
                    selecting = true
                    selection = [routine.id]
                }
                Button(trainingText("deleteRoutineAction"), systemImage: "trash", role: .destructive) {
                    Task {
                        if await model.deleteRoutine(routine.id) {
                            BakerHaptic.warning.fire()
                            toasts.show(trainingS8("deletedToast", ["name": routine.name])) { _ = await model.restoreDeletedRoutine(routine, at: index) }
                        }
                    }
                }
            }
        }
    }

    // MARK: Proof routes

    private func openFinishProof() {
        guard let workout = model.state.active else { return }
        draft.review = workout
        draft.name = workout.name
        draft.note = workout.note
        draft.startedAt = nil
        draft.endedAt = nil
        draft.openedAt = max(model.currentDate, workout.startedAt)
        draft.baseStartedAt = workout.startedAt
        router.replacePath(with: router.path + [.training(.active), .training(.finish)])
    }

    private func openProof() async {
        guard !initializedProof else { return }
        initializedProof = true
        await model.load()
        #if DEBUG
        let browse: Set<String> = ["Training", "Routine", "RoutineEditor", "RoutineEditorNoHistory", "ExerciseLibrary", "ExercisePicker",
                                   "WorkoutHistory", "WorkoutDetail", "TrainingExercise"]
        if let proofScreen, browse.contains(proofScreen) {
            _ = await model.change {
                $0 = TrainingLogic.browseProof(at: model.currentDate)
                if proofScreen == "Training", CommandLine.arguments.contains("-trainingIdle") { $0.active = nil }
                if proofScreen == "WorkoutHistory", CommandLine.arguments.contains("-yearBoundaryWeek") {
                    let day = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: 12))!
                    $0.active = nil
                    $0.workouts = [TrainingWorkout(name: "Upper A", startedAt: day, endedAt: day.addingTimeInterval(60 * 38),
                                                   movements: $0.workouts.first?.movements ?? [])]
                }
                if proofScreen == "TrainingExercise" { $0.workouts = TrainingLogic.exerciseHistoryProof(at: model.currentDate) }
            }
        }
        #endif
        switch proofScreen {
        #if DEBUG
        case "WorkoutProgress", "WorkoutRest", "WorkoutAll", "WorkoutFinished":
            _ = await model.change {
                $0 = TrainingLogic.workoutProof(at: model.currentDate,
                    finished: proofScreen == "WorkoutFinished", resting: proofScreen == "WorkoutRest")
            }
            if proofScreen == "WorkoutFinished" { openFinishProof() }
            else { router.push(.training(.active)) }
        #endif
        case "Workout", "WorkoutComparison", "WorkoutLoad", "LoadBreakdown", "WorkoutReorder", "WorkoutTime", "WorkoutKeyboard":
            router.push(.training(.active))
        case "WorkoutFinish", "WorkoutFinishClimb":
            _ = await model.updateActive { w in
                for i in w.movements.indices {
                    for j in w.movements[i].sets.indices { w.movements[i].sets[j].completed = true }
                }
                w.movements[0].sets[0].weightKg = 62.5
                w.movements[1].sets[0].reps = 10
                w.movements[2].sets[0].weightKg = 18
            }
            openFinishProof()
        case "WorkoutTimed":
            _ = await model.updateActive { w in
                w.movements = [TrainingMovement(exercise: TrainingCatalog.exercise("plank")!)]
            }
            router.push(.training(.active))
        case "TrainingExercise": router.push(.training(.exercise("barbell-bench-press")))
        case "WorkoutEditor", "WorkoutEditorNoHistory":
            if proofScreen == "WorkoutEditor" {
                _ = await model.change { state in
                    var older = state.workouts[0]
                    older.id = "editor-older"
                    older.startedAt = older.startedAt.addingTimeInterval(-7 * 86400)
                    older.endedAt = older.endedAt?.addingTimeInterval(-7 * 86400)
                    older.movements[0].sets[0].weightKg = 57.5
                    state.workouts.append(older)
                }
            }
            if let w = model.state.workouts.first { router.push(.training(.saved(w.id))) }
        case "WorkoutHistory": router.push(.training(.history))
        case "WorkoutDetail":
            _ = await model.change { $0.active = nil }
            if let w = model.state.workouts.max(by: { $0.startedAt < $1.startedAt }) { router.push(.training(.saved(w.id))) }
        case "Routine": if let r = model.state.routines.first { router.push(.training(.routine(r.id))) }
        case "RoutineEditor", "RoutineEditorNoHistory", "RoutineEditorOpenSession", "ExercisePicker":
            if proofScreen == "RoutineEditorNoHistory" { _ = await model.change { $0.workouts = [] } }
            if proofScreen == "RoutineEditorOpenSession", var w = model.state.workouts.first {
                w.routineID = nil
                w.name = "Open session"
                w.movements = [TrainingLogic.editorMovement(TrainingCatalog.exercise("machine-lat-pulldown") ?? TrainingCatalog.exercise("lat-pulldown")!, workouts: [])]
                w.movements[0].sets = [TrainingSet(weightKg: 50, reps: 10, completed: true), TrainingSet(weightKg: 50, reps: 8, completed: true)]
                _ = await model.change { $0.workouts = [w] }
                _ = await model.saveRoutine(fromWorkoutID: w.id)
                editingRoutine = model.state.routines.last
            } else if var r = model.state.routines.first {
                if proofScreen == "RoutineEditor" { r.movements[0].sets[0].weightKg = 62.5 }
                editingRoutine = r
            }
        default: break
        }
    }
}

/// What a routine holds: movements, sets and how long it took last time.
struct TrainingRoutineFacts {
    let routine: TrainingRoutine
    let workouts: [TrainingWorkout]
    var sets: Int { routine.movements.reduce(0) { $0 + $1.sets.count } }
    var minutes: Int? { TrainingLogic.routineMinutes(routine, workouts: workouts) }
    /// "5 movements · 16 sets · 56 min"
    var line: String {
        ([TrainingFormat.movements(routine.movements.count), TrainingFormat.sets(sets)]
            + (minutes.map { [trainingS8("minutes", ["count": $0])] } ?? [])).joined(separator: " · ")
    }
    /// "16 sets · 56 min"
    var short: String {
        ([TrainingFormat.sets(sets)] + (minutes.map { [trainingS8("minutes", ["count": $0])] } ?? []))
            .joined(separator: " · ")
    }
}

/// A routine’s prescription and start action.
struct NativeTrainingRoutine: View {
    let model: TrainingModel
    let id: String
    let router: BakerRouter
    let edit: (TrainingRoutine) -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.trainingZoom) private var zoom
    var body: some View {
        if let routine = model.state.routines.first(where: { $0.id == id }) {
            let facts = TrainingRoutineFacts(routine: routine, workouts: model.state.workouts)
            let last = TrainingLogic.lastSession(of: routine, in: model.state.workouts)
            let supersets = trainingSupersetLabels(routine.movements)
            TrainingCenteredPage(title: routine.name) {
                TrainingFailure(model: model)
                TrainingMeta(([facts.line] + (last.map { [trainingShortDate($0.startedAt, today: model.currentDate)] } ?? [])).joined(separator: " · "), ink: 2)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(16).bakerGroupCard()
                    .padding(.bottom, 14)
                    .accessibilityLabel(facts.short + (last.map { ", " + trainingS8("lastDone", ["date": TrainingFormat.day($0.startedAt)]) } ?? ""))
                TrainingFramedGroup {
                    ForEach(Array(routine.movements.enumerated()), id: \.element.id) { index, movement in
                        if index > 0 { TrainingFramedDivider() }
                        row(movement, superset: supersets[movement.id])
                    }
                }
                if !routine.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    TrainingMeta(routine.note, ink: 2).padding(.horizontal, 4).padding(.top, 12)
                }
            } bottom: {
                if model.state.active == nil {
                    BakerActionButton(trainingS8("start"), tapHaptic: .medium) {
                        Task { if await model.start(routine) { router.push(.training(.active)) } }
                    }
                    .accessibilityIdentifier("training-start-routine")
                } else {
                    BakerActionButton(trainingS8("continue"), tapHaptic: .medium) {
                        router.push(.training(.active))
                    }
                    .accessibilityIdentifier("training-continue")
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(trainingText("edit")) { BakerHaptic.selection.fire(); edit(routine) }
                        .accessibilityIdentifier("training-edit-routine")
                }
            }
        }
    }
    private func row(_ movement: TrainingMovement, superset: String?) -> some View {
        let name = TrainingCatalog.displayName(movement.exercise)
        let prescription = trainingCompactPrescription(movement)
        let kinds = Dictionary(grouping: movement.sets.filter { $0.kind != .work }, by: \.kind)
            .sorted { TrainingSetKind.allCases.firstIndex(of: $0.key)! < TrainingSetKind.allCases.firstIndex(of: $1.key)! }
            .map { "\($0.value.count) " + trainingText($0.key.rawValue) }
        let rest = BakerLocalization().text("training.restValue", values: ["value": TrainingFormat.totalMinutesClock(movement.restSeconds)])
        return TrainingFramedRow {
            // The name, then what the prescription doesn't say: other set kinds and the rest ("1 Warm-up · Rest 2:30").
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(name).bakerType(BakerType.bodyMedium).fixedSize(horizontal: false, vertical: true)
                        .trainingZoomSource(movement.exercise.id, in: zoom)
                    if let superset { TrainingMeta(superset, ink: 3) }
                }
                TrainingMeta((kinds + [rest]).joined(separator: " · "), ink: 3).fixedSize(horizontal: false, vertical: true)
            }
            .modifier(TrainingSupersetRule(on: superset != nil))
        } trailing: {
            Text(prescription).bakerType(BakerType.bodyMedium).monospacedDigit()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(([name, prescription] + kinds + [rest] + (superset.map { [trainingS8("supersetLabel") + " " + $0] } ?? []))
            .joined(separator: ", "))
        .accessibilityAddTraits(.isButton)
    }
}

/// UIKit sends this after Finish's navigation transition completes, including a pop to root.
private struct FinishDisappearance: UIViewControllerRepresentable {
    let completed: () -> Void

    final class Observer: UIViewController {
        var completed: (() -> Void)?
        override func viewDidDisappear(_ animated: Bool) {
            super.viewDidDisappear(animated)
            completed?()
        }
    }

    func makeUIViewController(context: Context) -> Observer {
        let observer = Observer()
        observer.view.isUserInteractionEnabled = false
        observer.completed = completed
        return observer
    }

    func updateUIViewController(_ observer: Observer, context: Context) {
        observer.completed = completed
    }
}

/// Keeps a successful save pending until Finish has left, then Today raises its saved notice.
@MainActor @Observable final class WorkoutLanding {
    private(set) var finishedID: String?
    private(set) var settledID: String?
    private(set) var message = ""

    func prepare(id: String, model: TrainingModel, draft: TrainingFinishDraft) {
        guard let workout = model.state.workouts.first(where: { $0.id == id }) else { return }
        finishedID = id
        if draft.updateRoutine, let routine = model.state.routines.first(where: { $0.id == workout.routineID }) {
            message = trainingS8("updatedToast", ["name": routine.name])
        } else {
            message = trainingS8("savedToast", ["name": TrainingLogic.title(workout)])
        }
    }

    func didPop() { settledID = finishedID }

    func reset() { finishedID = nil; settledID = nil }
}
