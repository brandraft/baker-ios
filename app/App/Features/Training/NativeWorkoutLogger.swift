import BakerLedger
import SwiftUI

/// The live workout on one canvas: every exercise as a card with its sets in a grid, logged where they sit;
/// the rest docked under them while it runs; a native reorder mode; and the finish review.
struct NativeWorkoutLogger: View {
    let model: TrainingModel
    let router: BakerRouter
    @Bindable var draft: TrainingFinishDraft
    let discardLogger: () -> Void
    @State private var adding = false
    @State private var discard = false
    /// Discard was confirmed: the logger pops showing this copy of the workout while the diary drops it,
    /// so nothing under the moving screen changes.
    @State private var discarding: TrainingWorkout?
    @State private var replacing: WorkoutPick?
    @State private var timing = false
    @State private var reordering = false
    /// Reorder mode's list, written to the workout as it changes.
    @State private var order: [TrainingMovement] = []
    @State private var lastLoggedSet: String?
    /// The set that started the running rest; undoing another logged set leaves the rest running.
    @State private var restStartedBy: String?
    @State private var restDuration: TimeInterval = 0
    @State private var initialized = false
    @State private var landing: TrainingLanding?
    @State private var carriedFrom: [String: String] = [:]
    /// Typed but uncompleted set values, kept here so they survive a card being rebuilt.
    @State private var drafts: [String: TrainingSetDraft] = [:]
    /// The skip or removal the toast can undo. One toast at a time: the latest action owns it.
    @State private var skipToast: WorkoutSkipToast?
    @State private var toasts = BakerToastState()
    @FocusState private var editing: String?
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var scenePhase
    private var palette: BakerPalette { trainingPalette(scheme) }
    private static let nameField = "workout-name"

