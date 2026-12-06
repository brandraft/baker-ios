import BakerLedger
import SwiftUI
import UIKit

// MARK: - Reorder

/// Reorder mode: the exercises as a native list with its drag handles, and a Superset toggle per row that
/// links an exercise with the one above it. Moves and links write straight to `movements`.
struct TrainingReorderList: View {
    @Binding var movements: [TrainingMovement]
    var supersets = true
    /// Shows a bar with the hint and Done over the list; the canvas has its own Done in the strip.
    var done: (() -> Void)?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let p = trainingPalette(scheme)
        let labels = supersets ? trainingSupersetLabels(movements) : [:]
        // A plain list drawn as one framed group (11 pt corners, 1 pt rule), so the native handles and drag
        // live inside the Framed Elements card rather than the system's inset group.
        List {
            ForEach(Array(movements.enumerated()), id: \.element.id) { index, movement in
                row(movement, index: index, tag: labels[movement.id], p)
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 10))
                    .listRowBackground(TrainingReorderRowGround(first: index == 0, last: index == movements.count - 1,
                                                                linked: labels[movement.id] != nil))
                    .listRowSeparator(.hidden)
            }
            .onMove { source, destination in
                BakerHaptic.selection.fire()
                movements = TrainingCanvas.moving(movements, from: source, to: destination)
            }
            .deleteDisabled(true)
            if done == nil {
                TrainingMeta(trainingText("canvas.reorderHint"), ink: 3)
                    .listRowInsets(EdgeInsets(top: 10, leading: 4, bottom: 10, trailing: 4))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .moveDisabled(true)
            }
        }
        .listStyle(.plain)
        .contentMargins(.horizontal, 16, for: .scrollContent)
        .contentMargins(.top, 12, for: .scrollContent)
        .scrollContentBackground(.hidden)
        .environment(\.editMode, .constant(.active))
        .safeAreaInset(edge: .top, spacing: 0) {
            if let done {
                HStack(spacing: 8) {
                    TrainingMeta(trainingText("canvas.reorderHint"), ink: 3)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Button(action: done) {
                        Text(trainingText("done")).bakerType(BakerType.sub.weight(600))
                            .foregroundStyle(p.paper.color)
                            .padding(.horizontal, 16).frame(minHeight: 34)
                            .background(p.ink.color, in: Capsule())
                            .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("training-reorder-done")
                }
                .trainingMargins().padding(.vertical, 4)
                .background(p.paper.color)
            }
        }
        .accessibilityIdentifier("training-reorder-list")
    }

    private func row(_ movement: TrainingMovement, index: Int, tag: String?, _ p: BakerPalette) -> some View {
        let name = TrainingCatalog.displayName(movement.exercise)
        let linked = index > 0 && movement.supersetID != nil && movement.supersetID == movements[index - 1].supersetID
        let layout = type.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 10))
        return layout {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(movement.exercise.name).bakerType(BakerType.bodyMedium).fixedSize(horizontal: false, vertical: true)
                    if let tag { WorkoutSupersetTag(text: tag) }
                }
                TrainingMeta(TrainingFormat.sets(movement.sets.count) + " · "
                             + trainingText("restValue", ["value": TrainingFormat.clock(movement.restSeconds)]), ink: 3)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            if supersets && index > 0 {
                Button {
                    BakerHaptic.selection.fire()
                    let edited = linked ? TrainingCanvas.unlinkingFromPrevious(movement.id, in: movements)
                                        : TrainingCanvas.linkingWithPrevious(movement.id, in: movements)
                    if let edited { movements = edited }
                } label: {
                    Text(trainingText(linked ? "canvas.linked" : "canvas.superset"))
                        .bakerType(linked ? BakerType.foot.weight(500) : BakerType.foot.italic())
                        .foregroundStyle(linked ? p.paper.color : p.ink2.color)
                        .padding(.horizontal, 10).frame(minHeight: 28)
                        .background(linked ? p.ink.color : Color.clear, in: Capsule())
                        .overlay { Capsule().strokeBorder(linked ? p.ink.color : p.ruleStrong.color, lineWidth: 1) }
                        .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(trainingText("canvas.linkSpoken", ["name": name]))
                .accessibilityValue(linked ? trainingText("canvas.linked") : "")
                .accessibilityAddTraits(linked ? .isSelected : [])
                .accessibilityIdentifier("training-reorder-superset-\(index)")
            }
        }
        .foregroundStyle(p.ink.color)
    }
}

