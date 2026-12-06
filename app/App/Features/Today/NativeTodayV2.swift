import SwiftUI
import BakerLedger

/// The change Today can take back from its toast: a save or a deletion.
enum TodayUndo: Equatable {
    case saved(Meal, otherDay: String? = nil)
    case deleted(Meal, wasOverlay: Bool)
    case workout(id: String, message: String)
    case destination(day: String, title: String, message: String)

    var destinationTitle: String? {
        if case let .destination(_, title, _) = self { return title }
        return nil
    }

    var offersUndo: Bool {
        if case .workout = self { return false }
        return true
    }

    var message: String {
        switch self {
        case let .saved(_, day):
            if let day { BakerLocalization().text("rep.savedTo", values: ["day": day]) }
            else { BakerLocalization().text("s3.saved") }
        case .deleted: BakerLocalization().text("s3.deleted")
        case .workout(_, let message), .destination(_, _, let message): message
        }
    }
}

struct DayNotice: Equatable {
    let day: String
    let action: TodayUndo
    var restore: (@Sendable () async throws -> Meal)?
    #if DEBUG
    var holdsForCapture = false
    #endif
    private(set) var id = UUID()

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }

    func isVisible(on path: [BakerRoute], today: String) -> Bool {
        day == today ? path.isEmpty : path.last == .day(day)
    }
}

/// What restarts the toast's clock: a new change, or Today coming out from under a sheet.
struct TodayUndoClock: Equatable {
    let undo: DayNotice?
    let covered: Bool
}

struct TodayDockBounds: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = nextValue() ?? value
    }
}

private struct DaySheetPresented: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

struct TodayToastSlot: ViewModifier {
    @Binding var notice: DayNotice?
    let day: String
    let visible: Bool
    let covered: Bool
    let onUndo: (DayNotice) async -> Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var localSheet = false
    @State private var previous: DayNotice?
    @State private var remaining = Duration.zero
    @State private var started: ContinuousClock.Instant?

    func body(content: Content) -> some View {
        content.overlay(alignment: .bottom) {
            // The animation lives on the toast's own container, so a layout change that lands in the
            // same update as a notice (Today's first layout, a row moving) is never animated with it.
            ZStack {
            if let shown = visible ? notice : previous, shown.day == day, !covered, !localSheet {
                let action = shown.action
                TodayUndoToast(message: action.message, offersUndo: action.offersUndo, actionTitle: action.destinationTitle,
                               buttonID: action.destinationTitle == nil ? "native-today-undo" : "native-go-to-day",
                               toastID: action.offersUndo ? "native-today-toast" : "training-toast",
                               onUndo: { await onUndo(shown) })
                    .allowsHitTesting(visible)
                    .accessibilityHidden(!visible)
                    .padding(.bottom, 20)
                    .transition(.opacity)
            }
            }
            .frame(maxWidth: .infinity, alignment: .bottom)
            .animation(BakerMotion.resolved(BakerMotion.reveal, reduceMotion: reduceMotion), value: visible ? notice : previous)
        }
        .onPreferenceChange(DaySheetPresented.self) { localSheet = $0 }
        .task(id: TodayUndoClock(undo: notice, covered: covered || localSheet || !visible)) {
            guard visible else { return }
            let now = ContinuousClock.now
            if previous != notice {
                previous = notice
                remaining = .seconds(trainingToastLifetime())
            } else if let started {
                remaining -= started.duration(to: now)
            }
            started = nil
            guard let current = notice, current.day == day, !covered, !localSheet else { return }
            #if DEBUG
            if current.holdsForCapture { return }
            #endif
            started = now
            do { try await Task.sleep(for: max(.zero, remaining)) } catch { return }
            if notice == current { notice = nil }
        }
        .onDisappear { if !visible { previous = nil } }
    }
}