    var body: some View {
        Group {
            if let workout = model.state.active ?? discarding {
                // The bar hangs off one stable container, so iOS 26/27 never replays Finish's glass as the
                // canvas changes under it (design.md §10, note 14).
                ZStack { canvas(workout) }
                    .id("workout-canvas")
                    .navigationTitle("")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .principal) { title(workout) }
                        ToolbarItem(placement: .confirmationAction) { finishButton(workout) }
                    }
                    .sheet(isPresented: $timing) {
                        WorkoutTimeSheet(model: model, startedAt: workout.startedAt).trainingDevSheetType()
                    }
                    .modifier(WorkoutPickers(model: model, adding: $adding, replacing: $replacing,
                                             added: { id in landing = TrainingLanding(id: id, anchor: .top) },
                                             replaced: { made in
                                                 showSkip(WorkoutSkipToast(skip: made))
                                             }))
                    .confirmationDialog(trainingText("discardQuestion"), isPresented: $discard, titleVisibility: .visible) {
                        Button(trainingText("discard"), role: .destructive) {
                            BakerHaptic.warning.fire()
                            discarding = model.state.active
                            leave()
                        }
                    }
                    .task(id: workout.restEndsAt) { await watchRest(workout) }
                    .onChange(of: workout.restEndsAt) { _, end in if end == nil { restStartedBy = nil } }
                    .onChange(of: workout) { old, new in landed(old: old, new: new) }
                    // Undo restores the movements a skip left; any other change to them ends its toast.
                    .onChange(of: workout.movements) { _, movements in
                        if let toast = skipToast, movements != toast.skip.after { skipToast = nil; toasts.dismiss() }
                        if reordering, Set(movements.map(\.id)) != Set(order.map(\.id)) { order = movements }
                    }
                    .onChange(of: editing) { old, _ in if old == Self.nameField { renameSession() } }
                    .task { prepare(workout) }
            } else {
                Text(trainingText("noActive")).bakerType(BakerType.body).foregroundStyle(palette.ink2.color)
                    .frame(maxWidth: .infinity, maxHeight: .infinity).bakerPaperGround()
            }
        }
        .onDisappear {
            if discarding == nil { flushPendingEdits() }
            model.restSelection = nil
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active, discarding == nil { flushPendingEdits() }
            // Back in front: a rest that ended meanwhile (or under a clock change) is cleared, and its alert with it.
            if phase == .active { Task { await model.clearExpiredRest() } }
        }
    }

    // MARK: Canvas

    private func canvas(_ workout: TrainingWorkout) -> some View {
        Group {
            if reordering {
                TrainingReorderList(movements: $order)
                    .task(id: order) {
                        // Moves and links land in the workout once the list settles; a write in flight is waited for.
                        do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
                        await persistOrder()
                    }
            } else {
                cards(workout)
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) { strip(workout) }
        .safeAreaInset(edge: .bottom, spacing: 0) { dock(workout) }
        .bakerPaperGround()
    }

    private func cards(_ workout: TrainingWorkout) -> some View {
        let labels = trainingSupersetLabels(workout.movements)
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    TrainingFailure(model: model)
                    if workout.movements.isEmpty {
                        TrainingMeta(trainingText("oneExercise"), ink: 2).fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 4).padding(.top, 8)
                    }
                    ForEach(Array(workout.movements.enumerated()), id: \.element.id) { index, movement in
                        WorkoutExerciseCard(model: model, movement: movement, index: index, tag: labels[movement.id],
                                            drafts: $drafts, carriedFrom: carriedFrom, editing: $editing,
                                            actions: cardActions(movement, index: index))
                            .id(movement.id)
                    }
                    footer
                }
                .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 28)
            }
            .scrollDismissesKeyboard(.interactively)
            .bakerDismissKeyboardOnTap()
            // A focused cell's row rises above the keyboard.
            .onChange(of: editing) { _, field in
                guard let field, field != Self.nameField, let cut = field.lastIndex(of: "-") else { return }
                let row = String(field[..<cut])
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(BakerMotion.keyboardRise))
                    withAnimation(BakerMotion.resolved(BakerMotion.reveal, reduceMotion: reduceMotion)) {
                        proxy.scrollTo(row, anchor: .center)
                    }
                }
            }
            .onChange(of: landing) { _, landing in
                guard let landing else { return }
                withAnimation(BakerMotion.resolved(BakerMotion.reveal, reduceMotion: reduceMotion)) {
                    proxy.scrollTo(landing.id, anchor: landing.anchor)
                }
            }
        }
    }

    private var footer: some View {
        VStack(spacing: 10) {
            BakerActionButton(trainingText("addExercise"), role: .secondary, systemImage: "plus") {
                editing = nil
                adding = true
            }
            .accessibilityLabel(trainingText("addExercise"))
            .accessibilityIdentifier("training-workout-add-exercise")
            BakerActionButton(trainingText("discard"), role: .destructive) {
                editing = nil
                discard = true
            }
            .accessibilityIdentifier("training-discard-workout")
        }
        .padding(.top, 8)
    }

    /// The bar's centre: the workout's name, editable in place, over the elapsed clock that opens Workout time.
    private func title(_ workout: TrainingWorkout) -> some View {
        VStack(spacing: 0) {
            // An unnamed workout keeps an empty name; what it trains is the prompt, so the title follows the
            // movements until the user types one.
            TextField("", text: $draft.name, prompt: Text(TrainingLogic.title(workout)).foregroundStyle(palette.ink.color))
                .textFieldStyle(.plain)
                .multilineTextAlignment(.center)
                .bakerType(BakerType.head).lineLimit(1)
                .foregroundStyle(palette.ink.color)
                .focused($editing, equals: Self.nameField)
                .submitLabel(.done)
                .onSubmit { renameSession() }
                .accessibilityLabel(trainingText("workoutName"))
                .accessibilityValue(draft.name.isEmpty ? TrainingLogic.title(workout) : draft.name)
                .accessibilityIdentifier("training-workout-name")
            Button {
                BakerHaptic.selection.fire()
                editing = nil
                timing = true
            } label: {
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    let clock = TrainingFormat.clock(Int(model.currentDate.timeIntervalSince(workout.startedAt)))
                    HStack(spacing: 4) {
                        Text(clock).monospacedDigit()
                        Image(systemName: "pencil").font(.system(size: 10, weight: .regular)).foregroundStyle(palette.ink3.color)
                    }
                    .bakerType(BakerType.foot.italic())
                    .foregroundStyle(palette.ink2.color)
                    .frame(minHeight: 18)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(trainingText("canvas.clockSpoken", ["time": clock]))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(trainingText("canvas.clockHint"))
            .accessibilityIdentifier("training-workout-clock")
        }
        .frame(minWidth: 120, maxWidth: 210)
        .dynamicTypeSize(...DynamicTypeSize.large)
        .accessibilityShowsLargeContentViewer()
    }

    private func finishButton(_ workout: TrainingWorkout) -> some View {
        let enabled = workout.completedSets > 0 && !reordering
        return Button {
            BakerHaptic.light.fire()
            editing = nil
            openFinish()
        } label: {
            Text(trainingText("finish")).bakerType(BakerType.head).lineLimit(1).fixedSize()
                .foregroundStyle(enabled ? palette.ink.color : palette.ink3.color)
                .padding(.horizontal, 16)
                .frame(minHeight: 44)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityShowsLargeContentViewer()
        .accessibilityIdentifier("training-finish")
    }

    /// Under the bar: logged sets and volume, and Reorder (Done while reordering).
    private func strip(_ workout: TrainingWorkout) -> some View {
        let tally = TrainingCanvas.tally(workout, unit: model.weightUnit)
        let text = tally.volume > 0
            ? trainingText("canvas.tally", ["done": tally.done, "total": tally.total,
                                            "volume": TrainingFormat.grouped(tally.volume), "unit": model.weightUnit.symbol])
            : trainingText("canvas.tallySets", ["done": tally.done, "total": tally.total])
        return HStack(spacing: 8) {
            Text(text).bakerType(BakerType.metadataItalic).monospacedDigit()
                .foregroundStyle(palette.ink2.color)
                .lineLimit(typeSize.isAccessibilitySize ? 3 : 1).minimumScaleFactor(0.85)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("training-canvas-tally")
            Button { toggleReorder() } label: {
                HStack(spacing: 6) {
                    if !reordering { Image(systemName: "line.3.horizontal").font(.system(size: 13, weight: .regular)) }
                    Text(trainingText(reordering ? "done" : "canvas.reorder"))
                }
                .bakerType(BakerType.sub.weight(reordering ? 600 : 500)).lineLimit(1).fixedSize()
                .foregroundStyle(reordering ? palette.paper.color : palette.ink.color)
                .padding(.horizontal, 12).frame(minHeight: 32)
                .background(reordering ? palette.ink.color : Color.clear, in: Capsule())
                .overlay { Capsule().strokeBorder(reordering ? palette.ink.color : palette.ruleStrong.color, lineWidth: 1) }
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!reordering && workout.movements.count < 2)
            .opacity(!reordering && workout.movements.count < 2 ? 0.45 : 1)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .accessibilityLabel(trainingText(reordering ? "done" : "canvas.reorderSpoken"))
            .accessibilityIdentifier("training-reorder")
        }
        .padding(.leading, 20).padding(.trailing, 14)
        .background(palette.paper.color)
        .overlay(alignment: .bottom) { WorkoutRule() }
    }

    /// Keep rest controls out of the way while typing.
    private func dock(_ workout: TrainingWorkout) -> some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: 0)
            BakerToastHost(state: toasts).padding(.bottom, toasts.current == nil ? 0 : 8)
            if editing == nil, !reordering, let end = workout.restEndsAt, end > Date() {
                WorkoutRestBar(
                    workout: workout, end: end, duration: restDuration,
                    next: TrainingLogic.focus(workout).flatMap { f in workout.movements.first { $0.id == f.movementID } }?.exercise.name,
                    less: { Task { _ = await model.updateActive { $0.restEndsAt = TrainingRestClock.adjustedEnd(end, by: -15, now: Date()) } } },
                    more: {
                        let total = restDuration > 0 ? Int(restDuration) : TrainingRestClock.fallbackTotal(for: workout, now: Date())
                        let next = TrainingRestClock.extended(end, total: total, by: 15, now: Date())
                        Task { if await model.updateActive({ $0.restEndsAt = next.end }) { restDuration = Double(next.total) } }
                    },
                    skip: { Task { _ = await model.updateActive { $0.restEndsAt = nil } } })
                .transition(BakerMotion.resolvedTransition(.move(edge: .bottom).combined(with: .opacity), reduceMotion: reduceMotion))
            }
        }
        .animation(BakerMotion.resolved(BakerMotion.snap(duration: BakerMotion.push), reduceMotion: reduceMotion), value: workout.restEndsAt)
    }

    private func cardActions(_ m: TrainingMovement, index: Int) -> WorkoutCardActions {
        WorkoutCardActions(
            replace: { editing = nil; replacing = WorkoutPick(id: m.id) },
            link: { editSupersets { TrainingCanvas.linkingWithPrevious(m.id, in: $0) } },
            unlink: { editSupersets { TrainingCanvas.unlinking(m.id, in: $0) } },
            reorder: { if !reordering { toggleReorder() } },
            skipRemaining: { runSkip { TrainingSessionEdit.skippingRemaining(of: m.id, in: $0, selected: nil) } },
            remove: { runSkip { TrainingSessionEdit.removingMovement(m.id, in: $0, selected: nil) } },
            addSet: { addSet(to: m) },
            rest: { seconds in
                BakerHaptic.selection.fire()
                Task { _ = await model.updateActive { w in
                    if let i = w.movements.firstIndex(where: { $0.id == m.id }) { w.movements[i].restSeconds = seconds }
                } }
            },
            mode: { mode in
                BakerHaptic.selection.fire()
                Task { _ = await model.updateActive { w in
                    if let i = w.movements.firstIndex(where: { $0.id == m.id }) { w.movements[i].exercise.mode = mode }
                } }
            },
            undo: { undo($0, in: m) },
            skipSet: { id in runSkip { TrainingSessionEdit.skippingSet(id, in: $0, selected: nil) } })
    }

    // MARK: Reorder and supersets

    private func toggleReorder() {
        editing = nil
        BakerHaptic.selection.fire()
        if reordering {
            Task {
                await persistOrder()
                withAnimation(BakerMotion.resolved(BakerMotion.snap, reduceMotion: reduceMotion)) { reordering = false }
            }
        } else {
            order = model.state.active?.movements ?? []
            withAnimation(BakerMotion.resolved(BakerMotion.snap, reduceMotion: reduceMotion)) { reordering = true }
        }
    }

    /// Writes reorder mode's order and links to the workout, keeping every set as the workout has it now.
    private func persistOrder(_ snapshot: [TrainingMovement]? = nil) async {
        let target = snapshot ?? order
        let ids = target.map(\.id)
        let groups = Dictionary(uniqueKeysWithValues: target.map { ($0.id, $0.supersetID) })
        for attempt in 0..<6 {
            guard !Task.isCancelled else { return }
            for _ in 0..<20 where model.busy {
                guard !Task.isCancelled else { return }
                try? await Task.sleep(for: .milliseconds(50))
            }
            guard !Task.isCancelled, let active = model.state.active,
                  active.movements.map(\.id) != ids || active.movements.map(\.supersetID) != target.map(\.supersetID) else { return }
            let saved = await model.updateActive { w in
                var pending = Dictionary(uniqueKeysWithValues: w.movements.map { ($0.id, $0) })
                var list = ids.compactMap { pending.removeValue(forKey: $0) }
                list += w.movements.filter { pending[$0.id] != nil }
                for i in list.indices { if let group = groups[list[i].id] { list[i].supersetID = group } }
                w.movements = TrainingCanvas.normalizedSupersets(list)
            }
            if saved { return }
            if attempt < 5 { try? await Task.sleep(for: .milliseconds(100)) }
        }
    }

    private func editSupersets(_ edit: @escaping ([TrainingMovement]) -> [TrainingMovement]?) {
        BakerHaptic.selection.fire()
        Task { _ = await model.updateActive { w in if let edited = edit(w.movements) { w.movements = edited } } }
    }

    // MARK: Rest

    private func watchRest(_ workout: TrainingWorkout) async {
        guard let end = workout.restEndsAt else { return }
        guard end > Date() else { await model.clearExpiredRest(); return }
        do { try await Task.sleep(for: .seconds(max(0, end.timeIntervalSinceNow))) } catch { return }
        guard model.state.active?.id == workout.id, model.state.active?.restEndsAt == end else { return }
        // Decided as the watcher wakes: a wake that comes late (the app was suspended, so the system alert
        // already sounded) or in the background clears the rest without a second cue.
        let cue = TrainingLogic.restEndCue(end: end, now: Date(), active: UIApplication.shared.applicationState == .active)
        // The rest ran out with the app open: felt once, only here (the foreground hides the alert's banner).
        // `endRest` clears only this rest, so Skip, a changed rest or a second watcher gets no cue.
        if await model.endRest(end) {
            restDuration = 0
            if cue { BakerHaptic.success.fire() }
        }
    }

    // MARK: A set lands

    private func landed(old: TrainingWorkout, new: TrainingWorkout) {
        guard new.completedSets > old.completedSets else { return }
        let done = Set(old.movements.flatMap(\.sets).filter(\.completed).map(\.id))
        guard let landed = new.movements.flatMap(\.sets).first(where: { $0.completed && !done.contains($0.id) }) else { return }
        if let movement = new.movements.first(where: { $0.sets.contains { $0.id == landed.id } }),
           let before = old.movements.first(where: { $0.id == movement.id }) {
            TrainingLogic.recordCarry(from: landed.id, before: before, after: movement, in: &carriedFrom)
        }
        drafts.removeValue(forKey: landed.id)
        if let end = new.restEndsAt, end != old.restEndsAt {
            restDuration = max(1, end.timeIntervalSinceNow.rounded())
            restStartedBy = landed.id
        }
        skipToast = nil
        lastLoggedSet = landed.id
        let record = TrainingLogic.weightRecords(new, history: model.state.workouts).contains { $0.set.id == landed.id }
        if let movement = new.movements.first(where: { $0.sets.contains { $0.id == landed.id } }) {
            let value = movement.exercise.name + " · " + TrainingFormat.load(landed, mode: movement.exercise.mode, unit: model.weightUnit)
            toasts.post(record ? trainingText("canvas.record", ["value": value]) : value,
                        systemImage: record ? "trophy" : "checkmark", undoTitle: trainingText("undo"),
                        accessibilityIdentifier: "training-undo-toast", duration: .seconds(trainingToastLifetime())) {
                undo(landed, in: movement)
            }
        }
        // A record is felt apart from an ordinary set.
        (record ? BakerHaptic.success : BakerHaptic.selection).fire()
    }

    // MARK: Undo

    /// Undo, from the toast or a set's check: impact-light, fired here only. The set's numbers stay in its cells.
    /// Only undoing the set that started the running rest stops that rest.
    private func undo(_ s: TrainingSet, in m: TrainingMovement) {
        BakerHaptic.light.fire()
        let clearsRest = s.id == restStartedBy
        if clearsRest { restStartedBy = nil }
        if lastLoggedSet == s.id { lastLoggedSet = nil; toasts.dismiss() }
        drafts[s.id] = TrainingSetDraft(s, unit: model.weightUnit)
        Task {
            _ = await model.updateActive { w in
                if let mi = w.movements.firstIndex(where: { $0.id == m.id }),
                   let si = w.movements[mi].sets.firstIndex(where: { $0.id == s.id }) {
                    w.movements[mi].sets[si].completed = false
                    if clearsRest { w.restEndsAt = nil }
                }
            }
        }
    }

    // MARK: Add and skip

    /// A set copying the exercise's last, at the foot of its card without jumping the scroll view.
    private func addSet(to m: TrainingMovement) {
        BakerHaptic.light.fire()
        editing = nil
        Task {
            _ = await model.updateActive { w in
                guard let result = TrainingSessionEdit.addingSet(to: m.id, in: w) else { throw TrainingError.missingMovement }
                w = result.workout
            }
        }
    }

    /// Skips and removals change today only, and the toast offers Undo.
    private func runSkip(_ edit: @escaping (TrainingWorkout) -> (workout: TrainingWorkout, skip: TrainingSessionEdit.Skip)?) {
        editing = nil
        Task {
            var made: TrainingSessionEdit.Skip?
            guard await model.updateActive({ w in
                guard let result = edit(w) else { throw TrainingError.missingMovement }
                made = result.skip
                w = result.workout
            }), let made else { return }
            BakerHaptic.light.fire()
            if made.restingMovementID != nil, let end = model.state.active?.restEndsAt {
                restDuration = max(1, end.timeIntervalSinceNow.rounded())
            }
            showSkip(WorkoutSkipToast(skip: made))
        }
    }

    private func showSkip(_ toast: WorkoutSkipToast) {
        lastLoggedSet = nil
        skipToast = toast
        let glyph = toast.skip.replaced ? "arrow.left.arrow.right" : toast.skip.removedWhole ? "trash" : "forward.end"
        toasts.post(toast.text, systemImage: glyph, undoTitle: trainingText("undo"),
                    accessibilityIdentifier: "training-skip-toast", duration: .seconds(trainingToastLifetime())) {
            undoSkip(toast)
        }
    }

    private func undoSkip(_ toast: WorkoutSkipToast) {
        // A workout that moved on has nothing to put back; the movements watcher normally ends the toast first.
        guard let active = model.state.active, TrainingSessionEdit.undoing(toast.skip, in: active) != nil else {
            skipToast = nil
            return
        }
        BakerHaptic.light.fire()
        Task {
            guard await model.undoSkip(toast.skip) else {
                if skipToast?.id == toast.id { showSkip(toast) }
                return
            }
            if skipToast?.id == toast.id { skipToast = nil }
        }
    }

    // MARK: Finish and leave

    private func openFinish() {
        guard router.path.last == .training(.active), let workout = model.state.active else { return }
        let sameSession = draft.review?.id == workout.id
        let now = model.currentDate
        draft.review = workout
        draft.openedAt = max(now, workout.startedAt)
        if !sameSession {
            draft.startedAt = nil
            draft.endedAt = nil
            draft.baseStartedAt = workout.startedAt
        } else if draft.baseStartedAt != workout.startedAt {
            // The live Workout Time sheet moved the start; refresh Finish's start and drop an inverted end.
            draft.startedAt = nil
            draft.baseStartedAt = workout.startedAt
        }
        let effectiveStart = draft.startedAt ?? min(workout.startedAt, draft.openedAt ?? now)
        if let editedEnd = draft.endedAt, editedEnd < effectiveStart {
            draft.endedAt = nil
        }
        router.push(.training(.finish))
    }

    /// Keep the outgoing logger visible until the diary write succeeds.
    private func leave() {
        Task {
            if await model.discard() {
                discardLogger()
            } else {
                discarding = nil
            }
        }
    }

    private func renameSession() {
        let title = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            var restored: String?
            _ = await model.updateActive { w in
                if !title.isEmpty {
                    w.name = title
                } else if w.routineID == nil {
                    w.name = TrainingLogic.defaultName
                } else {
                    restored = w.name
                }
            }
            if let restored, draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { draft.name = restored }
        }
    }

    // MARK: Session copy and fixtures

    private func flushPendingEdits() {
        let shouldPersistOrder = reordering
        let snapshotOrder = order
        let canPersistCopy = initialized && model.state.active != nil
        let title = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let note = draft.note
        guard shouldPersistOrder || canPersistCopy else { return }
        Task {
            if shouldPersistOrder { await persistOrder(snapshotOrder) }
            if canPersistCopy {
                _ = await model.updateActive { w in
                    // A cleared name goes back to the placeholder, so a name typed and stored earlier doesn't stick.
                    if !title.isEmpty { w.name = title } else if w.routineID == nil { w.name = TrainingLogic.defaultName }
                    w.note = note
                }
            }
        }
    }

    private func prepare(_ workout: TrainingWorkout) {
        guard !initialized else { return }
        // An unnamed workout keeps an empty name and shows what it trains as the prompt; the stored
        // placeholder never becomes text.
        let stored = workout.name.trimmingCharacters(in: .whitespacesAndNewlines)
        draft.name = workout.routineID == nil && TrainingLogic.isPlaceholder(stored) ? "" : stored
        draft.note = workout.note
        draft.saveRoutine = false
        draft.updateRoutine = false
        draft.startedAt = nil
        draft.endedAt = nil
        draft.openedAt = nil
        draft.baseStartedAt = nil
        initialized = true
        guard DevRouteGate.isEnabled, let screen = DevLaunchArguments.parse(CommandLine.arguments)?.screenName else { return }
        let bench = workout.movements.first { TrainingComparison.showsBarLoading(for: $0.exercise) }
        switch screen {
        case "WorkoutProgress":
            if let m = workout.movements.first(where: { $0.exercise.id == "incline-dumbbell-press" }),
               let pending = m.sets.first(where: { !$0.completed }) {
                drafts[pending.id] = TrainingSetDraft(pending, unit: model.weightUnit)
                landing = TrainingLanding(id: m.id, anchor: .top)
            }
        case "WorkoutRest":
            restDuration = 120
        case "WorkoutLoad":
            if let bench, let index = bench.sets.firstIndex(where: { !$0.completed }) {
                var values = WorkoutSetLog(model: model, movement: bench, set: bench.sets[index], index: index).initialValues(nil)
                values.weight = "62.5"
                drafts[bench.sets[index].id] = values
            }
        case "WorkoutReorder":
            order = workout.movements
            reordering = true
        case "WorkoutTime": timing = true
        case "WorkoutKeyboard":
            if let first = workout.movements.first, let pending = first.sets.first(where: { !$0.completed }) {
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(700))
                    editing = pending.id + "-weight"
                }
            }
        case "ExerciseLibrary": adding = true
        default: break
        }
    }
}