/// One reorder row's piece of the framed group: the card ground, the outline's share (top corners on the
/// first row, bottom corners on the last), the inset rule under every row but the last, and a superset's
/// 2 pt ink bar.
private struct TrainingReorderRowGround: View {
    let first: Bool
    let last: Bool
    let linked: Bool
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let p = trainingPalette(scheme)
        let shape = UnevenRoundedRectangle(topLeadingRadius: first ? 16 : 0, bottomLeadingRadius: last ? 16 : 0,
                                           bottomTrailingRadius: last ? 16 : 0, topTrailingRadius: first ? 16 : 0)
        ZStack(alignment: .leading) {
            p.surfaceCard.color
            if linked { Rectangle().fill(p.ink.color).frame(width: 2) }
        }
        .clipShape(shape)
        .overlay { TrainingReorderOutline(first: first, last: last).stroke(p.rule.color, lineWidth: 0.5) }
        .overlay(alignment: .bottom) {
            if !last { Rectangle().fill(p.rule.color).frame(height: 0.5).padding(.horizontal, 15) }
        }
    }
}

/// The group's outline, cut per row: both sides always, the top edge and corners on the first row, the bottom
/// edge and corners on the last.
private struct TrainingReorderOutline: Shape {
    let first: Bool
    let last: Bool
    var radius: CGFloat = 16
    func path(in bounds: CGRect) -> Path {
        let left = bounds.minX + 0.5
        let right = bounds.maxX - 0.5
        let top = first ? bounds.minY + 0.5 : bounds.minY
        let bottom = last ? bounds.maxY - 0.5 : bounds.maxY
        let midX = bounds.midX
        var path = Path()
        // Leading side, from the bottom up, through the top corners when first, then down the trailing side.
        if last {
            path.move(to: CGPoint(x: midX, y: bottom))
            path.addArc(tangent1End: CGPoint(x: left, y: bottom), tangent2End: CGPoint(x: left, y: top), radius: radius)
        } else {
            path.move(to: CGPoint(x: left, y: bottom))
        }
        if first {
            path.addArc(tangent1End: CGPoint(x: left, y: top), tangent2End: CGPoint(x: right, y: top), radius: radius)
            path.addArc(tangent1End: CGPoint(x: right, y: top), tangent2End: CGPoint(x: right, y: bottom), radius: radius)
        } else {
            path.addLine(to: CGPoint(x: left, y: top))
            path.move(to: CGPoint(x: right, y: top))
        }
        if last {
            path.addArc(tangent1End: CGPoint(x: right, y: bottom), tangent2End: CGPoint(x: left, y: bottom), radius: radius)
            path.addLine(to: CGPoint(x: midX, y: bottom))
        } else {
            path.addLine(to: CGPoint(x: right, y: bottom))
        }
        return path
    }
}

/// "A1": a superset member's place, italic in a hairline frame.
struct WorkoutSupersetTag: View {
    let text: String
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let p = trainingPalette(scheme)
        Text(text).bakerType(BakerType.cap.italic().weight(400)).fixedSize()
            .foregroundStyle(p.ink.color)
            .padding(.horizontal, 4).padding(.vertical, 1)
            .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(p.ruleStrong.color, lineWidth: 1) }
    }
}

// MARK: - Exercise card

/// What an exercise card asks of the canvas, which owns the session.
struct WorkoutCardActions {
    let replace: () -> Void
    let link: () -> Void
    let unlink: () -> Void
    let reorder: () -> Void
    let skipRemaining: () -> Void
    let remove: () -> Void
    let addSet: () -> Void
    let rest: (Int) -> Void
    let mode: (TrainingMode) -> Void
    let undo: (TrainingSet) -> Void
    let skipSet: (String) -> Void
}