struct TodayCanvas: ViewModifier {
    func body(content: Content) -> some View {
        content.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Holds the day as it was while a sheet or cover is up, so the save reflow plays in view once it has gone.
/// Released the frame the sheet or cover is visibly gone (`TodayModalWatch`), or by the root sheet's and
/// cover's `onDismiss` (`dismissals` counts them), whichever is first. The timer is only a last fallback.
struct TodayReflowGate<Content: View>: View {
    let snapshot: TodaySurfaceSnapshot
    let mutation: Int
    let covered: Bool
    let dismissals: Int
    @ViewBuilder let content: (TodaySurfaceSnapshot, Int) -> Content
    @State private var held: (snapshot: TodaySurfaceSnapshot, mutation: Int)?
    var body: some View {
        content(held?.snapshot ?? snapshot, held?.mutation ?? mutation)
            .task(id: covered) {
                if covered { if held == nil { held = (snapshot, mutation) }; return }
                guard held != nil else { return }
                // The frame the sheet is visibly gone; `onDismiss` (below) and the fallback are backstops.
                // The loop ends as soon as any of them has released the hold.
                let start = ContinuousClock.now
                let watch = TodayModalWatch.shared
                watch.beginPolling()
                while !Task.isCancelled, held != nil, !watch.isGone,
                      ContinuousClock.now - start < BakerMotion.reflowReleaseFallback {
                    try? await Task.sleep(for: .milliseconds(8))
                }
                if !Task.isCancelled { held = nil }
            }
            .onChange(of: dismissals) { if !covered { held = nil } }
    }
}

/// The presented sheet or cover Today is waiting on, and whether it is visibly gone: its on-screen
/// (presentation-layer) frame has left its container, or it has left the window. UIKit's own transition
/// completion waits for the sheet's spring to settle off-screen (about 430 ms later), and SwiftUI's
/// `onDismiss` later still, so Today watches the frame instead.
@MainActor final class TodayModalWatch {
    static let shared = TodayModalWatch()
    weak var presented: UIView?
    /// Whether this poll session has seen the registered view on screen. "Gone" counts only after that,
    /// so a stale registration (an older view, already out of its window) fails late, never early.
    private var seenOnScreen = false

    func beginPolling() { seenOnScreen = false }

    /// Unknown (nothing registered) counts as not gone: `onDismiss` and the fallback still release.
    var isGone: Bool {
        guard let view = presented else { return false }
        guard let window = view.window, let layer = view.layer.presentation() else { return seenOnScreen }
        // Through the presentation tree: UIKit moves a wrapper around the presented view, not the view.
        // A dismissed sheet's spring settles its top edge 2 pt above the window's bottom (872 of 874 on
        // an iPhone 17 Pro, measured), so the line sits 4 pt up.
        let onScreen = layer.convert(layer.bounds, to: nil)
        guard onScreen.minY >= window.bounds.maxY - 4 else { seenOnScreen = true; return false }
        return seenOnScreen
    }
}

/// A zero-size view in each root sheet and cover. It registers its presented view with
/// `TodayModalWatch` (through the responder chain, so it needs no appearance forwarding).
struct TodayDismissalProbe: UIViewRepresentable {
    func makeUIView(context: Context) -> Probe { Probe(frame: .zero) }
    func updateUIView(_ probe: Probe, context: Context) {}

    final class Probe: UIView {
        private weak var registered: UIView?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            isUserInteractionEnabled = false
            isAccessibilityElement = false
            guard window != nil else {
                // Leaving the window: drop this probe's registration, so a later sheet never polls it.
                if let registered, TodayModalWatch.shared.presented === registered { TodayModalWatch.shared.presented = nil }
                return
            }
            var responder: UIResponder? = self
            while let current = responder {
                if let controller = current as? UIViewController, controller.parent == nil,
                   controller.presentingViewController != nil {
                    let presented = controller.presentationController?.presentedView ?? controller.view
                    registered = presented
                    TodayModalWatch.shared.presented = presented
                    return
                }
                responder = current.next
            }
        }
    }
}

extension BakerMotion {
    /// The longest a sheet or cover may take to report its dismissal before Today's reflow plays anyway.
    static let reflowReleaseFallback: Duration = .milliseconds(900)
}

/// Today's dev fixtures: off in release builds and outside `DevRouteGate`.
enum TodayDevFixture {
    private static func on(_ flag: String) -> Bool {
        #if DEBUG
        DevRouteGate.isEnabled && CommandLine.arguments.contains(flag)
        #else
        false
        #endif
    }
    /// `-feTodayScrollEnd`: the day opens scrolled to its end (Copy day on a past day).
    static var scrollEnd: Bool { on("-feTodayScrollEnd") }
    /// `-feTodayRefreshFailed`: a day with meals whose refresh failed.
    static var refreshFailed: Bool { on("-feTodayRefreshFailed") }
    /// `-feTodayLateSave`: a saved meal is timed 23:30, last on its day and below the fold on a long day.
    static func loggedAt(_ date: Date) -> Date {
        on("-feTodayLateSave") ? Calendar.current.date(bySettingHour: 23, minute: 30, second: 0, of: date) ?? date : date
    }
}

struct NativeTodayV2Surface: View {
    @Environment(BakerRouter.self) private var router
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let mealZoom: Namespace.ID
    let snapshot: TodaySurfaceSnapshot
    let mutation: Int
    let undo: Bool
    let reference: Int?
    let palette: BakerPalette
    let l10n: BakerLocalization
    let formatter: NutritionFormatter
    let dayActions: NativeDayOperations
    let onAddFood: () -> Void
    let onRepeat: (Meal) async -> Bool
    let onDelete: (Meal) async -> Bool
    let onSelectEntry: (String) -> Void
    var leavingIDs: Set<String>
    /// A toast is over this day: the field scrolls far enough for the last row to clear it.
    var toastShown = false
    @State private var deleteFailed = false
    @State private var copyFailed = false
    @State private var loggingToday = false
    @State private var repeatFailed = false
    private struct CopyRequest: Identifiable {
        let id = UUID()
        let time: Date
        var meal: Meal?
        var action: DayDestinationSheet.Action = .copy
    }
    @State private var copying: CopyRequest?
    @State private var result: (day: String, message: String)?
    @ScaledMetric(relativeTo: .body) private var rowHeight: CGFloat = 58
    @State private var rowHeights: [String: CGFloat] = [:]
    @State private var knownIDs: Set<String> = []
    /// Where rows and the field end on screen, written as they move and read only when a row lands
    /// (a plain box, so scrolling doesn't redraw Today).
    private final class LandingFrames { var rowBottoms: [String: CGFloat] = [:]; var fieldBottom: CGFloat = 0 }
    @State private var frames = LandingFrames()
    private func height(of meal: Meal) -> CGFloat { max(rowHeight, rowHeights[meal.id] ?? 0) }
    private static func anchor(_ id: String) -> String { "today-landing-" + id }
    private static let endID = "today-field-end"
    /// The toast and its gap above the dock: a landed row's scroll target reaches this far below it.
    private var toastClearance: CGFloat { type.isAccessibilitySize ? 152 : 72 }
    /// A row's scroll target: the row plus the toast's clearance, so scrolling its bottom into view
    /// leaves the whole row above the toast. A day that fits doesn't move.
    private func landingTarget(_ id: String) -> some View {
        Color.clear.id(Self.anchor(id)).padding(.bottom, -toastClearance)
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { [frames] in frames.rowBottoms[id] = $0 }
            .accessibilityHidden(true)
    }