/// A skip's or removal's toast: what it says and the snapshot its Undo writes back.
struct WorkoutSkipToast: Equatable {
    let id = UUID()
    let skip: TrainingSessionEdit.Skip

    /// "Set 3 skipped", "Fly skipped" when the exercise left, "Fly · 2 sets skipped" when logged sets stay,
    /// "Fly removed" for Remove exercise.
    var text: String {
        let l10n = BakerLocalization()
        if skip.replaced { return l10n.text("training.canvas.replaced", values: ["name": skip.exerciseName]) }
        if skip.removedWhole { return l10n.text("training.canvas.removed", values: ["name": skip.exerciseName]) }
        if skip.removedMovement != nil { return l10n.text("training.t1.skippedExercise", values: ["name": skip.exerciseName]) }
        if let number = skip.setNumber { return l10n.text("training.t1.skippedSet", values: ["number": number]) }
        return l10n.text(skip.skippedSets == 1 ? "training.t1.skippedOneSet" : "training.t1.skippedSets",
                         values: ["name": skip.exerciseName, "count": skip.skippedSets])
    }
}

/// A movement a sheet is about (Replace).
private struct WorkoutPick: Identifiable, Equatable {
    let id: String
}

/// Add exercise and Replace.
private struct WorkoutPickers: ViewModifier {
    let model: TrainingModel
    @Binding var adding: Bool
    @Binding var replacing: WorkoutPick?
    /// The first added exercise, once written, so the canvas can scroll to it.
    var added: (String) -> Void = { _ in }
    /// The replace snapshot, once written, so the toast can offer Undo.
    var replaced: (TrainingSessionEdit.Skip) -> Void = { _ in }
    /// Passed into each sheet, which doesn't inherit the root's dev text size override.
    @Environment(\.dynamicTypeSize) private var typeSize