/// One exercise on the canvas: name, kit and rest, its actions, and every set in a five-column grid
/// (Set · Prior · load · reps · ✓), with Add set at the foot.
struct WorkoutExerciseCard: View {
    let model: TrainingModel
    let movement: TrainingMovement
    let index: Int
    /// "A1" while the exercise is in a superset.
    let tag: String?
    @Binding var drafts: [String: TrainingSetDraft]
    let carriedFrom: [String: String]
    var editing: FocusState<String?>.Binding
    let actions: WorkoutCardActions
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let p = trainingPalette(scheme)
        VStack(spacing: 0) {
            header(p)
            if typeSize.isAccessibilitySize {
                WorkoutRule()
            } else {
                WorkoutGridHeader(mode: movement.exercise.mode, unit: model.weightUnit)
                    .overlay(alignment: .top) { WorkoutRule() }
                    .overlay(alignment: .bottom) { WorkoutRule() }
            }
            ForEach(Array(movement.sets.enumerated()), id: \.element.id) { si, set in
                if si > 0 { WorkoutRule() }
                WorkoutSetGridRow(
                    model: model, movement: movement, set: set, index: si, draftedSetIDs: Set(drafts.keys), carriedFrom: carriedFrom,
                    draft: $drafts[set.id], editing: editing,
                    onUndo: { actions.undo(set) }, onSkip: { actions.skipSet(set.id) })
                .id(set.id)
            }
            WorkoutRule()
            addSetRow(p)
        }
        .overlay(alignment: .leading) {
            if tag != nil { Rectangle().fill(p.ink.color).frame(width: 2).accessibilityHidden(true) }
        }
        .bakerGroupCard()
        .accessibilityElement(children: .contain)
    }

    private func header(_ p: BakerPalette) -> some View {
        let rest = trainingText("restValue", ["value": TrainingFormat.clock(movement.restSeconds)])
        return HStack(alignment: .top, spacing: 4) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(movement.exercise.name).bakerType(BakerType.head)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        .foregroundStyle(p.ink.color)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("training-exercise-name")
                    if let tag { WorkoutSupersetTag(text: tag) }
                }
                (typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                                              : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 4))) {
                    TrainingMeta(movement.exercise.equipment.replacingOccurrences(of: " / ", with: " · ")
                                 + (typeSize.isAccessibilitySize ? "" : " ·"), ink: 3)
                    Menu {
                        restPicker
                    } label: {
                        Text(rest).bakerType(TrainingType.meta).monospacedDigit()
                            .underline(true, color: p.ruleStrong.color)
                            .foregroundStyle(p.ink2.color)
                            .frame(minHeight: 30).contentShape(Rectangle())
                    }
                    .accessibilityLabel(rest)
                    .accessibilityHint(trainingText("canvas.restTimer"))
                    .accessibilityIdentifier("training-rest-picker")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 10)
            menu(p)
        }
        .padding(.leading, 12).padding(.trailing, 2).padding(.bottom, 6)
    }

    private var restBinding: Binding<Int> {
        Binding(get: { movement.restSeconds }, set: { actions.rest($0) })
    }

    private var restPicker: some View {
        Picker(trainingText("canvas.restTimer"), selection: restBinding) {
            ForEach(TrainingLogic.restOptions(including: movement.restSeconds), id: \.self) { Text(TrainingFormat.clock($0)).tag($0) }
        }
    }

    private func menu(_ p: BakerPalette) -> some View {
        let logged = movement.sets.filter(\.completed).count
        let pending = movement.sets.count - logged
        return Menu {
            Button(action: actions.replace) {
                Text(trainingText("canvas.replaceShort"))
                if logged > 0 {
                    Text(trainingText("canvas.replaceClearsSets"))
                }
                Image(systemName: "arrow.left.arrow.right")
            }
            .accessibilityIdentifier("training-replace-exercise")

            Divider()

            Menu {
                restPicker
                    .pickerStyle(.inline)
            } label: {
                Text(trainingText("canvas.restTimer"))
                Text(TrainingFormat.clock(movement.restSeconds))
                Image(systemName: "timer")
            }

            // A logged set's numbers belong to its mode, so the mode changes only before the first one.
            if logged == 0 {
                Menu {
                    Picker(trainingText("loggingMode"), selection: Binding(get: { movement.exercise.mode }, set: { actions.mode($0) })) {
                        ForEach(TrainingMode.allCases, id: \.self) { Text(trainingText($0.rawValue)).tag($0) }
                    }
                    .pickerStyle(.inline)
                } label: {
                    Text(trainingText("loggingMode"))
                    Text(trainingText(movement.exercise.mode.rawValue))
                    Image(systemName: "slider.horizontal.3")
                }
            }

            if tag != nil {
                Button(trainingText("canvas.unlink"), systemImage: "link.badge.minus", action: actions.unlink)
                    .accessibilityIdentifier("training-unlink-superset")
            } else if index > 0 {
                Button(action: actions.link) {
                    Text(trainingText("canvas.superset"))
                    Text(trainingText("canvas.supersetSubtitle"))
                    Image(systemName: "link")
                }
                .accessibilityIdentifier("training-superset-previous")
            }

            Button(trainingText("canvas.reorder"), systemImage: "line.3.horizontal", action: actions.reorder)
                .accessibilityIdentifier("training-menu-reorder")

            Divider()

            if logged > 0 && pending > 0 {
                Button(trainingText("canvas.skipShort"), systemImage: "forward.end", action: actions.skipRemaining)
                    .accessibilityIdentifier("training-skip-exercise")
            }

            Button(trainingText("canvas.removeShort"), systemImage: "trash", role: .destructive, action: actions.remove)
                .accessibilityIdentifier("training-remove-exercise")
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 17, weight: .regular))
                .foregroundStyle(p.ink2.color)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel(trainingText("exerciseActions"))
        .accessibilityIdentifier("training-exercise-actions")
    }

    private func addSetRow(_ p: BakerPalette) -> some View {
        let done = movement.sets.filter(\.completed).count
        return Button(action: actions.addSet) {
            HStack(spacing: 8) {
                Image(systemName: "plus").font(.system(size: 14, weight: .light)).accessibilityHidden(true)
                Text(trainingText("addSet")).bakerType(TrainingType.meta)
                Spacer(minLength: 8)
                Text(trainingS8("progress", ["done": done, "total": movement.sets.count]))
                    .bakerType(TrainingType.meta).monospacedDigit().foregroundStyle(p.ink3.color)
            }
            .foregroundStyle(p.ink2.color)
            .padding(.horizontal, 12).frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(trainingText("addSet"))
        .accessibilityValue(trainingText("canvas.tallySets", ["done": done, "total": movement.sets.count]))
        .accessibilityIdentifier("training-ledger-add-set")
    }
}