    var body: some View {
        // Reduce Motion swaps the composition's identity for a cross-fade; the animation sits on the
        // container so the outgoing and incoming compositions both take part in it.
        ScrollViewReader { proxy in
            ZStack {
                composition
                    .foregroundStyle(palette.ink.color)
                    .id(reduceMotion ? mutation : 0)
                    .transition(.opacity)
            }
            .animation(BakerMotion.resolved(undo ? BakerMotion.undoReflow : BakerMotion.saveReflow,
                                            reduceMotion: reduceMotion), value: mutation)
            .onChange(of: snapshot.dateString, initial: true) { knownIDs = Set(snapshot.meals.map(\.id)) }
            .task {
                guard TodayDevFixture.scrollEnd else { return }
                try? await Task.sleep(for: .seconds(1))
                proxy.scrollTo(Self.endID, anchor: .bottom)
            }
            .onChange(of: mutation) {
                // Direct save landing: a new row on a long day (or at AX sizes) scrolls into view above the toast.
                let landed = undo ? nil : snapshot.meals.first { !knownIDs.contains($0.id) }?.id
                knownIDs = Set(snapshot.meals.map(\.id))
                guard let landed else { return }
                Task {
                    try? await Task.sleep(for: .milliseconds(60))  // The reflowed rows have been laid out.
                    // Only a row that ends past the toast line moves Today, and only upward to that line.
                    guard let bottom = frames.rowBottoms[landed], bottom > frames.fieldBottom - toastClearance else { return }
                    withAnimation(BakerMotion.resolved(BakerMotion.saveReflow, reduceMotion: reduceMotion)) {
                        proxy.scrollTo(Self.anchor(landed), anchor: .bottom)
                    }
                }
            }
        }
        #if DEBUG
        .task {
            guard DevRouteGate.isEnabled else { return }
            if CommandLine.arguments.contains("-feTodayNutrients") {
                // After launch settles: the root resets its presentation while the route installs.
                try? await Task.sleep(for: .seconds(1))
                openNutrients()
            } else if CommandLine.arguments.contains("-feTodayDestination"), let meal = snapshot.meals.first {
                copying = CopyRequest(time: dayActions.now, meal: meal)
            }
        }
        #endif
        .preference(key: DaySheetPresented.self, value: copying != nil)
        .sheet(item: $copying, onDismiss: {
            if let result {
                self.result = nil
                dayActions.didFinish(result.day, result.message, false)
            }
        }) { request in
            DayDestinationSheet(action: request.action, sourceDay: snapshot.dateString,
                initial: request.meal.flatMap { BakerTimestamp.date(from: $0.createdAt) } ?? request.time,
                now: request.time, l10n: l10n, singleMeal: request.meal != nil) { action, date in
                if let meal = request.meal {
                    try await dayActions.transfer(meal, action: action, to: date, id: request.id.uuidString, at: request.time)
                } else {
                    try await dayActions.copy(to: date, batchID: request.id.uuidString, at: request.time)
                }
                let message = action == .move ? "day.moved" : request.meal == nil ? "day.copied" : "feToday.mealCopied"
                result = (LedgerDay.string(for: date), message)
            }
            .preferredColorScheme(colorScheme).dynamicTypeSize(type)
        }
        .alert(l10n.text("camera.repeatFailed"), isPresented: $repeatFailed) {
            Button(l10n.text("common.ok"), role: .cancel) {}
        }
        .alert(l10n.text("meals.editFailed"), isPresented: $copyFailed) {
            Button(l10n.text("common.ok"), role: .cancel) {}
        }
        .alert(l10n.text("meals.saveFailed"), isPresented: $deleteFailed) {
            Button(l10n.text("common.ok"), role: .cancel) {}
        }
    }