    /// A movement's first set starts from its last load, or the bar, so the number, the cell and the log agree.
    private func seeded(_ exercise: TrainingExercise) -> TrainingSet {
        TrainingSeed.set(for: exercise, workouts: model.state.workouts, unit: model.weightUnit,
                         bar: TrainingPlateInventory.defaults(for: model.weightUnit).bar)
    }

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $adding) {
                NativeExercisePicker(model: model, toastOnAdd: false) { exercises in
                    let movements = exercises.map { TrainingMovement(exercise: $0, sets: [seeded($0)]) }
                    let saved = await model.updateActive { $0.movements.append(contentsOf: movements) }
                    if saved, let first = movements.first { added(first.id) }
                    return saved
                }
                .dynamicTypeSize(typeSize)
            }
            .sheet(item: $replacing) { pick in
                NativeExercisePicker(model: model, toastOnAdd: false) { exercises in
                    guard let e = exercises.first else { return false }
                    let seed = seeded(e)
                    var made: TrainingSessionEdit.Skip?
                    let saved = await model.updateActive { w in
                        guard let result = TrainingSessionEdit.replacingMovement(pick.id, with: e, seed: seed, in: w) else { return }
                        made = result.skip
                        w = result.workout
                    }
                    if saved, let made { replaced(made) }
                    return saved
                }
                .dynamicTypeSize(typeSize)
            }
    }
}