/// The 1 pt rule between a card's rows.
struct WorkoutRule: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Rectangle().fill(trainingPalette(scheme).rule.color).frame(height: 0.5).accessibilityHidden(true)
    }
}

/// The grid's column widths, shared by the header and every row so the columns line up.
enum WorkoutGrid {
    static let set: CGFloat = 36
    static let load: CGFloat = 66
    static let reps: CGFloat = 56
    static let check: CGFloat = 44
    static let spacing: CGFloat = 6
}

/// Set · Prior · kg (or lb, Assist, sec, —) · Reps (or Hold) · ✓, in italic metadata.
struct WorkoutGridHeader: View {
    let mode: TrainingMode
    let unit: TrainingWeightUnit
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let load: String = switch mode {
        case .weighted: unit.symbol
        case .assisted: trainingText("canvas.colAssist")
        case .bodyweight: trainingText("canvas.none")
        case .timed: trainingText("seconds")
        }
        HStack(spacing: WorkoutGrid.spacing) {
            Text(trainingText("canvas.colSet")).frame(width: WorkoutGrid.set)
            Text(trainingText("prior")).frame(maxWidth: .infinity, alignment: .leading)
            Text(load).frame(width: WorkoutGrid.load)
            Text(trainingText(mode == .timed ? "canvas.colHold" : "canvas.colReps")).frame(width: WorkoutGrid.reps)
            Text(trainingText("canvas.colDone")).frame(width: WorkoutGrid.check)
        }
        .bakerType(BakerType.cap).lineLimit(1)
        .foregroundStyle(trainingPalette(scheme).ink3.color)
        .padding(.leading, 6).padding(.trailing, 4).padding(.vertical, 5)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .accessibilityHidden(true)
    }
}

// MARK: - Set row