    @ViewBuilder private var composition: some View {
        if snapshot.meals.isEmpty {
            BakerCenterField(golden: true) {
                VStack(spacing: 10) {
                    GeometryReader { proxy in
                        ForEach(BakerFramedGeometry.canonical, id: \.macro) { tile in
                            let rect = tile.rect
                            Rectangle().fill(palette.paper2.color)
                                .overlay { Rectangle().strokeBorder(palette.ruleStrong.color, lineWidth: 0.5) }
                                .frame(width: proxy.size.width * rect.width / 100, height: proxy.size.height * rect.height / 100)
                                .offset(x: proxy.size.width * rect.minX / 100, y: proxy.size.height * rect.minY / 100)
                        }
                    }
                    .frame(width: 56, height: 56).accessibilityHidden(true)
                    Button(action: openNutrients) { calorieFigure }
                        .buttonStyle(.plain)
                        .accessibilityLabel(energyLabel)
                        .accessibilityHint(l10n.text("nutrients.open"))
                        .accessibilityIdentifier("native-today-empty-stage")
                    Text(l10n.text("today.emptySub")).bakerType(BakerType.sub).foregroundStyle(palette.ink2.color)
                    Button(action: onAddFood) { Label(l10n.text("today.logFood"), systemImage: "plus") }
                        .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).controlSize(.large)
                        .tint(palette.ink.color).foregroundStyle(palette.paper.color)
                }
                .padding(BakerSpacing.screen)
            }
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    hero
                    BakerSectionHeader(l10n.text("today.mealsHeader")) {
                        BakerActionButton(l10n.text("today.nutrientsLink"), role: .secondary, size: .compact,
                                          systemImage: "chart.bar.doc.horizontal", action: openNutrients)
                            .accessibilityLabel(l10n.text("today.nutrientsLink"))
                            .accessibilityHint(l10n.text("nutrients.open"))
                            .accessibilityIdentifier("native-today-nutrients-button")
                    }
                    meals.bakerGroupCard()
                    if !snapshot.isSelectedToday { copyDayButton }
                }
                .padding(.horizontal, BakerSpacing.screen).padding(.vertical, 12)
            }
            .contentMargins(.bottom, toastShown ? toastClearance : 0, for: .scrollContent)
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { [frames] in frames.fieldBottom = $0 }
        }
    }

    private var energyLabel: String {
        l10n.text("s3.kcal", values: ["count": formatter.calories(snapshot.summary.consumedCalories)])
    }

    private var calorieFigure: some View {
        let kcal = snapshot.summary.consumedCalories
        return Text(formatter.calories(kcal))
            .bakerType(snapshot.meals.isEmpty ? BakerType.hero : BakerType.loggedEnergy)
            .contentTransition(reduceMotion ? .opacity : .numericText(value: kcal))
            .minimumScaleFactor(0.55).lineLimit(1)
    }

    private var hero: some View {
        let t = snapshot.summary
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
        return VStack(spacing: 0) {
            VStack(spacing: 12) {
                layout {
                    VStack(alignment: .leading, spacing: 2) {
                        if snapshot.isSelectedToday {
                            Text(l10n.text("today.loggedEyebrow"))
                                .bakerType(BakerType.foot).foregroundStyle(palette.ink3.color)
                        }
                        HStack(alignment: .lastTextBaseline) {
                            calorieFigure
                            Text(l10n.text("v2.kcal")).bakerType(BakerType.foot).foregroundStyle(palette.ink2.color)
                        }
                        if let reference, reference > 0 {
                            Text(l10n.text("today.referenceOf", values: ["target": formatter.integer(reference)]))
                                .bakerType(BakerType.foot).foregroundStyle(palette.ink3.color)
                        }
                    }
                    if !type.isAccessibilitySize { Spacer() }
                    if t.protein.consumed + t.carbs.consumed + t.fat.consumed > 0 {
                        BakerMacroSquare(protein: t.protein.consumed, carbs: t.carbs.consumed, fat: t.fat.consumed,
                                         undo: undo, seamColor: palette.surfaceCard.color)
                            .frame(width: 68, height: 68).accessibilityHidden(true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let reference, reference > 0 {
                    GeometryReader { track in
                        let fraction = min(1, max(0, t.consumedCalories / Double(reference)))
                        Rectangle().fill(palette.paper2.color)
                            .overlay(alignment: .leading) {
                                Rectangle().fill(palette.ink.color.opacity(0.85)).frame(width: track.size.width * fraction)
                            }
                    }
                    .frame(height: 3).accessibilityHidden(true)
                }
            }
            .padding(BakerSpacing.screen)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(energyLabel)
            .accessibilityValue(reference.flatMap { $0 > 0 ? l10n.text("today.referenceOf", values: ["target": formatter.integer($0)]) : nil } ?? "")
            .accessibilityIdentifier("native-today-logged-stage")
            Divider().padding(.horizontal, BakerSpacing.screen)
            TodayMacroGrid(protein: t.protein.consumed, carbs: t.carbs.consumed, fat: t.fat.consumed,
                           palette: palette, formatter: formatter, l10n: l10n)
                .padding(BakerSpacing.screen)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(l10n.text("fe.macroGrams", values: [
                    "p": formatter.macroAmount(t.protein.consumed), "c": formatter.macroAmount(t.carbs.consumed),
                    "f": formatter.macroAmount(t.fat.consumed)
                ]))
                .accessibilityIdentifier("native-today-macro-summary")
        }
        .bakerGroupCard()
    }

    private func openNutrients() {
        BakerHaptic.selection.fire()
        router.present(.nutrients(day: snapshot.dateString, summary: DayNutrientSummary(meals: snapshot.meals)))
    }

    private var copyDayButton: some View {
        BakerOutlineButton(l10n.text("day.copy")) {
            BakerHaptic.light.fire()
            copying = CopyRequest(time: dayActions.now)
        }
        .accessibilityIdentifier("native-copy-day")
        .id(Self.endID)
    }

    private func delete(_ meal: Meal) {
        Task { deleteFailed = !(await onDelete(meal)) }
    }

    @ViewBuilder private var meals: some View {
        if type.isAccessibilitySize {
            VStack(spacing: 0) {
                ForEach(snapshot.meals, id: \.id) { meal in row(meal).overlay { landingTarget(meal.id) } }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("native-today-meals")
        } else {
            List {
                ForEach(snapshot.meals, id: \.id) { meal in
                    // The row's own height, so a long name wraps in full instead of truncating.
                    row(meal)
                        .fixedSize(horizontal: false, vertical: true)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { rowHeights[meal.id] = $0 }
                        .frame(height: height(of: meal))
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(palette.surfaceCard.color)
                        .listRowSeparator(.hidden)
                        .swipeActions(edge: .leading) {
                            logTodayButton(meal)
                            transferButton(meal, .copy)
                        }
                        .swipeActions {
                            Button(l10n.text("common.delete"), systemImage: "trash", role: .destructive) { delete(meal) }
                            transferButton(meal, .move)
                        }
                }
            }
            .listStyle(.plain)
            .listSectionSeparator(.hidden)
            .environment(\.defaultMinListRowHeight, 0)
            .scrollContentBackground(.hidden)
            // Scroll targets in the field's own scroll view, one per row (the List scrolls nothing itself).
            .background(alignment: .top) {
                VStack(spacing: 0) {
                    ForEach(snapshot.meals, id: \.id) { meal in
                        Color.clear.frame(height: height(of: meal)).overlay { landingTarget(meal.id) }
                    }
                }
                .accessibilityHidden(true)
            }
            .background(palette.surfaceCard.color)
            .listRowSpacing(0)
            .scrollDisabled(true)
            .contentMargins(.vertical, 0, for: .scrollContent)
            .frame(height: snapshot.meals.reduce(CGFloat.zero) { $0 + height(of: $1) })
            .background {
                GeometryReader { proxy in
                    Color.clear.preference(key: TodaySwipeExclusionKey.self,
                                           value: proxy.frame(in: .named(TodaySwipeExclusionKey.space)))
                }
            }
            .accessibilityIdentifier("native-today-meals")
        }
    }

    private func row(_ meal: Meal) -> some View {
        Button {
            BakerHaptic.selection.fire()
            onSelectEntry(meal.id)
        } label: {
            NativeMealRow(meal: meal, palette: palette, formatter: formatter,
                          alignsWithPhotos: snapshot.meals.contains { $0.photoURL != nil })
                .padding(.horizontal, BakerSpacing.screen)
                .mealZoomSource(id: meal.id, namespace: mealZoom)
        }
        .buttonStyle(BakerPressStyle())
        .accessibilityLabel(l10n.text("s3.meal", values: [
            "name": meal.name,
            "count": formatter.calories(meal.totals.calories),
            "time": NativeMealRow.time(meal),
        ]))
        .accessibilityIdentifier("native-today-entry-\(meal.id)")
        .contextMenu {
            logTodayButton(meal)
            transferButton(meal, .copy)
            transferButton(meal, .move)
            Button(l10n.text("feToday.logAgain"), systemImage: "repeat") {
                Task { repeatFailed = !(await onRepeat(meal)) }
            }
            Button(l10n.text("common.delete"), systemImage: "trash", role: .destructive) { delete(meal) }
        }
        .overlay(alignment: .bottom) {
            if meal.id != snapshot.meals.last?.id {
                Rectangle().fill(palette.rule.color).frame(height: 0.5)
                    .padding(.horizontal, BakerSpacing.screen).allowsHitTesting(false)
            }
        }
        .allowsHitTesting(!leavingIDs.contains(meal.id))
    }

    @ViewBuilder private func logTodayButton(_ meal: Meal) -> some View {
        if snapshot.dateString < dayActions.today {
            Button(l10n.text("day.logToday"), systemImage: "plus") {
                guard !loggingToday else { return }
                loggingToday = true
                Task {
                    defer { loggingToday = false }
                    do { try await dayActions.logToday(meal) }
                    catch { copyFailed = true; BakerHaptic.warning.fire() }
                }
            }
            // Pinned so the system green never appears: a mid ink that reads on paper and on the dark page.
            .tint(BakerColors.light.ink3.color)
            .disabled(loggingToday)
        }
    }

    private func transferButton(_ meal: Meal, _ action: DayDestinationSheet.Action) -> some View {
        Button(l10n.text(action == .copy ? "feToday.copy" : "feToday.move"),
               systemImage: action == .copy ? "doc.on.doc" : "calendar") {
            copying = CopyRequest(time: dayActions.now, meal: meal, action: action)
        }
        .tint(BakerColors.light.ink2.color)
    }
}

/// Where Today's meal rows sit, so the root's swipe-to-profile leaves their swipe-to-delete alone.
struct TodaySwipeExclusionKey: PreferenceKey {
    static let space = "today-root"
    static let defaultValue: CGRect = .null
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) { value = value.union(nextValue()) }
}

struct TodayUndoToast: View {
    @Environment(\.colorScheme) private var scheme
    var labelKey: String = ""
    var message: String?
    var offersUndo = true
    var actionTitle: String?
    var buttonID = "native-today-undo"
    var toastID = "native-today-toast"
    var failureKey = "meals.saveFailed"
    var dismissAfter: Duration?
    var onDismiss: (() -> Void)?
    let onUndo: () async -> Bool
    @State private var working = false
    @Environment(\.dynamicTypeSize) private var type
    private static let actionType = BakerTypeToken(face: .sans, size: 17, weight: 400, textStyle: .body, italic: true)
    @State private var failed = false

    var body: some View {
        let palette = scheme == .dark ? BakerColors.dark : BakerColors.light
        let l10n = BakerLocalization()
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 12))
        layout {
            Text(message ?? l10n.text(labelKey)).bakerType(BakerType.body)
                .lineLimit(type.isAccessibilitySize ? nil : 1)
                .fixedSize(horizontal: !type.isAccessibilitySize, vertical: false)
            if offersUndo {
                if !type.isAccessibilitySize { Spacer(minLength: 6) }
                Button {
                    guard !working else { return }
                    working = true
                    Task {
                        failed = !(await onUndo())
                        working = false
                    }
                } label: {
                    Text(actionTitle ?? l10n.text("s3.undo")).bakerType(Self.actionType)
                        .lineLimit(type.isAccessibilitySize ? nil : 1)
                        .fixedSize(horizontal: !type.isAccessibilitySize, vertical: false)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 44)
                        .contentShape(Capsule())
                }
                .buttonStyle(BakerPressStyle())
                .disabled(working)
                .accessibilityIdentifier(buttonID)
            }
        }
        .foregroundStyle(palette.paper.color)
        .padding(.horizontal, 16).padding(.vertical, type.isAccessibilitySize ? 12 : (offersUndo ? 0 : 10))
        // Width first, then the plate, so the ink fills the whole docked width; wrapped AX text gets a rounded slab.
        .frame(maxWidth: .infinity)
        .background(palette.ink.color, in: RoundedRectangle(cornerRadius: type.isAccessibilitySize ? 24 : 999, style: .continuous))
        .shadow(color: .black.opacity(scheme == .dark ? 0 : 0.12), radius: 10, y: 4)
        .padding(.horizontal, BakerSpacing.screen)
        // Keeps the Undo button's own identifier under Today's root identifier.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(toastID)
        .task(id: working || failed) {
            guard let dismissAfter, !working, !failed else { return }
            try? await Task.sleep(for: dismissAfter)
            if !Task.isCancelled { onDismiss?() }
        }
        .alert(l10n.text(failureKey), isPresented: $failed) {
            Button(l10n.text("common.ok"), role: .cancel) {}
        }
    }
}