/// The logger and the pushed review edit the same session fields, including after Back.
@Observable final class TrainingFinishDraft {
    var review: TrainingWorkout?
    var name = ""
    var note = ""
    var saveRoutine = false
    var updateRoutine = false
    /// Non-nil only once edited on Finish; nil follows the workout's live start / latest Finish open.
    var startedAt: Date?
    var endedAt: Date?
    /// Timestamp of the latest Finish open, anchoring unedited `endedAt` and the Duration cap.
    var openedAt: Date?
    /// Tracks the workout's live `startedAt` when Finish opened, so live time-sheet edits refresh `startedAt`.
    var baseStartedAt: Date?
}

struct NativeWorkoutFinish: View {
    let model: TrainingModel
    @Bindable var draft: TrainingFinishDraft
    let onSaved: (String) -> Void
    @State private var saving = false

    var body: some View {
        if let workout = draft.review {
            let latest = max(draft.openedAt ?? model.currentDate, workout.startedAt)
            let start = Binding<Date>(
                get: { draft.startedAt ?? min(workout.startedAt, latest) },
                set: { draft.startedAt = $0 }
            )
            let end = Binding<Date>(
                get: { max(draft.endedAt ?? latest, start.wrappedValue) },
                set: { draft.endedAt = $0 }
            )
            WorkoutFinishPage(model: model, workout: workout, name: $draft.name, note: $draft.note,
                              saveRoutine: $draft.saveRoutine, updateRoutine: $draft.updateRoutine,
                              startedAt: start, endedAt: end, latest: latest, saving: saving) { start, end in
                guard !saving else { return }
                saving = true
                Task {
                    if await model.finish(workoutID: workout.id, name: draft.name, note: draft.note, startedAt: start,
                                          endedAt: end, saveRoutine: draft.saveRoutine, updateRoutine: draft.updateRoutine) {
                        BakerHaptic.success.fire()
                        onSaved(workout.id)
                    } else {
                        saving = false
                    }
                }
            }
            .disabled(saving)
        }
    }
}

struct WorkoutHairline: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Rectangle().fill((scheme == .dark ? BakerColors.dark : BakerColors.light).hairline.color).frame(height: 0.5)
            .accessibilityHidden(true)
    }
}

private extension View {
    func workoutDock<Dock: View>(@ViewBuilder _ dock: () -> Dock) -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) {
            dock().trainingMargins().padding(.vertical, 6)
                .background(BakerSemanticColor.groupedPage.color)
        }
    }
}

/// The text a set row shows before the set is completed.
struct TrainingSetDraft: Equatable {
    var weight: String
    var reps: String
    var seconds: String
    var kind: TrainingSetKind
}

extension TrainingSetDraft {
    init(_ s: TrainingSet, unit: TrainingWeightUnit) {
        self.init(
            weight: TrainingFormat.number(unit.displayed(s.weightKg)), reps: String(s.reps), seconds: String(s.seconds),
            kind: s.kind)
    }
}

// MARK: - Logging a set

/// What a set row and the focused set share: last time, validation, completing and quick logging.
@MainActor struct WorkoutSetLog {
    let model: TrainingModel
    let movement: TrainingMovement
    let set: TrainingSet
    let index: Int
    var draftedSetIDs: Set<String> = []
    var carriedFrom: [String: String] = [:]
    var correctionDraft: Binding<TrainingSetDraft?>?
    var submitting: ((String?) -> Void)?
    var mode: TrainingMode { movement.exercise.mode }
    var loaded: Bool { mode == .weighted || mode == .assisted }