/// One set on the canvas: its number (a menu for the kind, Undo and Skip), last time (tap to copy it), the
/// flat paper cells, and the check that logs it. A timed set has Go and Stop beside its seconds.
struct WorkoutSetGridRow: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var scheme
    let model: TrainingModel
    let movement: TrainingMovement
    let set: TrainingSet
    let index: Int
    let draftedSetIDs: Set<String>
    let carriedFrom: [String: String]
    @Binding var draft: TrainingSetDraft?
    var editing: FocusState<String?>.Binding
    let onUndo: () -> Void
    let onSkip: () -> Void
    @State private var weight = ""
    @State private var reps = ""
    @State private var seconds = ""
    @State private var kind = TrainingSetKind.work
    @State private var initialized = false
    @State private var entries = WorkoutFieldEntries()

    private var palette: BakerPalette { trainingPalette(scheme) }
    private var log: WorkoutSetLog {
        WorkoutSetLog(model: model, movement: movement, set: set, index: index, draftedSetIDs: draftedSetIDs,
                      carriedFrom: carriedFrom, correctionDraft: $draft)
    }
    private var mode: TrainingMode { movement.exercise.mode }
    private var values: TrainingSetDraft { entries.values(weight: weight, reps: reps, seconds: seconds, kind: kind) }
    private var running: Bool { mode == .timed && self.set.timerStartedAt != nil }
    private var dirty: Bool { self.set.completed && draft.map { $0 != TrainingSetDraft(self.set, unit: model.weightUnit) } == true }

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize { stacked } else { grid }
        }
        .background(set.completed ? palette.paper2.color : Color.clear)
        .task {
            guard !initialized else { return }
            apply(log.initialValues(draft))
            initialized = true
        }
        .onChange(of: set) { _, updated in
            guard editing.wrappedValue?.hasPrefix(set.id + "-") != true else { return }
            if updated.completed || draft == nil { apply(log.initialValues(draft)) }
            kind = updated.kind
        }
        .onChange(of: draft) { _, new in
            guard editing.wrappedValue?.hasPrefix(set.id + "-") != true else { return }
            if new == nil { entries = WorkoutFieldEntries() }
            if set.completed || new != nil { apply(log.initialValues(new)) }
        }
        .onChange(of: editing.wrappedValue) { old, new in
            if entries.leave(old, setID: set.id, text: binding) { keepDraft() }
            if let new, new.hasPrefix(set.id + "-") {
                DispatchQueue.main.async {
                    guard editing.wrappedValue == new else { return }
                    entries.enter(new, setID: set.id, text: binding)
                }
            }
        }
    }

    // MARK: Layouts

    private var grid: some View {
        HStack(spacing: WorkoutGrid.spacing) {
            badge.frame(width: WorkoutGrid.set)
            prior.frame(maxWidth: .infinity, alignment: .leading)
            loadColumn.frame(width: WorkoutGrid.load)
            repsColumn.frame(width: WorkoutGrid.reps)
            check.frame(width: WorkoutGrid.check)
        }
        .padding(.leading, 6).padding(.trailing, 4)
        .frame(minHeight: 48)
    }

    /// Accessibility sizes: the number, last time and the check on one line; the cells under them, full width,
    /// each with its unit.
    private var stacked: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                badge
                prior.frame(maxWidth: .infinity, alignment: .leading)
                check
            }
            VStack(alignment: .leading, spacing: 6) {
                if mode != .bodyweight {
                    HStack(spacing: 8) {
                        loadColumn
                        TrainingMeta(mode == .timed ? trainingText("secondsSymbol") : model.weightUnit.symbol).fixedSize()
                    }
                }
                HStack(spacing: 8) {
                    repsColumn
                    if mode != .timed { TrainingMeta(trainingText("reps")).fixedSize() }
                }
            }
            .padding(.leading, 8)
        }
        .padding(.horizontal, 8).padding(.vertical, 8)
    }

    // MARK: Columns

    private var badge: some View {
        let l10n = BakerLocalization()
        return Menu {
            if !set.completed {
                Picker(trainingText("setKind"), selection: Binding(get: { kind }, set: changeKind)) {
                    ForEach(TrainingSetKind.allCases, id: \.self) { Text(trainingText($0.rawValue)).tag($0) }
                }
            }
            if set.completed {
                Button(trainingText("undoSet"), systemImage: "arrow.uturn.backward", action: onUndo)
                    .accessibilityIdentifier("training-row-undo-set")
            } else {
                // An exercise's only set takes the exercise with it, so it says so.
                Button(l10n.text(movement.sets.count == 1 ? "training.t1.skipExercise" : "training.t1.skip"),
                       systemImage: "forward.end", action: onSkip)
                    .accessibilityIdentifier("training-row-skip-set")
            }
        } label: {
            Text(kind == .work ? "\(index + 1)" : String(trainingText(kind.rawValue).prefix(1)))
                .bakerType(kind == .work ? BakerType.sub.weight(500) : BakerType.foot.weight(500)).monospacedDigit()
                .foregroundStyle(kind == .work ? palette.ink2.color : palette.ink.color)
                .frame(minWidth: 26, minHeight: 26)
                .overlay { if kind != .work { Capsule().strokeBorder(palette.ruleStrong.color, lineWidth: 1) } }
                .frame(minWidth: 36, minHeight: 44).contentShape(Rectangle())
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityLabel(trainingText("canvas.setActions", ["number": index + 1, "kind": trainingText(kind.rawValue)]))
        .accessibilityIdentifier("training-set-actions")
    }

    private var prior: some View {
        let previous = log.previous
        let shown = previous.map { TrainingFormat.load($0, mode: mode, unit: model.weightUnit) }
        return Button {
            guard let previous else { return }
            BakerHaptic.selection.fire()
            if editing.wrappedValue?.hasPrefix(set.id + "-") == true { editing.wrappedValue = nil }
            entries = WorkoutFieldEntries()
            var copied = TrainingSetDraft(previous, unit: model.weightUnit)
            copied.kind = kind
            apply(copied)
            keepDraft()
        } label: {
            Text(shown ?? trainingText("canvas.none"))
                .bakerType(BakerType.foot).monospacedDigit()
                .foregroundStyle(palette.ink3.color)
                .lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(previous == nil)
        .accessibilityLabel(shown.map { trainingText("canvas.copyPrior", ["value": $0]) } ?? trainingText("canvas.noPrior"))
        .accessibilityIdentifier("training-set-prior")
    }

    @ViewBuilder private var loadColumn: some View {
        switch mode {
        case .weighted, .assisted:
            cell("weight", text: typed("weight", $weight), decimal: true)
        case .timed:
            if running { liveSeconds } else { cell("seconds", text: typed("seconds", $seconds), decimal: false) }
        case .bodyweight:
            Text(trainingText("canvas.none")).bakerType(BakerType.foot).foregroundStyle(palette.ink3.color)
                .frame(maxWidth: .infinity).accessibilityHidden(true)
        }
    }

    @ViewBuilder private var repsColumn: some View {
        if mode == .timed { hold } else { cell("reps", text: typed("reps", $reps), decimal: false) }
    }

    /// A flat paper cell with a rule hairline that turns ink while focused. A logged set's cell drops its
    /// paper and border and shows the number in full ink. No title: VoiceOver reads the label, the
    /// prompt shows the number the cell held (or 0) while it is empty.
    private func cell(_ id: String, text: Binding<String>, decimal: Bool) -> some View {
        let focusID = set.id + "-" + id
        let focused = editing.wrappedValue == focusID
        let flat = set.completed && !focused
        return TextField("", text: text, prompt: Text(entries.prompt(id) ?? "0").foregroundStyle(palette.ink3.color))
            .keyboardType(decimal ? .decimalPad : .numberPad)
            .focused(editing, equals: focusID)
            .textFieldStyle(.plain)
            .multilineTextAlignment(.center)
            .bakerType(BakerType.callout.weight(set.completed ? 600 : 500)).monospacedDigit()
            .foregroundStyle(palette.ink.color)
            .lineLimit(1)
            .padding(.horizontal, 4)
            .frame(maxWidth: typeSize.isAccessibilitySize ? 160 : .infinity, minHeight: 34)
            .background(flat ? Color.clear : palette.paper.color, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(focused ? palette.ink.color : flat ? Color.clear : palette.rule.color, lineWidth: focused ? 1.5 : 0.5)
            }
            .padding(.vertical, 5)
            .accessibilityLabel(BakerLocalization().text(
                id == "weight" ? "training.setWeightSpoken" : id == "seconds" ? "training.setSecondsSpoken" : "training.setRepsSpoken",
                values: ["number": index + 1, "unit": TrainingFormat.spokenUnit(model.weightUnit)]))
            .accessibilityIdentifier("training-set-" + id)
    }

    /// The running hold, counting up in the seconds cell; Stop keeps it.
    private var liveSeconds: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let held = Int(Double(set.timerElapsedSeconds ?? 0) + (set.timerStartedAt.map { context.date.timeIntervalSince($0) } ?? 0))
            Text(String(max(0, held))).bakerType(BakerType.callout.weight(600)).monospacedDigit()
                .foregroundStyle(palette.ink.color)
                .frame(maxWidth: typeSize.isAccessibilitySize ? 160 : .infinity, minHeight: 34)
                .background(palette.paper.color, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(palette.ink.color, lineWidth: 1.5) }
                .padding(.vertical, 5)
                .accessibilityLabel(BakerLocalization().text("training.setSecondsSpoken", values: ["number": index + 1]))
                .accessibilityValue(String(max(0, held)))
                .accessibilityAddTraits(.updatesFrequently)
        }
    }

    /// ▶ Go starts the hold; ■ Stop keeps what was held as the set's seconds.
    private var hold: some View {
        Button {
            BakerHaptic.selection.fire()
            if editing.wrappedValue?.hasPrefix(set.id + "-") == true { editing.wrappedValue = nil }
            Task {
                if let held = await log.timer() {
                    seconds = String(held)
                    keepDraft()
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: running ? "stop.fill" : "play.fill").font(.system(size: 9, weight: .regular))
                Text(trainingText(running ? "canvas.stop" : "canvas.go"))
            }
            .bakerType(BakerType.foot.weight(500)).lineLimit(1)
            .foregroundStyle(running ? palette.paper.color : palette.ink.color)
            .frame(maxWidth: typeSize.isAccessibilitySize ? 160 : .infinity, minHeight: 34)
            .background(running ? palette.ink.color : palette.paper.color, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(running ? palette.ink.color : palette.ruleStrong.color, lineWidth: 1) }
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(set.completed)
        .opacity(set.completed ? 0.45 : 1)
        .accessibilityLabel(trainingText(running ? "stopTimer" : "startTimer"))
        .accessibilityIdentifier("training-hold")
    }

    private var check: some View {
        Button {
            // No haptic here: Undo, the completion and the edit each fire their own, once.
            if set.completed && !dirty {
                onUndo()
            } else {
                let submitted = values
                if editing.wrappedValue?.hasPrefix(set.id + "-") == true { editing.wrappedValue = nil }
                Task { _ = await log.commit(submitted) }
            }
        } label: {
            WorkoutCheckBadge(done: set.completed, dirty: dirty)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!running && !log.valid(values))
        .accessibilityLabel(set.completed ? (dirty ? trainingText("updateSet") : trainingText("canvas.undoSetNumber", ["number": index + 1])) : trainingText("markDone"))
        .accessibilityIdentifier(set.completed ? "training-update-set" : "training-complete-set")
        .contextMenu {
            // Long-press logs in one move: as shown, a load step heavier, or one more rep (5 s for a hold).
            if !set.completed && !running {
                Button(trainingText("sameAction"), systemImage: "checkmark") { log.quickLog(values) }
                    .accessibilityIdentifier("training-log-same")
                if log.loaded, log.nudgedWeight(values) != nil {
                    let assisted = mode == .assisted
                    let value = TrainingFormat.number(TrainingLogic.increment(exercise: movement.exercise, unit: model.weightUnit))
                    Button(BakerLocalization().text(assisted ? "training.decrementWeight" : "training.incrementWeight", values: [
                        "value": value, "unit": model.weightUnit.symbol]), systemImage: assisted ? "arrow.down" : "arrow.up") {
                        log.quickLog(values, weight: true)
                    }
                    .accessibilityLabel(BakerLocalization().text(assisted ? "training.lessAssistanceSpoken" : "training.addWeightSpoken", values: [
                        "value": value, "unit": TrainingFormat.spokenUnit(model.weightUnit)]))
                    .accessibilityIdentifier("training-log-increment")
                }
                Button(trainingText(mode == .timed ? "incrementSecond" : "incrementRep"), systemImage: "arrow.up") {
                    log.quickLog(values, repetition: true)
                }
                .accessibilityIdentifier("training-log-rep")
            }
        }
    }

    // MARK: Values

    private func apply(_ d: TrainingSetDraft) {
        weight = d.weight
        reps = d.reps
        seconds = d.seconds
        kind = d.kind
    }
    private func changeKind(_ newKind: TrainingSetKind) {
        // The preceding set's rest decision reads the upcoming kind from the active workout.
        BakerHaptic.selection.fire()
        Task {
            let saved = await model.updateActive { workout in
                guard let mi = workout.movements.firstIndex(where: { $0.id == movement.id }),
                      let si = workout.movements[mi].sets.firstIndex(where: { $0.id == set.id })
                else { throw TrainingError.missingMovement }
                workout.movements[mi].sets[si].kind = newKind
            }
            if saved { kind = newKind; draft?.kind = newKind }
        }
    }
    /// Only the user's own edits become a draft, so untouched sets keep taking fresh suggestions.
    private func typed(_ id: String, _ value: Binding<String>) -> Binding<String> {
        // A field writes its own text back as it takes focus; only a real change counts as typing.
        Binding(get: { value.wrappedValue }, set: {
            guard $0 != value.wrappedValue else { return }
            value.wrappedValue = $0; entries.typing(id); keepDraft()
        })
    }
    private func binding(_ id: String) -> Binding<String> { id == "weight" ? $weight : id == "seconds" ? $seconds : $reps }
    private func keepDraft() { draft = values }
}