struct NativeTodayActionTrayV2: View {
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.colorScheme) private var scheme
    let mealZoom: Namespace.ID
    let isToday: Bool
    let card: TodayLiftCard?
    let onCamera: (Bool) -> Void
    let onFood: () -> Void
    let onTraining: () -> Void
    let onWorkout: () -> Void
    private let l10n = BakerLocalization()
    /// Today's dock always reads Training and opens the hub, the workout's home; only a past day names its
    /// workout (name and minutes), which opens that day's session.
    private var shownCard: TodayLiftCard? { isToday ? nil : card }

    var body: some View {
        let p = scheme == .dark ? BakerColors.dark : BakerColors.light
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
        VStack(spacing: 10) {
            Rectangle().fill(p.rule.color).frame(height: 1)
            layout {
                if isToday || card != nil {
                    Button { BakerHaptic.selection.fire(); onTraining() } label: {
                        ViewThatFits(in: .horizontal) {
                            HStack(alignment: .firstTextBaseline, spacing: 6) { trainingLabel }
                            VStack(alignment: .leading, spacing: 2) { trainingLabel }
                        }
                        .padding(.horizontal, 14).frame(minHeight: 44)
                        .background(p.paper2.color, in: Capsule())
                        .overlay { Capsule().strokeBorder(p.rule.color, lineWidth: 0.5) }
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(shownCard.map {
                        l10n.text($0.spokenKey, values: ["name": $0.name, "done": String($0.done), "sets": String($0.sets)])
                    } ?? trainingText("training"))
                    .accessibilityHint(shownCard == nil ? trainingText("openTraining") : shownCard?.isFinished == true ? "" : trainingText("resume"))
                    .accessibilityIdentifier("training-open")
                }
                if !type.isAccessibilitySize { Spacer(minLength: 4) }
                HStack(spacing: 12) {
                    BakerCircleButton(l10n.text("s3.camera"), symbol: "camera") { BakerHaptic.light.fire(); onCamera(false) }
                        .mealZoomSource(id: "camera", namespace: mealZoom)
                        .accessibilityIdentifier("native-today-scan-button")
                        .contextMenu {
                            Button(l10n.text("log.barcodeLabel"), systemImage: "barcode") { BakerHaptic.light.fire(); onCamera(true) }
                                .accessibilityLabel(l10n.text("log.barcodeLabel"))
                                .accessibilityIdentifier("native-today-barcode-button")
                        }
                    BakerCircleButton(l10n.text("s3.log"), symbol: "plus", solid: true) { BakerHaptic.selection.fire(); onFood() }
                        .accessibilityIdentifier(isToday ? "native-today-add-button" : "native-today-past-add")
                        .contextMenu {
                            Button(l10n.text("today.addWorkout"), systemImage: "dumbbell", action: onWorkout)
                        }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, BakerSpacing.screen)
        .frame(maxWidth: .infinity).padding(.bottom, 6)
        .foregroundStyle(p.ink.color).background(p.paper.color)
        // Keeps each control's own identifier under the day's root identifier.
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var trainingLabel: some View {
        let p = scheme == .dark ? BakerColors.dark : BakerColors.light
        Text(shownCard?.name ?? trainingText("training")).bakerType(BakerType.bodyMedium).foregroundStyle(p.ink.color)
        if let card = shownCard {
            Text(l10n.text("feToday.duration", values: ["minutes": String(card.minutes)]))
                .bakerType(BakerType.metadataItalic).monospacedDigit().foregroundStyle(p.ink3.color)
        } else {
            Image(systemName: "chevron.right").imageScale(.small).accessibilityHidden(true)
        }
    }
}

struct TodayBar: ViewModifier {
    let snapshot: TodaySurfaceSnapshot
    let l10n: BakerLocalization
    let onCalendar: () -> Void
    let onProfile: () -> Void
    func body(content: Content) -> some View {
        content
            .navigationTitle(snapshot.dateLabel("EEE, d MMM"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(snapshot.dateLabel("EEE, d MMM")).bakerType(BakerType.navigation)
                        .lineLimit(1).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .accessibilityAddTraits(.isHeader)
                }
                if snapshot.isSelectedToday {
                    ToolbarItem(placement: .topBarLeading) { calendarButton }
                    ToolbarItem(placement: .topBarTrailing) { profileButton }
                }
            }
    }

    private var calendarButton: some View {
        Button(l10n.text("s3.calendar"), systemImage: "calendar") { BakerHaptic.selection.fire(); onCalendar() }
            .accessibilityIdentifier("native-today-date-picker")
    }

    private var profileButton: some View {
        Button(l10n.text("s3.you"), systemImage: "person") { BakerHaptic.selection.fire(); onProfile() }
            .accessibilityIdentifier("native-today-profile-link")
    }
}

/// A failed refresh over a day that is already showing: the meals stay, and one quiet line on paper
/// above them (a top safe-area inset, so it takes its own space) offers Retry. The inset eases in and
/// out with `BakerMotion.listChange` (`todayRetryInset`); under Reduce Motion the day jumps and the line
/// only fades in.
struct TodayRefreshRetry: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false
    let palette: BakerPalette
    let l10n: BakerLocalization
    let retry: () -> Void
    var body: some View {
        Button { BakerHaptic.light.fire(); retry() } label: {
            Text(l10n.text("feToday.refreshFailed")).bakerType(BakerType.metadataItalic)
                .foregroundStyle(palette.ink2.color)
                .multilineTextAlignment(.center)
                .padding(.horizontal, BakerSpacing.screen).padding(.vertical, 6)
                .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .bakerGroupCard().padding(.horizontal, BakerSpacing.screen)
        .opacity(shown || !reduceMotion ? 1 : 0)
        .onAppear { if reduceMotion { withAnimation(BakerMotion.reducedFade) { shown = true } } }
        .transition(.opacity)
        .accessibilityIdentifier("native-today-refresh-retry")
    }
}

extension View {
    /// Today's quiet Retry inset (above): the day eases down and back with the standard list motion;
    /// under Reduce Motion it is a geometry swap.
    func todayRetryInset(_ errored: Bool, reduceMotion: Bool) -> some View {
        animation(reduceMotion ? nil : BakerMotion.listChange, value: errored)
    }
}

struct TodayReadFailure: View {
    let palette: BakerPalette
    let l10n: BakerLocalization
    let retry: () -> Void
    var body: some View {
        BakerCenterField {
            VStack(spacing: 14) {
                Text(l10n.text("feToday.error")).bakerType(BakerType.title)
                    .multilineTextAlignment(.center)
                BakerOutlineButton(l10n.text("feToday.retry"), action: retry)
            }
            .padding(BakerSpacing.screen).bakerGroupCard().padding(.horizontal, BakerSpacing.screen)
        }
        .foregroundStyle(palette.ink.color)
        .accessibilityIdentifier("native-today-error")
    }
}