    /// The same position in the last session of this routine.
    var comparison: TrainingSet? {
        guard let workout = model.state.active else { return nil }
        let last = TrainingComparison.sets(for: movement, in: TrainingComparison.previous(to: workout, in: model.state.workouts), workout: workout)
        return last.indices.contains(index) ? last[index] : nil
    }
    /// Last time, falling back to the latest session with this movement, so open sessions keep the shortcut.
    var previous: TrainingSet? {
        comparison ?? TrainingLogic.previousSet(for: movement.exercise.id, index: index,
            workouts: model.state.workouts.filter { $0.endedAt.map { $0 <= (model.state.active?.startedAt ?? .distantFuture) } ?? false }, mode: mode)
    }
    var suggestion: TrainingSet {
        let old = model.state.active.flatMap { TrainingComparison.previous(to: $0, in: model.state.workouts) }
        return TrainingComparison.suggestion(for: index, movement: movement, previous: TrainingComparison.sets(for: movement, in: old, workout: model.state.active))
    }
    func initialValues(_ draft: TrainingSetDraft?) -> TrainingSetDraft {
        if let draft { return draft }
        var values = TrainingSetDraft(set.completed ? set : suggestion, unit: model.weightUnit)
        values.kind = set.kind
        return values
    }
    func resolvedSet(_ draft: TrainingSetDraft?) -> TrainingSet {
        let values = initialValues(draft)
        var row = set
        row.weightKg = weightKg(values.weight) ?? 0
        row.reps = Int(values.reps) ?? 0
        row.seconds = Int(values.seconds) ?? 0
        row.kind = values.kind
        return row
    }
    func weightKg(_ text: String) -> Double? {
        BakerDecimalParser.parse(text).map { model.weightUnit.kilograms($0) }
    }
    func valid(_ d: TrainingSetDraft) -> Bool {
        mode == .timed
            ? (Int(d.seconds) ?? 0) > 0
            : (Int(d.reps) ?? 0) > 0 && (mode == .bodyweight || (weightKg(d.weight).map { $0.isFinite && $0 >= 0 } ?? false))
    }

    func commit(_ d: TrainingSetDraft, seconds override: Int? = nil) async -> Bool {
        let held = set.timerStartedAt.map { max(1, Int(Double(set.timerElapsedSeconds ?? 0) + Date().timeIntervalSince($0))) }
        if !set.completed { submitting?(set.id) }
        let success = await model.updateActive { w in
            guard let mi = w.movements.firstIndex(where: { $0.id == movement.id }),
                  let si = w.movements[mi].sets.firstIndex(where: { $0.id == set.id }) else { throw TrainingError.missingMovement }
            let oldEnd = w.restEndsAt
            let wasDone = w.movements[mi].sets[si].completed
            w.movements[mi].sets[si].kind = d.kind
            w = try TrainingLogic.completing(w, movementID: movement.id, setID: set.id,
                weightKg: weightKg(d.weight) ?? 0, reps: Int(d.reps) ?? 0, seconds: override ?? held ?? Int(d.seconds) ?? 0,
                draftedSetIDs: draftedSetIDs, carriedFrom: carriedFrom)
            if wasDone { w.restEndsAt = oldEnd }
        }
        // A new completion is felt in the logger's `landed`; an edit to a done set is felt here, and only here.
        if !success { submitting?(nil) }
        if success && set.completed {
            if correctionDraft?.wrappedValue == d { correctionDraft?.wrappedValue = nil }
            BakerHaptic.selection.fire()
        }
        return success
    }

    func nudgedWeight(_ values: TrainingSetDraft) -> Double? {
        guard let kg = weightKg(values.weight) else { return nil }
        return TrainingLogic.nudged(model.weightUnit.displayed(kg), exercise: movement.exercise, unit: model.weightUnit)
    }

    func quickLog(_ values: TrainingSetDraft, weight: Bool = false, repetition: Bool = false) {
        var edited = values
        if weight {
            guard let load = nudgedWeight(values) else { return }
            edited.weight = TrainingFormat.number(load)
        }
        if repetition {
            if mode == .timed { edited.seconds = String((Int(values.seconds) ?? 0) + 5) }
            else { edited.reps = String((Int(values.reps) ?? 0) + 1) }
        }
        Task { _ = await commit(edited) }
    }

    /// Starts, stops or resets the hold timer; stopping keeps what was held as the set's seconds.
    func timer(reset: Bool = false) async -> Int? {
        let now = Date()
        let recorded = Int(Double(set.timerElapsedSeconds ?? 0) + (set.timerStartedAt.map { now.timeIntervalSince($0) } ?? 0))
        let running = set.timerStartedAt != nil
        let ok = await model.updateActive { w in
            guard let mi = w.movements.firstIndex(where: { $0.id == movement.id }),
                  let si = w.movements[mi].sets.firstIndex(where: { $0.id == set.id }) else { return }
            if reset {
                w.movements[mi].sets[si].timerStartedAt = nil
                w.movements[mi].sets[si].timerElapsedSeconds = nil
            } else {
                w.movements[mi].sets[si].timerStartedAt = running ? nil : now
                w.movements[mi].sets[si].timerElapsedSeconds = recorded
                if running { w.movements[mi].sets[si].seconds = max(1, recorded) }
            }
        }
        return ok && running && !reset ? max(1, recorded) : nil
    }
}

/// The rule for every set number: focus empties a value the user hasn't typed (or a zero) and shows it as
/// the prompt, so typing replaces it; leaving the field empty puts it back (`TrainingFieldEntry`).
struct WorkoutFieldEntries {
    private static let fields = ["weight", "reps", "seconds"]
    private var held: [String: String] = [:]
    private var typed: Set<String> = []

    func prompt(_ id: String) -> String? { held[id] }
    func shown(_ id: String, _ text: String) -> String { TrainingFieldEntry(text: text, held: held[id]).shown }
    func values(weight: String, reps: String, seconds: String, kind: TrainingSetKind) -> TrainingSetDraft {
        TrainingSetDraft(weight: shown("weight", weight), reps: shown("reps", reps), seconds: shown("seconds", seconds), kind: kind)
    }
    mutating func typing(_ id: String) { typed.insert(id) }

    /// Focus left `old`: an empty field gets its value back. Returns true when the user had typed into it.
    mutating func leave(_ old: String?, setID: String, text: (String) -> Binding<String>) -> Bool {
        var left = false
        for id in Self.fields where old == setID + "-" + id {
            text(id).wrappedValue = TrainingFieldEntry(text: text(id).wrappedValue, held: held[id]).ended
            held[id] = nil
            left = typed.contains(id)
        }
        return left
    }

    /// Focus reached `new`. Call it a run-loop turn after the focus change: the text field writes its own
    /// text back while it becomes first responder, which would undo an empty set in the same pass.
    mutating func enter(_ new: String?, setID: String, text: (String) -> Binding<String>) {
        for id in Self.fields where new == setID + "-" + id {
            let entry = TrainingFieldEntry.focused(text(id).wrappedValue, typed: typed.contains(id))
            text(id).wrappedValue = entry.text
            held[id] = entry.held
        }
    }
}

// MARK: - Finish