/// The check: a 28 pt hairline circle while pending, solid ink with a paper check once logged, and an ink
/// ring with the update glyph while a logged set's numbers have been changed.
struct WorkoutCheckBadge: View {
    let done: Bool
    var dirty = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        let palette = trainingPalette(scheme)
        // A glyph inside a fixed 28 pt badge, so its size is fixed with it.
        Image(systemName: dirty ? "arrow.triangle.2.circlepath" : "checkmark").font(.system(size: dirty ? 12 : 13, weight: .bold))
            .foregroundStyle(dirty ? palette.ink.color : done ? palette.paper.color : .clear)
            .frame(width: 28, height: 28)
            .background { Circle().fill(done && !dirty ? palette.ink.color : .clear) }
            .overlay {
                if dirty { Circle().strokeBorder(palette.ink.color, lineWidth: 1.5) }
                else if !done { Circle().strokeBorder(palette.ink3.color, lineWidth: 1.5) }
            }
            // The set lock: the ring fills solid ink over 240 ms (a tone fade under Reduce Motion).
            .animation(BakerMotion.resolved(BakerMotion.monolithLock, reduceMotion: reduceMotion), value: done)
    }
}

// MARK: - Rest bar

/// The rest, docked under the canvas while it runs: a 2 pt ink hairline that drains, the countdown and the
/// exercise up next, then −15, +15 and a solid Skip (on a second row when the name needs the width). The canvas
/// above stays scrollable and editable.
struct WorkoutRestBar: View {
    let workout: TrainingWorkout
    let end: Date
    let duration: TimeInterval
    let next: String?
    let less: () -> Void
    let more: () -> Void
    let skip: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let p = trainingPalette(scheme)
        TimelineView(.periodic(from: .now, by: 0.5)) { tick in
            let total = duration > 0 ? duration : Double(TrainingRestClock.fallbackTotal(for: workout, now: tick.date))
            let clock = TrainingRestClock(end: end, now: tick.date, duration: total)
            VStack(spacing: 0) {
                GeometryReader { bounds in
                    Rectangle().fill(p.paper2.color)
                        .overlay(alignment: .leading) {
                            Rectangle().fill(p.ink.color)
                                .frame(width: bounds.size.width * min(1, max(0, Double(clock.remaining) / Double(max(1, clock.duration)))))
                        }
                }
                .frame(height: 2).accessibilityHidden(true)
                Group {
                    if typeSize.isAccessibilitySize {
                        VStack(alignment: .leading, spacing: 6) {
                            clockLine(clock, p)
                            pills()
                        }
                    } else {
                        // One row while the whole name fits beside the pills; a long name keeps its full width
                        // and the pills drop to a second row, so the exercise up next is never cut off.
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 8) {
                                clockLine(clock, p)
                                Spacer(minLength: 4)
                                pills()
                            }
                            VStack(alignment: .leading, spacing: 0) {
                                clockLine(clock, p)
                                HStack(spacing: 0) {
                                    Spacer(minLength: 0)
                                    pills()
                                }
                            }
                        }
                    }
                }
                .trainingMargins().padding(.vertical, 4)
            }
            .background(p.surfaceCard.color)
        }
    }

    private func clockLine(_ clock: TrainingRestClock, _ p: BakerPalette) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(TrainingFormat.clock(clock.remaining)).bakerType(BakerType.title).monospacedDigit()
                .foregroundStyle(p.ink.color)
                .accessibilityLabel(BakerLocalization().text("training.restSpoken", values: [
                    "left": TrainingFormat.clock(clock.remaining), "total": TrainingFormat.clock(clock.duration)]))
                .accessibilityAddTraits(.updatesFrequently)
                .accessibilityIdentifier("training-rest-clock")
            if let next {
                Text(trainingText("canvas.restNext", ["name": next])).bakerType(BakerType.foot)
                    .foregroundStyle(p.ink2.color)
                    .lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
            }
        }
    }

    private func pills() -> some View {
        HStack(spacing: 6) {
            pill(trainingText("canvas.restLess"), spoken: trainingText("lessRest"), id: "training-rest-less", solid: false, action: less)
            pill(trainingText("canvas.restMore"), spoken: trainingText("moreRest"), id: "training-rest-more", solid: false, action: more)
            pill(trainingText("canvas.restSkip"), spoken: trainingText("skipRest"), id: "training-skip-rest", solid: true, action: skip)
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private func pill(_ title: String, spoken: String, id: String, solid: Bool, action: @escaping () -> Void) -> some View {
        BakerActionButton(title, role: solid ? .primary : .secondary, size: .compact, action: action)
            .accessibilityLabel(spoken)
            .accessibilityIdentifier(id)
    }
}

// MARK: - Workout time

/// The clock's sheet: when the workout started, and how long it has run. Both move only the start, so
/// Save writes the new start time and preserves every set.
struct WorkoutTimeSheet: View {
    let model: TrainingModel
    @State private var originalStart: Date
    @State private var durationText: String?
    @State private var start: Date
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize

    init(model: TrainingModel, startedAt: Date) {
        self.model = model
        _originalStart = State(initialValue: startedAt)
        _start = State(initialValue: startedAt)
    }

    var body: some View {
        let p = trainingPalette(scheme)
        NavigationStack {
            TimelineView(.periodic(from: .now, by: 15)) { _ in
                let now = model.currentDate
                let minutes = TrainingCanvas.elapsedMinutes(from: start, to: now)
                let floor = min(now.addingTimeInterval(-Double(TrainingCanvas.maximumMinutes) * 60), start)
                ScrollView {
                    TrainingFailure(model: model)
                    TrainingFramedGroup {
                        TrainingFramedRow(minHeight: 52) {
                            Text(trainingText("canvas.startedAt")).bakerType(BakerType.body)
                        } trailing: {
                            DatePicker(trainingText("canvas.startedAt"),
                                       selection: Binding(get: { start }, set: { durationText = nil; start = TrainingCanvas.clampedStart($0, endingAt: model.currentDate) }),
                                       in: floor...now,
                                       displayedComponents: [.date, .hourAndMinute])
                                .labelsHidden()
                                .accessibilityIdentifier("training-time-start")
                        }
                        TrainingFramedDivider()
                        BakerNumberField(trainingText("canvas.elapsedDuration"), text: Binding(
                            get: { durationText ?? String(minutes) }, set: { durationText = $0 }),
                            unit: trainingText("minutesShort"), keyboardType: .numberPad,
                            accessibilityIdentifier: "training-time-minutes")
                    }
                    .padding(.horizontal, 16).padding(.top, 12)
                }
            }
            .foregroundStyle(p.ink.color)
            .tint(p.ink.color)
            .bakerPaperGround()
            .bakerFormSheetChrome(title: trainingText("canvas.workoutTime"),
                                  canSave: durationText == nil || editedMinutes != nil, saving: model.busy,
                                  isDirty: start != originalStart || durationText != nil,
                                  saveIdentifier: "training-time-save", onSave: save)
        }
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private var editedMinutes: Int? {
        guard let durationText, let minutes = Int(durationText), (1...TrainingCanvas.maximumMinutes).contains(minutes) else { return nil }
        return minutes
    }

    private func save() {
        let edited = editedMinutes.map { TrainingCanvas.start(forMinutes: $0, endingAt: model.currentDate) } ?? start
        Task {
            if await model.updateActive({ $0.startedAt = edited }) {
                BakerHaptic.selection.fire()
                dismiss()
            }
        }
    }
}
