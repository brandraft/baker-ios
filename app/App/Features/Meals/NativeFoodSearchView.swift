import SwiftUI
import ImageIO
import BakerNutrition
import BakerLedger

/// The log hub: search, meals to log again, the six ways to log, and the foods you log often.
/// Typing turns it into results (yours first, then the food bank). A + adds a food's usual
/// portion to the meal; a row opens its scale. The meal waits in the bar until Save.
struct NativeFoodSearchView<QuickAdd: View>: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var appEnvironment: BakerAppEnvironment
    @LogPalette private var palette
    @State private var model: FoodLogModel
    @FocusState private var searchFocused: Bool
    @State private var picking: PortionPick?
    @State private var showingBasket = false
    @State private var appliedStage = false
    @State private var pendingPhoto: String?
    @State private var discard = false
    /// The capture surface, open in the mode its tool chose.
    @State private var capture: CaptureMode?
    @Namespace private var captureZoom
    @State private var describing = false
    @State private var creatingFood = false
    @State private var createdFood: Food?
    @State private var editingCustomFood: LedgerFood?
    @State private var quickAdding = false
    @State private var quickPrefill: NewMeal?
    @State private var deletingFood: Food?
    @State private var landedMealID: String?
    @State private var oftenExpanded = false
    @State private var yoursExpanded = false
    /// Focus before a hand-off to the portion sheet, and whether the hand-off finished (P7).
    @State private var searchWasFocused = false
    @State private var handOffFinished = false
    /// "Scan a barcode" and "Create a food": nil when the build has no diary.
    @Environment(\.barcodeLookup) private var barcode

    let fixtureCalories: ((String) -> Double)?
    let reservesAgain: Bool
    /// The day's reference target, nil when there is none (D1).
    let reference: Int?
    let cameraProvider: PhotoAnalysisProvider?
    let initialFood: Food?
    let initialGrams: Double?
    let onCapturedImage: (String, FoodLogMoment) -> Void
    let devStage: FoodSearchStage?
    /// "Describe a meal": nil when the build has no analysis service.
    let describe: NativeDescribeContext?
    let l10n: BakerLocalization
    let formatter: NutritionFormatter
    let quickAdd: (FoodLogModel, NewMeal?) -> QuickAdd
    let onSaved: (Meal) -> Void

    /// A food on its way to the scale: from a row it weighs, from the meal it keeps its portion.
    struct PortionPick: Identifiable {
        let selection: FoodSelection
        let startInGrams: Bool
        let offersSave: Bool
        var id: String { selection.id }
    }

    init(
        model: @autoclosure @escaping () -> FoodLogModel,
        fixtureCalories: ((String) -> Double)?, reference: Int?, reservesAgain: Bool,
        devStage: FoodSearchStage? = nil,
        initialFood: Food? = nil, initialGrams: Double? = nil,
        cameraProvider: PhotoAnalysisProvider? = nil,
        onCapturedImage: @escaping (String, FoodLogMoment) -> Void = { _, _ in },
        describe: NativeDescribeContext? = nil,
        l10n: BakerLocalization,
        formatter: NutritionFormatter,
        @ViewBuilder quickAdd: @escaping (FoodLogModel, NewMeal?) -> QuickAdd,
        onSaved: @escaping (Meal) -> Void
    ) {
        _model = State(wrappedValue: model())
        self.fixtureCalories = fixtureCalories
        self.reference = reference
        self.reservesAgain = reservesAgain
        self.devStage = devStage
        self.initialFood = initialFood
        self.initialGrams = initialGrams
        self.cameraProvider = cameraProvider
        self.onCapturedImage = onCapturedImage
        self.describe = describe
        self.l10n = l10n
        self.formatter = formatter
        self.quickAdd = quickAdd
        self.onSaved = onSaved
    }

    var body: some View {
        ScrollViewReader { proxy in
            searchList
            .id("food-search")
            .accessibilityIdentifier("native-food-search")
            .bakerPaperGround()
            .safeAreaInset(edge: .top, spacing: 0) { searchBar }
            .navigationTitle(l10n.text("feLog.log"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(l10n.text("common.cancel")) {
                        if model.hasDraft { discard = true } else { dismiss() }
                    }
                    .disabled(model.saveState.isLocked || model.isEstimating)
                    .accessibilityIdentifier("native-food-close")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    LogDestinationChip(model: model, l10n: l10n, inToolbar: true)
                        .disabled(landedMealID != nil || model.repeatingID != nil || model.saveState.isEditingLocked)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom, spacing: 0) { bar }
            .sheet(item: $picking) { pick in
                let replacesDraft = model.localDraft?.lines.contains { $0.id == pick.selection.id } == true
                NavigationStack {
                    NativeFoodPortionSheet(initial: pick.selection, startInGrams: pick.startInGrams, l10n: l10n, formatter: formatter,
                                           actionKey: replacesDraft ? "foods.localApply" : "log.add",
                                           onSave: pick.offersSave ? savePortion : nil) { chosen in
                        if replacesDraft { model.replaceDraftLine(id: pick.selection.id, selection: chosen) }
                        else {
                            withAnimation(BakerMotion.resolved(BakerMotion.snap, reduceMotion: reduceMotion)) {
                                model.add(chosen)
                            }
                        }
                        handOffFinished = true
                        picking = nil
                    }
                }
                .dynamicTypeSize(dynamicTypeSize)
                .disabled(model.saveState.isSaving)
                .interactiveDismissDisabled(model.saveState.isSaving)
                .presentationDragIndicator(.visible)
                .presentationDetents(dynamicTypeSize.isAccessibilitySize ? [.large] : [.fraction(pick.offersSave ? 0.92 : 0.84), .large])
            }
            .onChange(of: picking?.id) { old, new in
                if old == nil, new != nil { handOff(opened: true) } else if new == nil { handOff(opened: false) }
            }
            .onChange(of: showingBasket) { _, open in handOff(opened: open) }
            .sheet(isPresented: $showingBasket) {
                NavigationStack {
                    NativeFoodBasketView(model: model, dayCalories: fixtureCalories?(model.destinationDay) ?? model.destinationCalories, reference: reference,
                                         l10n: l10n, formatter: formatter, onSave: save)
                }
                .presentationDragIndicator(.visible)
                .presentationDetents([.large])
            }
            .fullScreenCover(item: $capture) { mode in
                NativeCaptureSurface(
                    entry: .hub(mode), canReadPackets: barcode != nil, l10n: l10n, formatter: formatter, contentColorScheme: colorScheme,
                    provider: cameraProvider, fixture: NativeCaptureFixture.logPhoto ?? devStage.flatMap(NativeCaptureFixture.route(stage:)),
                    onCancel: { capture = nil },
                    onManualEntry: { capture = nil },
                    onCapturedImage: { uri in
                        capture = nil
                        if model.hasDraft { pendingPhoto = uri }
                        else { onCapturedImage(uri, model.moment) }
                    },
                    onFood: { food, grams in chose(food, grams: grams) }
                )
                .mealZoomDestination(id: "capture-\(mode.rawValue)", namespace: captureZoom)
                // A cover or sheet doesn't inherit a dev text size override; on a phone this is the system size.
                .dynamicTypeSize(dynamicTypeSize)
            }
            .navigationDestination(isPresented: $describing) {
                if let describe {
                    NativeDescribeMealView(
                        initialText: describeInitialText, model: model, context: describe,
                        devAnalysis: devStage == .describeReview ? ScanDevFixtures.describeAnalysis(provider: describe.provider) : nil,
                        l10n: l10n, formatter: formatter, onAdded: {
                            BakerHaptic.success.fire()
                            describing = false
                            showingBasket = true
                        }
                    )
                }
            }
            .onChange(of: quickAdding) { _, open in handOff(opened: open) }
            .sheet(isPresented: $quickAdding) {
                NavigationStack { quickAdd(model, quickPrefill).environment(model) }
                    .presentationDragIndicator(.visible)
                    .presentationDetents([.large])
            }
            .sheet(isPresented: $creatingFood, onDismiss: {
                if let food = createdFood { createdFood = nil; chose(food) }
            }) {
                if let barcode {
                    NavigationStack {
                        NativeCustomFoodForm(
                            draft: devStage == .labelScan ? CustomFoodDraft(barcode: devStage?.devBarcode.flatMap { GTIN(entered: $0) }) : CustomFoodDraft(name: model.newFoodName),
                            title: l10n.text("log.newFood"),
                            devLabelLines: devStage == .labelScan ? FoodFactsDevFixtures.usLabelLines : nil,
                            l10n: l10n, save: { try await barcode.save($0) }, onFood: { food in
                                createdFood = food
                                creatingFood = false
                            }
                        )
                    }
                }
            }
            .sheet(item: $editingCustomFood) { food in
                if let barcode {
                    NavigationStack {
                        NativeCustomFoodForm(draft: CustomFoodDraft(editing: food), title: l10n.text("library.editFood"),
                            l10n: l10n, save: { draft in
                                let saved = try await barcode.save(draft)
                                await model.reload()
                                return saved
                            }, onFood: { _ in editingCustomFood = nil }, onClose: { editingCustomFood = nil })
                    }
                    .presentationDragIndicator(.visible)
                    .dynamicTypeSize(dynamicTypeSize)
                }
            }
            .alert(l10n.text("camera.replaceDraftTitle"), isPresented: Binding(get: { pendingPhoto != nil }, set: { if !$0 { pendingPhoto = nil } })) {
                Button(l10n.text("camera.usePhoto"), role: .destructive) {
                    if let uri = pendingPhoto { pendingPhoto = nil; onCapturedImage(uri, model.moment) }
                }
                Button(l10n.text("common.keepEditing"), role: .cancel) { pendingPhoto = nil }
            } message: { Text(l10n.text("camera.replaceDraftBody")) }
            .alert(l10n.text("foods.deleteTitle"), isPresented: Binding(
                get: { deletingFood != nil }, set: { if !$0 { deletingFood = nil } }
            ), presenting: deletingFood) { food in
                Button(l10n.text("common.delete"), role: .destructive) {
                    BakerHaptic.warning.fire()
                    Task { await model.delete(food) }
                }
                .accessibilityIdentifier("native-food-delete-confirm")
                Button(l10n.text("common.cancel"), role: .cancel) {}
            } message: { food in
                Text(l10n.text("foods.deleteMessage", values: ["name": food.name]))
            }
            .alert(l10n.text("common.discardChanges"), isPresented: $discard) {
                Button(l10n.text("common.discard"), role: .destructive) { dismiss() }
                Button(l10n.text("common.keepEditing"), role: .cancel) {}
            }
            .bakerDraftGuard(isDirty: model.hasDraft, isBusy: model.saveState.isLocked)
            .task {
                if !appliedStage, barcode != nil, devStage == .labelScan || devStage == .labelRead {
                    applyDevStage()
                }
                #if DEBUG
                if DevRouteGate.isEnabled, CommandLine.arguments.contains("-slowLogLibrary") {
                    try? await Task.sleep(for: .seconds(3))
                    guard !Task.isCancelled else { return }
                }
                #endif
                await model.load()
                applyDevStage()
                if DevRouteGate.isEnabled, DevAccessibilityOptions.parse(CommandLine.arguments).scrollAnchor == .bottom {
                    try? await Task.sleep(for: .milliseconds(400))
                    proxy.scrollTo(model.localDraft == nil ? "food-proof-bottom" : "food-draft-row", anchor: .bottom)
                }
            }
        }
    }

    private var searchList: some View {
        List {
            if model.deletionFailed {
                Text(l10n.text("foods.deleteFailed")).bakerType(BakerType.foot).foregroundStyle(palette.ink.color)
                    .padding(.horizontal, BakerSpacing.screen).padding(.top, 8).logPlainRow()
            }
            if !model.isSearching {
                hub
            }
            content
            if DevRouteGate.isEnabled, DevAccessibilityOptions.parse(CommandLine.arguments).scrollAnchor == .bottom {
                Color.clear.frame(height: 1).id("food-proof-bottom").logPlainRow()
            }
            Color.clear.frame(height: 12).logPlainRow()
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 0)
    }

    // MARK: - Top

    /// The search field stays in reach as results scroll.
    private var searchBar: some View {
        BakerSearchField(l10n.text(model.basket.isEmpty ? "log.searchFood" : "log.addAnother"),
                         text: $model.query, focused: $searchFocused, identifier: "native-food-query")
        .disabled(model.isEstimating || model.saveState.isEditingLocked || model.repeatingID != nil && !model.repeatFailed)
        .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 10)
        .background {
            palette.background.color
                .ignoresSafeArea()
                .overlay(alignment: .bottom) {
                    LinearGradient(colors: [palette.background.color, .clear], startPoint: .top, endPoint: .bottom)
                        .frame(height: 8).offset(y: 8)
                }
        }
    }

    // MARK: - Hub

    @ViewBuilder
    private var hub: some View {
        tools.logPlainRow()
        if reservesAgain && model.loadState == .loading {
            LogSectionHeader(title: l10n.text("log.again")).hidden().logPlainRow()
            Color.clear.frame(height: tileMinHeight + 6).accessibilityHidden(true).logPlainRow()
        }
        if !model.recentMeals.isEmpty {
            LogSectionHeader(title: l10n.text("log.again")).logPlainRow()
            if dynamicTypeSize.isAccessibilitySize {
                // Large text: one meal a row, so a name wraps in full instead of being cut by a tile.
                ForEach(Array(model.recentMeals.enumerated()), id: \.element.id) { index, meal in
                    againRow(meal).logGroupRow(isFirst: index == 0, isLast: index == model.recentMeals.count - 1)
                }
            } else {
                ScrollView(.horizontal) {
                    // Tiles size to their content (photo strip + two-line name) and share the tallest height.
                    HStack(alignment: .top, spacing: 10) {
                        ForEach(model.recentMeals) { meal in againTile(meal) }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, BakerSpacing.screen).padding(.top, 2).padding(.bottom, 4)
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.viewAligned)
                .scrollIndicators(.hidden)
                .logPlainRow()
            }
            if model.repeatFailed {
                Text(l10n.text("meals.saveUncertain")).bakerType(BakerType.foot).foregroundStyle(palette.ink.color)
                    .padding(.horizontal, BakerSpacing.screen).padding(.top, 8).logPlainRow()
            }
        }
    }

    @State private var tileImages: [URL: UIImage] = [:]

    private nonisolated static func tileImage(_ url: URL) -> UIImage? {
        if url.scheme == "asset", let name = url.host { return UIImage(named: name) }
        guard url.isFileURL, let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 720,
            kCGImageSourceShouldCacheImmediately: true]
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: thumbnail)
    }

    /// Logs a meal again: the tile shows its check, then the Log sheet closes and the meal lands on Today.
    private func logAgain(_ meal: Meal) {
        guard landedMealID == nil else { return }
        withAnimation(BakerMotion.resolved(BakerMotion.snap, reduceMotion: reduceMotion)) { landedMealID = meal.id }
        Task {
            try? await Task.sleep(for: .milliseconds(260))
            if let saved = await model.repeatMeal(meal) {
                BakerHaptic.success.fire()
                onSaved(saved)
            } else {
                BakerHaptic.warning.fire()
                withAnimation(BakerMotion.resolved(BakerMotion.snap, reduceMotion: reduceMotion)) {
                    landedMealID = nil
                }
            }
        }
    }

    private func againDisabled(_ meal: Meal) -> Bool {
        model.hasDraft || landedMealID != nil && landedMealID != meal.id || model.repeatingID != nil && !(model.repeatFailed && model.repeatingID == meal.id)
    }

    /// Typed meals have no thumbnail.
    private func againPicture(_ meal: Meal, side: CGFloat) -> some View {
        Group {
            if let photo = meal.photoURL.flatMap({ tileImages[$0] }) {
                Image(uiImage: photo).resizable().scaledToFill().frame(width: side, height: side)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .accessibilityHidden(true)
            }
        }
    }

    /// Large text: a meal to log again as a row (picture, the whole name, calories, +).
    private func againRow(_ meal: Meal) -> some View {
        let landed = landedMealID == meal.id
        return Button { logAgain(meal) } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .center, spacing: 12) {
                    againPicture(meal, side: 56)
                    Spacer(minLength: 8)
                    Image(systemName: landed ? "checkmark" : "plus").font(.system(size: 15, weight: .bold))
                        .foregroundStyle(landed ? palette.paper.color : palette.ink.color)
                        .frame(width: 44, height: 44)
                        .background(landed ? palette.ink.color : palette.paper2.color, in: Circle())
                }
                Text(meal.name).bakerType(BakerType.bodyMedium).foregroundStyle(palette.textPrimary.color)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)
                Text(l10n.text("log.kcalValue", values: ["calories": formatter.calories(meal.totals.calories)]))
                    .bakerType(BakerType.foot).monospacedDigit()
                    .foregroundStyle(palette.textPrimary.color)
            }
            .padding(.vertical, 12)
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(BakerPressStyle())
        .opacity(model.hasDraft ? 0.5 : 1)
        .disabled(againDisabled(meal))
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(l10n.text("log.againLabel", values: ["name": meal.name, "calories": formatter.calories(meal.totals.calories)]))
        .contextMenu { editAndRepeatButton(meal) }
        .task(id: meal.photoURL) { await loadTileImage(meal) }
        .accessibilityIdentifier("native-log-again-\(meal.id)")
    }

    private func editAndRepeatButton(_ meal: Meal) -> some View {
        Button(l10n.text("rep.editAndRepeat"), systemImage: "pencil") {
            guard model.editAndRepeat(meal) else { return }
            if model.basket.isEmpty {
                quickPrefill = NewMeal(prefilling: meal)
                quickAdding = true
            }
        }
        .disabled(model.hasDraft || landedMealID != nil || model.repeatingID != nil)
    }

    private func loadTileImage(_ meal: Meal) async {
        guard let url = meal.photoURL, tileImages[url] == nil else { return }
        let image = await Task.detached(priority: .utility) { Self.tileImage(url) }.value
        if !Task.isCancelled { tileImages[url] = image }
    }

    /// `.log-tile`: a meal as its photo; one tap logs it again.
    private func againTile(_ meal: Meal) -> some View {
        let photo = meal.photoURL.flatMap { tileImages[$0] }
        let landed = landedMealID == meal.id
        return Menu { editAndRepeatButton(meal) } label: {
            VStack(alignment: .leading, spacing: 6) {
                if let photo {
                    Image(uiImage: photo).resizable().scaledToFill()
                        .frame(width: tileWidth - 20, height: 36).clipped().accessibilityHidden(true)
                }
                Text(meal.name).bakerType(BakerType.bodyMedium)
                    .lineLimit(2).multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                HStack {
                    Text(l10n.text("log.kcalValue", values: ["calories": formatter.calories(meal.totals.calories)]))
                        .bakerType(BakerType.foot).monospacedDigit().foregroundStyle(palette.ink2.color)
                    Spacer()
                    Image(systemName: landed ? "checkmark" : "plus").imageScale(.small)
                        .frame(width: 28, height: 28).background(palette.paper2.color, in: Circle())
                }
            }
            .foregroundStyle(palette.ink.color)
            .padding(10).frame(width: tileWidth, alignment: .leading)
            .frame(minHeight: tileMinHeight, maxHeight: .infinity, alignment: .topLeading)
            .bakerGroupCard()
        } primaryAction: { logAgain(meal) }
        .menuIndicator(.hidden)
        .buttonStyle(BakerPressStyle())
        .opacity(model.hasDraft ? 0.5 : 1)
        .disabled(againDisabled(meal))
        .accessibilityLabel(l10n.text("log.againLabel", values: ["name": meal.name, "calories": formatter.calories(meal.totals.calories)]))
        .task(id: meal.photoURL) { await loadTileImage(meal) }
        .accessibilityIdentifier("native-log-again-\(meal.id)")
    }

    private let tileWidth: CGFloat = 146
    private let tileMinHeight: CGFloat = 112

    /// Camera entry points and manual tools stay above the recent meals.
    @ViewBuilder
    private var tools: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8, alignment: .top), count: 2), spacing: 8) {
                    tool("log.photo", "camera", "log.photoLabel", "native-food-camera", zoom: .photo) { openCapture(.photo) }
                    if barcode != nil {
                        tool("customFood.barcode", "barcode", "log.barcodeLabel", "native-food-barcode", zoom: .barcode) { openCapture(.barcode) }
                    }
                    if describe != nil {
                        tool("log.describe", "text.bubble", "log.describeLabel", "native-food-describe") { describing = true }
                    }
                    tool("foods.quickAdd", "number", "log.quickAddLabel", "native-food-quick-add") { quickPrefill = nil; quickAdding = true }
                    if barcode != nil {
                        tool("log.newFood", "square.and.pencil", "log.newFoodLabel", "native-food-create") { creatingFood = true }
                    }
                }
            } else {
                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        tool("log.photo", "camera", "log.photoLabel", "native-food-camera", zoom: .photo) { openCapture(.photo) }
                        if barcode != nil {
                            tool("customFood.barcode", "barcode", "log.barcodeLabel", "native-food-barcode", zoom: .barcode) { openCapture(.barcode) }
                        }
                        if describe != nil {
                            tool("log.describe", "text.bubble", "log.describeLabel", "native-food-describe") { describing = true }
                        }
                    }
                    HStack(spacing: 8) {
                        tool("foods.quickAdd", "number", "log.quickAddLabel", "native-food-quick-add") { quickPrefill = nil; quickAdding = true }
                        if barcode != nil {
                            tool("log.newFood", "square.and.pencil", "log.newFoodLabel", "native-food-create") { creatingFood = true }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, BakerSpacing.screen).padding(.vertical, 8)
    }

    /// Opens the one camera in `mode`. The session starts at the tap, in parallel with the zoom.
    private func openCapture(_ mode: CaptureMode) {
        if !NativeScannerFixture.isActive { NativeCaptureSession.shared.open() }
        capture = mode
    }

    private func tool(_ title: String, _ symbol: String, _ label: String, _ id: String, zoom: CaptureMode? = nil,
                      action: @escaping () -> Void) -> some View {
        Button {
            searchFocused = false
            BakerHaptic.light.fire()
            action()
        } label: {
            VStack(spacing: 6) {
                let icon = Image(systemName: symbol).font(.system(size: 21, weight: .regular))
                    .foregroundStyle(palette.ink.color)
                    .frame(width: 36, height: 28)
                // Only the camera tools are zoom sources: the camera opens out of them.
                if let zoom {
                    icon.mealZoomSource(id: "capture-\(zoom.rawValue)", namespace: captureZoom)
                } else {
                    icon
                }
                Text(l10n.text(title)).bakerType(BakerType.cap).foregroundStyle(palette.textSecondary.color)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.center)
            }
            .padding(8).frame(maxWidth: .infinity, minHeight: 68)
            .logCard(palette, radius: 12)
        }
        .buttonStyle(BakerPressStyle())
        .disabled(model.isEstimating || model.saveState.isEditingLocked)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(l10n.text(label))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier(id)
    }

    // MARK: - Lists

    @ViewBuilder
    private var content: some View {
        switch model.loadState {
        case .loading:
            HStack(spacing: 10) {
                ProgressView()
                Text(l10n.text("foods.loading")).bakerType(BakerType.sub).foregroundStyle(palette.textSecondary.color)
            }
            .frame(maxWidth: .infinity).padding(.top, 40).logPlainRow()
        case .failed:
            VStack(spacing: 14) {
                Label(l10n.text("foods.loadFailed"), systemImage: "exclamationmark.circle")
                    .bakerType(BakerType.sub).foregroundStyle(palette.textSecondary.color)
                BakerActionButton(l10n.text("common.retry"), role: .secondary, size: .compact, systemImage: "arrow.clockwise") {
                    Task { await model.load() }
                }
            }
            .frame(maxWidth: .infinity).padding(.top, 40).logPlainRow()
        case .ready:
            if model.isSearching {
                results
            } else {
                if model.recentMeals.isEmpty && model.recents.isEmpty && model.customFoods.isEmpty {
                    emptyHub.logPlainRow()
                }
                if !model.recents.isEmpty {
                    LogCollapsibleSectionHeader(
                        title: l10n.text("log.often"),
                        count: formatter.integer(model.recents.count),
                        isExpanded: $oftenExpanded,
                        l10n: l10n,
                        identifier: "native-log-section-often"
                    )
                    .logPlainRow()
                    if oftenExpanded {
                        rows(model.recents, sharedBasis: false)
                    }
                }
                if !model.yours.isEmpty {
                    LogCollapsibleSectionHeader(
                        title: l10n.text("log.yours"),
                        systemImage: "person",
                        count: formatter.integer(model.yours.count),
                        isExpanded: $yoursExpanded,
                        l10n: l10n,
                        identifier: "native-log-section-yours"
                    )
                    .logPlainRow()
                    if yoursExpanded {
                        rows(model.yours, sharedBasis: false)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var results: some View {
        if model.results.isEmpty {
            otherWays(top: 40, showsNoMatch: true).logPlainRow()
        } else {
            let custom = model.ownResults.filter { model.customDefinition(id: $0.food.id) != nil }
            let bank = model.bankResults
            let commonBasis = FoodLogModel.hasHundredGramBasis(bank)
            if let fix = correction {
                Text(commonBasis ? l10n.text("feLog.correctionBasis", values: ["food": fix]) : l10n.text("log.showing") + " “" + fix + "”")
                    .bakerType(BakerType.sub).foregroundStyle(palette.textSecondary.color)
                    .padding(.horizontal, BakerSpacing.screen + 4).padding(.top, 2)
                    .accessibilityAddTraits(.updatesFrequently)
                    .logPlainRow()
            }
            if !custom.isEmpty {
                LogSectionHeader(title: l10n.text("log.yours"), systemImage: "person").logPlainRow()
                rows(custom, sharedBasis: false)
            }
            if !bank.isEmpty {
                LogSectionHeader(title: l10n.text(commonBasis && correction == nil ? "barcode.per100g" : "v2.foodBank"),
                                 trailing: l10n.text("log.resultCount", values: ["shown": formatter.integer(model.bankMatchCount), "total": formatter.integer(model.bankFoodCount)]))
                    .logPlainRow()
                rows(bank, sharedBasis: commonBasis)
            }
        }
    }

    /// Reference 21/22 pins `Create "<query>"` under the results, so it never sits past every food-bank row.
    private var pinsCreate: Bool {
        barcode != nil && model.loadState == .ready && model.isSearching && !model.results.isEmpty
    }

    private var createLink: some View {
        Button { creatingFood = true } label: {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(l10n.text("feLog.create", values: ["name": model.query])).lineLimit(1).truncationMode(.middle)
                Text("›").accessibilityHidden(true)
            }
            .bakerType(BakerType.metadataItalic)
            .foregroundStyle(palette.textSecondary.color)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(BakerPressStyle())
        .accessibilityIdentifier("native-food-create")
        .padding(.horizontal, BakerSpacing.screen + 4)
        .overlay(alignment: .top) { NativeScanHairline(inset: BakerSpacing.screen + 4, palette: palette) }
    }

    /// The query as the search read it, when a word only matched by its spelling fix.
    private var correction: String? {
        LogSearchText.correction(query: model.query, topName: model.results.first?.food.name)
    }

    private var highlightTokens: [String] {
        FoodSearchText.tokens(correction ?? model.query)
    }

    /// The food bank stays searchable before the first diary entry.
    private var emptyHub: some View {
        VStack(spacing: 14) {
            Text(l10n.text("p7.hubEmpty"))
                .bakerType(BakerType.sub).foregroundStyle(palette.ink2.color)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(BakerSpacing.screen).bakerGroupCard().padding(BakerSpacing.screen)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("native-food-hub-empty")
    }

    /// Continue with the original words when search has no match.
    private func otherWays(top: CGFloat, showsNoMatch: Bool = false) -> some View {
        VStack(spacing: 14) {
            if showsNoMatch {
                Text(l10n.text("log.noMatch")).bakerType(BakerType.section)
            }
            let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
            layout {
                if describe != nil {
                    BakerActionButton(l10n.text("log.describeIt"), role: .secondary, size: .compact, systemImage: "text.bubble") { describing = true }
                        .accessibilityIdentifier("native-food-describe")
                }
                if barcode != nil {
                    BakerActionButton(l10n.text("log.newFood"), role: .secondary, size: .compact, systemImage: "square.and.pencil") {
                        creatingFood = true
                    }
                    .accessibilityIdentifier("native-food-create")
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, BakerSpacing.screen).padding(.top, top)
    }

    @ViewBuilder
    private func rows(_ list: [FoodSearchResult], sharedBasis: Bool) -> some View {
        ForEach(Array(list.enumerated()), id: \.element.food.id) { index, result in
            foodRow(result, sharedBasis: sharedBasis)
                .logGroupRow(isFirst: index == 0, isLast: index == list.count - 1)
        }
    }

    private func foodRow(_ result: FoodSearchResult, sharedBasis: Bool) -> some View {
        let selection = FoodSelection.remembered(result.lastServing, of: result.food)
        let detail = FoodServingText.detail(label: selection.portion.label, quantity: selection.quantity,
                                            grams: selection.grams, formatter: formatter)
        let calories = formatter.calories(selection.totals.calories)
        return LogFoodRow(
            name: highlighted(result.food.name), detail: sharedBasis ? "" : detail, calories: calories,
            lineLimit: model.isSearching ? 2 : 1,
            openLabel: l10n.text("foods.chooseNamed", values: ["name": result.food.name, "serving": detail, "calories": calories]),
            identifier: "native-food-row-\(result.food.id)",
            addLabel: l10n.text("log.addNamed", values: ["serving": detail, "name": result.food.name]),
            onOpen: { openPortion(selection, startInGrams: true) },
            onAdd: { add(selection) }
        )
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if model.canDelete(result.food) {
                Button(l10n.text("common.delete"), role: .destructive) { deletingFood = result.food }
            }
        }
        .contextMenu {
            if barcode != nil, let food = model.customDefinition(id: result.food.id) {
                Button(l10n.text("v2.edit"), systemImage: "pencil") { editingCustomFood = food }
            }
            if model.canDelete(result.food) {
                Button(l10n.text("common.delete"), systemImage: "trash", role: .destructive) { deletingFood = result.food }
            }
        }
    }

    private func highlighted(_ name: String) -> AttributedString {
        var text = AttributedString(name)
        guard model.isSearching else { return text }
        for range in LogSearchText.highlights(in: name, tokens: highlightTokens) {
            if let lower = AttributedString.Index(range.lowerBound, within: text), let upper = AttributedString.Index(range.upperBound, within: text) {
                text[lower..<upper].inlinePresentationIntent = .stronglyEmphasized
            }
        }
        return text
    }

    private func add(_ selection: FoodSelection) {
        guard !model.saveState.isEditingLocked else { return }
        model.add(selection)
    }

    // MARK: - Describe

    private var describeInitialText: String {
        #if DEBUG
        if DevRouteGate.isEnabled, CommandLine.arguments.contains("-emptyDescribe") { return "" }
        #endif
        switch devStage {
        case .describe?, .describePartReview?: return ScanDevFixtures.describeMealText
        case .describeReview?: return ScanDevFixtures.describeText
        default: return model.query.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    /// A food from a barcode, a label or the form: back to the search with its portion picker open.
    private func chose(_ food: Food, grams: Double? = nil) {
        capture = nil
        creatingFood = false
        Task {
            await model.reload()
            acceptFood(food, confirmedGrams: grams)
        }
    }

    private func openPortion(_ selection: FoodSelection, startInGrams: Bool) {
        picking = PortionPick(selection: selection, startInGrams: startInGrams, offersSave: model.canSaveSingleFood)
    }

    private func acceptFood(_ food: Food, confirmedGrams: Double?) {
        if let confirmedGrams {
            model.stageConfirmedProduct(food, grams: confirmedGrams)
        } else {
            let choice = model.draftChoice(for: food)
            openPortion(choice ?? .defaultSelection(of: food), startInGrams: choice == nil)
        }
    }

    // MARK: - Basket

    private var bar: some View {
        VStack(spacing: 6) {
            if pinsCreate { createLink }
            if !model.basket.isEmpty { basketBar }
        }
        .background {
            // Solid under the pinned link, so rows never show through its text; the bar alone fades in.
            if pinsCreate {
                palette.background.color.ignoresSafeArea()
            }
        }
        // The basket bar sits on solid paper; its fade is drawn above it, never behind the pill.
        .modifier(BasketFooterGround(palette: palette, on: !pinsCreate && !model.basket.isEmpty))
    }

    private var basketBar: some View {
        VStack(spacing: 6) {
            if model.saveState.errorKey != nil {
                Text(l10n.text("meals.saveUncertain")).bakerType(BakerType.foot).foregroundStyle(palette.ink.color)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, BakerSpacing.screen)
            }
            LogBasketBar(
                lines: model.basket, calories: model.basketTotals.calories,
                accessibilityLabel: l10n.text("log.barLabel", values: ["foods": foodCount, "calories": formatter.calories(model.basketTotals.calories)]),
                saveTitle: l10n.text("common.save"), canSave: model.canSave, saving: model.saveState.isSaving,
                formatter: formatter, l10n: l10n,
                onOpen: { showingBasket = true },
                onSave: { Task { await save() } }
            )
        }
        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
    }

    private var foodCount: String {
        model.basket.count == 1 ? l10n.text("log.foodsOne") : l10n.text("log.foods", values: ["count": formatter.integer(model.basket.count)])
    }

    @MainActor
    /// A sheet over search takes the keyboard with it; the field gets it back by `LogFocusPolicy`.
    /// A save dismisses the whole Log sheet, so only a portion's Add finishes a hand-off here.
    private func handOff(opened: Bool) {
        if opened {
            searchWasFocused = searchFocused
            handOffFinished = false
            searchFocused = false
        } else {
            searchFocused = LogFocusPolicy.refocusSearch(after: handOffFinished ? .finished : .cancelled, wasTyping: searchWasFocused)
        }
    }

    private func savePortion(_ selection: FoodSelection) {
        Task {
            let meal = await model.saveSingleFood(selection)
            if meal == nil, model.saveState.errorKey != nil {
                handOffFinished = true
                picking = nil
            }
            completedSave(meal)
        }
    }

    private func save() async {
        completedSave(await model.save())
    }

    private func saveDraft() async {
        #if DEBUG
        completedSave(await DevRuntimeSupport.saveDraft(model))
        #else
        completedSave(await model.saveDraft())
        #endif
    }

    private func completedSave(_ saved: Meal?) {
        guard let meal = saved else {
            BakerHaptic.warning.fire()
            return
        }
        BakerHaptic.success.fire()
        // One motion: Today dismisses the whole Log sheet and the basket goes down inside it.
        onSaved(meal)
    }

    // MARK: - Dev routes

    private func applyDevStage() {
        guard !appliedStage else { return }
        appliedStage = true
        if let initialFood { acceptFood(initialFood, confirmedGrams: initialGrams) }
        guard let devStage else {
            searchFocused = false
            return
        }
        switch devStage {
        case .recipes, .recipeEditor:
            searchFocused = false
        case .recents:
            searchFocused = false
        case .typo: model.query = "ryce"
        case .localList, .localEdit, .localPortion: model.query = "2 scrambled eggs and toast with butter"
        case .reviewedList:
            model.query = "a bowl of oatmeal with honey and a banana"
            if let gap = model.localDraft?.gap, let food = model.topMatch("oatmeal")?.food, model.beginEstimate(gap) {
                var analysis = ScanDevFixtures.describeAnalysis(provider: describe?.provider ?? .apple)
                analysis.text = gap.text
                analysis.items = [PerceivedItem(description: "oatmeal", grams: 180, confidence: 0.8)]
                let item = ScanReviewItem(id: "fixture-gap", perceived: analysis.items[0], candidates: [food],
                    selection: ScanReviewMatcher.selection(of: food, grams: 180, id: "fixture-gap"))
                model.acceptEstimate([item], analysis: analysis, replacing: gap.id)
            }
        case .vagueList, .noProvider, .gapReview: model.query = "a bowl of oatmeal with honey and a banana"
        case .cameraDraft:
            if let selection = model.topMatch("banana") { model.add(selection) }
            pendingPhoto = "asset://ChickenKabsaFixture"
        case .cameraPlate, .cameraDetected: capture = .photo
        case .typeNumber: capture = barcode != nil ? .barcode : nil
        case .results:
            model.query = FoodSearchDevFixtures.resultsQuery
        case .portion:
            if var selection = model.topMatch(FoodSearchDevFixtures.portionQuery) {
                #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("-zeroPortion") { selection.quantity = 0 }
                #endif
                openPortion(selection, startInGrams: true)
            }
        case .basket, .basketReview, .basketCrossing:
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-emptyBasket") { showingBasket = true; return }
            #endif
            for line in devStage == .basketCrossing ? FoodSearchDevFixtures.crossingBasket : FoodSearchDevFixtures.basket {
                if let selection = model.topMatch(line.query, portion: line.portion, quantity: line.quantity) {
                    model.add(selection)
                }
            }
            showingBasket = devStage == .basketReview || devStage == .basketCrossing
        case .describe, .describeReview, .describePartReview:
            describing = describe != nil
        case .barcode, .barcodeScan, .barcodeFound, .barcodeNotFound:
            capture = barcode != nil ? .barcode : nil
        case .labelRead:
            capture = barcode != nil ? .label : nil
        case .labelScan, .createFood:
            creatingFood = barcode != nil
        }
    }
}

/// A shared destination for the hub and Quick add, including itemless repeats.
struct LogDestinationChip: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @LogPalette private var palette
    @State private var choosingDate = false
    let model: FoodLogModel
    let l10n: BakerLocalization
    var identifier = "native-food-destination"
    var inToolbar = false

    private func choose(_ day: String) {
        guard day != model.destinationDay else { return }
        model.selectDay(day)
        BakerHaptic.selection.fire()
    }

    var body: some View {
        Menu {
            Button(l10n.text("history.today")) { choose(model.today) }
            if let yesterday = YouDates.adding(-1, to: model.today) {
                Button(l10n.text("history.yesterday")) { choose(yesterday) }
            }
            Button(l10n.text("rep.pickDay"), systemImage: "calendar") { choosingDate = true }
        } label: {
            HStack(spacing: 4) {
                Text(FoodLogMoment.label(model.destinationDay, today: model.today, l10n: l10n))
                    .bakerType(BakerType.sub)
                Image(systemName: "chevron.down").font(.caption2)
            }
            .foregroundStyle(palette.textPrimary.color)
            .padding(.horizontal, 10).frame(minHeight: 44)
            .background(inToolbar ? Color.clear : palette.fill.color, in: Capsule())
        }
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityIdentifier(identifier)
        .sheet(isPresented: $choosingDate) {
            if let current = YouDates.date(model.destinationDay), let today = YouDates.date(model.today) {
                ScrollView {
                    DatePicker(l10n.text("rep.pickDay"), selection: Binding(get: { current }, set: {
                        choose(YouDates.string($0))
                        choosingDate = false
                    }), in: ...today, displayedComponents: .date)
                    .datePickerStyle(.graphical)
                }
                .tint(palette.ink.color)
                .environment(\.calendar, YouDates.calendar)
                .presentationBackground(palette.background.color)
                .dynamicTypeSize(dynamicTypeSize)
                .environment(\.timeZone, YouDates.calendar.timeZone)
                .padding().presentationDragIndicator(.visible)
                .presentationDetents(dynamicTypeSize.isAccessibilitySize ? [.large] : [.medium, .large])
            }
        }
    }
}

private struct BasketFooterGround: ViewModifier {
    let palette: BakerPalette
    let on: Bool
    func body(content: Content) -> some View {
        if on { content.bakerFooterGround(palette) } else { content }
    }
}