/// The review the logger hands to Finish: lifted volume against last time, the three stats, records,
/// the climb per exercise, name and note, the routine choice, and one save that says what it does.
struct WorkoutFinishPage: View {
    let model: TrainingModel
    let workout: TrainingWorkout
    @Binding var name: String
    @Binding var note: String
    @Binding var saveRoutine: Bool
    @Binding var updateRoutine: Bool
    let saving: Bool
    @State private var durationText: String?
    @State private var durationAnchor: Date?
    private var validDuration: Bool {
        guard let durationText else { return true }
        return Int(durationText).map { (1...TrainingCanvas.maximumMinutes).contains($0) } ?? false
    }

    /// The start and end the save writes. Stored in `TrainingFinishDraft` so Back preserves them.
    @Binding var startedAt: Date
    @Binding var endedAt: Date
    /// When Finish opened: the end can't pass it.
    let latest: Date
    let save: (Date, Date) -> Void
    private enum FinishField { case name, note }
    @FocusState private var focusedField: FinishField?
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    private var palette: BakerPalette { scheme == .dark ? BakerColors.dark : BakerColors.light }

    init(model: TrainingModel, workout: TrainingWorkout, name: Binding<String>, note: Binding<String>,
         saveRoutine: Binding<Bool>, updateRoutine: Binding<Bool>,
         startedAt: Binding<Date>, endedAt: Binding<Date>, latest: Date,
         saving: Bool, save: @escaping (Date, Date) -> Void) {
        self.model = model
        self.workout = workout
        _name = name
        _note = note
        _saveRoutine = saveRoutine
        _updateRoutine = updateRoutine
        _startedAt = startedAt
        _endedAt = endedAt
        self.latest = latest
        self.saving = saving
        self.save = save
    }

    /// The workout with the start as edited here, so the hero's minutes follow the rows.
    private var timed: TrainingWorkout {
        var edited = workout
        edited.startedAt = startedAt
        return edited
    }

    var body: some View {
        let summary = TrainingFinishSummary(workout: timed, history: model.state.workouts, unit: model.weightUnit, now: endedAt)
        let proofBottom = DevRouteGate.isEnabled && DevAccessibilityOptions.parse(CommandLine.arguments).scrollAnchor == .bottom
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    TrainingFailure(model: model)
                    VStack(spacing: 0) {
                        hero(summary).padding(16)
                        WorkoutHairline()
                        stats(summary)
                    }
                    .bakerGroupCard().trainingMargins().padding(.top, 14)
                    if !summary.records.isEmpty {
                        section(trainingText("records"))
                        records(summary).trainingMargins()
                    }
                    if TrainingComparison.previous(to: timed, in: model.state.workouts) != nil {
                        section(trainingText("againstLastTime"))
                        TrainingReviewClimb(workout: timed, history: model.state.workouts, unit: model.weightUnit)
                            .trainingMargins()
                    }
                    fields.trainingMargins().padding(.top, 20)
                    timeRows.trainingMargins().padding(.top, 16)
                    routine.trainingMargins().padding(.top, 16)
                    if proofBottom { Color.clear.frame(height: 1).id("finish-proof-bottom") }
                }
                .foregroundStyle(palette.ink.color)
                .padding(.bottom, 24)
            }
            .task {
                // The screenshot proof's --scroll-anchor=bottom: show the start, duration and routine rows under the climb.
                guard proofBottom else { return }
                try? await Task.sleep(for: .milliseconds(400))
                proxy.scrollTo("finish-proof-bottom", anchor: .bottom)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .scrollBounceBehavior(.always)
        .bakerDismissKeyboardOnTap()
        .bakerPaperGround()
        .navigationTitle(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? TrainingLogic.title(workout) : name)
        .navigationBarTitleDisplayMode(.inline)
        // No set-done toast here: the routine choice and Save are the controls used next (audit P2-2).
        .workoutDock { dock }
    }

    private func hero(_ summary: TrainingFinishSummary) -> some View {
        VStack(spacing: 4) {
            // Word spacing, not stack spacing: "3 Dec · 42 min". The minutes stay their own text for the fixture-clock test.
            HStack(spacing: 0) {
                Text(TrainingFormat.dayMonth(startedAt) + " · ")
                Text(String(summary.minutes))
                    .accessibilityIdentifier("training-summary-duration")
                Text(" " + trainingText("minutesShort"))
            }.bakerType(BakerType.metadataItalic)
            Text(TrainingFormat.grouped(summary.volume)).bakerType(BakerType.hero)
                .lineLimit(1).minimumScaleFactor(0.45)
                .accessibilityLabel(summary.spoken)
            let lifted = BakerLocalization().text("training.loaded", values: ["unit": model.weightUnit.symbol])
            Text(summary.baseline.map { lifted + " · " + BakerLocalization().text("training.priorLoad", values: [
                "value": TrainingFormat.grouped($0), "unit": model.weightUnit.symbol
            ]) } ?? lifted).bakerType(BakerType.metadataItalic)
        }
        .multilineTextAlignment(.center).monospacedDigit()
        .foregroundStyle(palette.ink.color)
        .frame(maxWidth: .infinity)
    }

    private func stats(_ s: TrainingFinishSummary) -> some View {
        VStack(spacing: 0) {
            LabeledContent(trainingText("setsTitle")) {
                Text(String(s.sets)).bakerType(BakerType.title3).accessibilityIdentifier("training-summary-completedSets")
            }
            .padding(.vertical, 10).frame(minHeight: 48)
            WorkoutHairline()
            LabeledContent(trainingText("movementsTitle")) {
                Text(String(workout.movements.filter { $0.sets.contains(where: \.completed) }.count)).bakerType(BakerType.title3)
            }
            .padding(.vertical, 10).frame(minHeight: 48)
        }.bakerType(BakerType.bodyMedium).monospacedDigit()
            .foregroundStyle(palette.ink.color)
            .padding(.horizontal, 16)
    }

    private func section(_ title: String) -> some View {
        Text(title).bakerType(BakerType.title3)
            .accessibilityAddTraits(.isHeader)
            .trainingMargins().padding(.top, 30).padding(.bottom, 12)
    }

    private func records(_ s: TrainingFinishSummary) -> some View {
        let columns = typeSize.isAccessibilitySize ? 1 : 2
        return Grid(horizontalSpacing: 12, verticalSpacing: 12) {
            ForEach(Array(stride(from: 0, to: s.records.count, by: columns)), id: \.self) { start in
                GridRow {
                    ForEach(start..<min(start + columns, s.records.count), id: \.self) { i in
                        recordCard(s.records[i])
                    }
                    if start + columns > s.records.count, columns == 2 { Color.clear.gridCellUnsizedAxes([.horizontal, .vertical]) }
                }
            }
        }
    }

    private func recordCard(_ r: TrainingFinishSummary.Record) -> some View {
        let movement = workout.movements.first { $0.id == r.movementID }
        return VStack(alignment: .leading, spacing: 0) {
            Text(movement?.exercise.name ?? "").bakerType(BakerType.head)
                .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 8).padding(.top, 10)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(r.load).bakerType(BakerType.title3).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                HStack(spacing: 1) {
                    Image(systemName: "arrow.up").bakerType(BakerType.foot.glyph(10, weight: 700))
                    Text(r.gain)
                }
                .bakerType(BakerType.foot.weight(600)).foregroundStyle(palette.ink.color).lineLimit(1)
            }
            .padding(.horizontal, 8).padding(.top, 4)
            Spacer(minLength: 0)
        }
        .padding(.top, 6).padding(.horizontal, 6).padding(.bottom, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .bakerGroupCard()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(r.spoken)
    }

    private var fields: some View {
        VStack(spacing: 10) {
            TextField(trainingText("workoutName"), text: $name, prompt: Text(TrainingLogic.title(workout)).foregroundStyle(palette.ink3.color))
                .textFieldStyle(.plain)
                .focused($focusedField, equals: .name)
                .bakerType(BakerType.bodyMedium)
                .bakerInputWell(focused: focusedField == .name)
                .accessibilityLabel(trainingText("workoutName"))
            TextField(trainingText("note"), text: $note, prompt: Text(trainingText("note")).foregroundStyle(palette.ink3.color), axis: .vertical).lineLimit(1...4)
                .textFieldStyle(.plain)
                .focused($focusedField, equals: .note)
                .bakerType(BakerType.body)
                .bakerInputWell(focused: focusedField == .note)
                .accessibilityLabel(trainingText("note"))
        }
        .padding(14)
        .bakerGroupCard()
    }

    /// Started at and Duration: a start set late (the timer began after the warm-up) or a workout finished long
    /// after its last set is put right before it saves. Started at keeps the end; Duration keeps the start.
    private var timeRows: some View {
        let upper = max(endedAt, startedAt)
        let minutes = TrainingCanvas.elapsedMinutes(from: startedAt, to: upper)
        let floor = min(latest.addingTimeInterval(-Double(TrainingCanvas.maximumMinutes) * 60), startedAt, upper)
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        return VStack(spacing: 0) {
            layout {
                Text(trainingText("canvas.startedAt")).bakerType(BakerType.body)
                if !typeSize.isAccessibilitySize { Spacer(minLength: 8) }
                DatePicker(trainingText("canvas.startedAt"),
                           selection: Binding(get: { startedAt }, set: { date in
                               durationText = nil
                               durationAnchor = nil
                               startedAt = TrainingCanvas.clampedStart(date, endingAt: upper)
                           }),
                           in: floor...upper, displayedComponents: [.date, .hourAndMinute])
                    .labelsHidden()
                    .accessibilityIdentifier("training-finish-started")
            }
            .padding(.horizontal, 16).padding(.vertical, 6).frame(minHeight: 52)
            WorkoutHairline().padding(.leading, 16)
            BakerNumberField(trainingText("duration"), text: Binding(
                get: { durationText ?? String(minutes) }, set: editDuration),
                unit: trainingText("minutesShort"), keyboardType: .numberPad,
                accessibilityIdentifier: "training-finish-duration-minutes")
        }
        .foregroundStyle(palette.ink.color)
        .tint(palette.ink.color)
        .bakerGroupCard()
    }

    private func editDuration(_ text: String) {
        let anchor = durationAnchor ?? startedAt
        durationAnchor = anchor
        durationText = text
        guard let minutes = Int(text), (1...TrainingCanvas.maximumMinutes).contains(minutes) else { return }
        let span = TrainingCanvas.span(start: anchor, minutes: minutes, latest: latest)
        startedAt = span.start
        endedAt = span.end
    }

    /// The routine this workout came from, while it still exists.
    private var original: TrainingRoutine? {
        workout.routineID.flatMap { id in model.state.routines.first { $0.id == id } }
    }

    private var routine: some View {
        // A routine's workout keeps, copies or updates it; one without a routine (or whose routine was deleted
        // meanwhile) is saved alone or as a routine. Update says what it would change.
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(TrainingFinishChoice.choices(routineID: workout.routineID, routineExists: original != nil).enumerated()),
                    id: \.element) { i, choice in
                if i > 0 { WorkoutHairline().padding(.leading, 52) }
                option(BakerLocalization().text(choice.key), caption: choice == .update ? changeCaption : nil,
                       selected: chosen == choice) {
                    saveRoutine = choice == .saveNew
                    updateRoutine = choice == .update
                }
                .accessibilityIdentifier("training-finish-" + choice.rawValue)
            }
        }
        .bakerGroupCard()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(trainingText("routineChanges"))
        .onAppear { if original == nil { updateRoutine = false } }
    }

    /// What Update writes (today's saved sets as a routine) against the routine as it is.
    /// Exercises match by id and occurrence; only changed sets are named, two at most, then "and N more" (T1).
    private var changeCaption: String? {
        guard let original, let saved = try? TrainingLogic.finished(timed, at: max(endedAt, startedAt)) else { return nil }
        return TrainingRoutineChanges(routine: original, after: TrainingLogic.routine(from: saved, name: original.name)).caption()
    }

    private var chosen: TrainingFinishChoice {
        updateRoutine && original != nil ? .update : saveRoutine ? .saveNew : original == nil ? .justThis : .keep
    }

    private func option(_ title: String, caption: String? = nil, selected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            BakerHaptic.selection.fire()
            action()
        } label: {
            HStack(spacing: 14) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle").bakerType(BakerType.body.glyph(22, weight: 400))
                    .foregroundStyle(selected ? palette.ink.color : palette.ink3.color)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).bakerType(BakerType.body).multilineTextAlignment(.leading)
                    if let caption {
                        Text(caption).bakerType(BakerType.foot).foregroundStyle(palette.ink2.color)
                            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("training-finish-changes")
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16).padding(.vertical, 12).frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var dock: some View {
        VStack(spacing: 10) {
            // From `chosen`, so the label can't disagree with the ticked option before onAppear settles the flags.
            let title = chosen == .update ? trainingText("saveUpdateRoutine")
                : chosen == .saveNew ? trainingText("saveNewRoutine") : trainingText("save")
            BakerActionButton(title, loading: saving, disabled: !validDuration || (workout.routineID != nil && name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)) {
                save(startedAt, endedAt)
            }
            .accessibilityIdentifier("training-save-workout")
        }
    }
}
