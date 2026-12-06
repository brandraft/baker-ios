import SwiftUI
import BakerNutrition

/// The review's two item sheets. Choose food: the model's words on top, the food bank's best
/// matches below, a search of the whole bank, its label and removal (in add mode, only the
/// search). Weigh: one food on the scale, with the model's guess left as a ghost tick. In the
/// review, changes apply to the review; on a saved meal's page, each is written to the diary.
struct NativeScanItemSheet: View {
    @Environment(\.dismiss) private var dismiss

    let model: any ScanItemEditing
    let target: ScanReviewItemTarget
    let imageURI: String?
    let regions: [Int: ScanPhotoRegion]
    /// A saved meal's items keep no place in the photo: their thumbs show the whole photo.
    var wholePhotoThumbs = false
    let l10n: BakerLocalization
    let formatter: NutritionFormatter
    let onRemoved: () -> Void
    /// Weigh's "Change food": the review reopens this item in Choose food.
    let onChangeFood: (String) -> Void

    var body: some View {
        NavigationStack {
            content.navigationBarTitleDisplayMode(.inline)
        }
    }

    @ViewBuilder
    private var content: some View {
        switch target {
        case .weigh(let id):
            if let item = model.item(id: id), item.selection != nil {
                NativeScanWeighSheet(model: model, item: item, region: region(of: item), imageURI: imageURI,
                                     l10n: l10n, formatter: formatter, onRemoved: { removed(id) },
                                     onChangeFood: { dismiss(); onChangeFood(id) })
            }
        case .item(let id):
            if let item = model.item(id: id) {
                NativeScanChooseSheet(model: model, item: item, region: region(of: item), imageURI: imageURI,
                                      l10n: l10n, formatter: formatter,
                                      initialQuery: item.isMatched ? "" : item.perceived?.description ?? "",
                                      onRemoved: { removed(id) })
            }
        case .add:
            NativeScanChooseSheet(model: model, item: nil, region: nil, imageURI: imageURI, l10n: l10n, formatter: formatter,
                                  initialQuery: "", onRemoved: {})
        }
    }

    private func region(of item: ScanReviewItem) -> ScanPhotoRegion? {
        item.analysisIndex.flatMap { regions[$0] } ?? (wholePhotoThumbs && imageURI != nil ? .wholePhoto : nil)
    }

    /// The tap that asked for it already gave the impact.
    private func removed(_ id: String) {
        model.remove(id: id)
        dismiss()
        onRemoved()
    }
}

// MARK: - Choose food

private struct NativeScanChooseSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.barcodeLookup) private var labelService
    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var searchFocused: Bool
    @State private var editedQuery = false
    @State private var query: String
    @State private var chosen: Food?
    @State private var showingLabel = false
    @State private var picking: FoodSelection?

    let model: any ScanItemEditing
    let item: ScanReviewItem?
    let region: ScanPhotoRegion?
    let imageURI: String?
    let l10n: BakerLocalization
    let formatter: NutritionFormatter
    let onRemoved: () -> Void

    init(model: any ScanItemEditing, item: ScanReviewItem?, region: ScanPhotoRegion?, imageURI: String?, l10n: BakerLocalization,
         formatter: NutritionFormatter, initialQuery: String, onRemoved: @escaping () -> Void) {
        self.model = model
        self.item = item
        self.region = region
        self.imageURI = imageURI
        self.l10n = l10n
        self.formatter = formatter
        self.onRemoved = onRemoved
        _query = State(initialValue: initialQuery)
        _chosen = State(initialValue: item?.selection?.food)
    }

    private var palette: BakerPalette { colorScheme == .dark ? BakerColors.dark : BakerColors.light }
    private var isSearching: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// The grams new choices use: the row's, else the model's at the chosen portion.
    private var grams: Double {
        item?.selection?.grams ?? item?.perceived.map { $0.grams * model.portion.rawValue } ?? 100
    }

    var body: some View {
        if let item {
            choices.bakerFormSheetChrome(title: l10n.text("camera.changeFood"), saveTitle: l10n.text("common.done"),
                                         canSave: chosen != nil && !model.isEditingLocked,
                                         isDirty: chosen?.id != item.selection?.food.id,
                                         saveIdentifier: "native-scan-match-done", cancelIdentifier: "native-food-back") {
                if let chosen, chosen.id != item.selection?.food.id { model.choose(chosen, for: item.id) }
                dismiss()
            }
        } else {
            choices.bakerFlowSheetChrome(title: l10n.text("camera.addFood"), cancelIdentifier: "native-food-back")
        }
    }

    private var choices: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let item { header(item) }
                searchField
                    .padding(.horizontal, BakerSpacing.screen)
                    .padding(.top, 16)
                    .padding(.bottom, 16)
                options
                if let item {
                    VStack(spacing: 0) {
                        if labelService != nil {
                            actionRow(systemImage: "doc.text.viewfinder", title: l10n.text("camera.scanLabel"), chevron: true) {
                                if !NativeScannerFixture.isActive { NativeCaptureSession.shared.open() }
                                showingLabel = true
                            }
                            .accessibilityIdentifier("native-scan-item-scan-label")
                        }
                        actionRow(systemImage: "trash", title: l10n.text("camera.removeFromMeal"), chevron: false, divided: labelService != nil, role: .destructive) {
                            onRemoved()
                        }
                        .accessibilityIdentifier("native-scan-item-remove")
                    }
                    .bakerGroupCard()
                    .padding(.horizontal, BakerSpacing.screen)
                    .padding(.top, 16)
                    .disabled(model.isEditingLocked)
                    .id(item.id)
                }
            }
            .padding(.vertical, 16)
        }
        .fullScreenCover(isPresented: $showingLabel) {
            if let item {
                // The one camera, in Label (or Barcode): the food read replaces this item's.
                NativeCaptureSurface(
                    entry: .changeFood, canReadPackets: labelService != nil, l10n: l10n, formatter: formatter, contentColorScheme: colorScheme,
                    fixture: NativeScannerFixture.isActive ? NativeCaptureFixture.route(stage: .labelRead) : nil,
                    onCancel: { showingLabel = false },
                    onFood: { food, _ in
                        model.choose(food, for: item.id)
                        showingLabel = false
                        dismiss()
                    }
                )
                // A cover or sheet doesn't inherit a dev text size override; on a phone this is the system size.
                .dynamicTypeSize(dynamicTypeSize)
            }
        }
        .sheet(item: $picking) { selection in
            NavigationStack {
                NativeFoodPortionSheet(initial: selection, l10n: l10n, formatter: formatter) { chosen in
                    // Add food is the review's alone; a saved meal adds through Log.
                    (model as? ScanReviewModel)?.add(chosen)
                    picking = nil
                    dismiss()
                }
            }
            .presentationDetents([.fraction(0.7), .large])
        }
    }

    private var searchField: some View {
        BakerSearchField(l10n.text("camera.searchBank"), text: $query, focused: $searchFocused,
                         identifier: "native-scan-food-query")
            .onChange(of: query) { editedQuery = true }
    }

    private func header(_ item: ScanReviewItem) -> some View {
        let said = item.perceived?.description ?? item.selection?.food.name ?? ""
        return HStack(alignment: .center, spacing: 14) {
            if let imageURI, let region { NativeScanSticker(imageURI: imageURI, region: region, diameter: 48) }
            VStack(alignment: .leading, spacing: 5) {
                Text(said.prefix(1).uppercased() + said.dropFirst())
                    .nativeFont(size: 26, weight: .medium, design: .serif, italic: true)
                    .tracking(-0.26)
                    .foregroundStyle(palette.textPrimary.color)
                    .fixedSize(horizontal: false, vertical: true)
                if item.perceived != nil {
                    Text(formatter.macro(grams))
                    .bakerType(BakerType.sub)
                    .foregroundStyle(palette.textSecondary.color)
                }
            }
        }
        .padding(.horizontal, BakerSpacing.screen)
        .padding(.top, 6)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("native-scan-item-saw")
    }

    private var comparisonBasis: some View {
        Text(l10n.text("barcode.per100g")).bakerGroupHeader().padding(.horizontal, BakerSpacing.screen)
    }

    @ViewBuilder
    private var options: some View {
        if isSearching {
            let results = model.search(query, isPrefill: !editedQuery)
            if results.isEmpty {
                Text(l10n.text("camera.noResults"))
                    .bakerType(BakerType.sub)
                    .foregroundStyle(palette.textSecondary.color)
                    .padding(.horizontal, BakerSpacing.screen)
                    .padding(.vertical, 8)
            } else {
                comparisonBasis
                VStack(spacing: 0) {
                    ForEach(Array(results.enumerated()), id: \.element.food.id) { index, result in
                        optionRow(result.food, divided: index > 0) {
                            picking = FoodSelection.remembered(result.lastServing, of: result.food)
                        }
                    }
                }
                .bakerGroupCard()
                .padding(.horizontal, BakerSpacing.screen)
            }
        } else if let item {
            let foods = ([item.selection?.food].compactMap { $0 } + item.candidates)
                .reduce(into: [Food]()) { list, food in if !list.contains(where: { $0.id == food.id }) { list.append(food) } }
            if !foods.isEmpty {
                comparisonBasis
                VStack(spacing: 0) {
                    ForEach(Array(foods.enumerated()), id: \.element.id) { index, food in
                        optionRow(food, divided: index > 0)
                    }
                }
                .bakerGroupCard()
                .padding(.horizontal, BakerSpacing.screen)
            }
        }
    }

    /// Every choice is compared at 100 g. Done keeps the meal item's weight.
    private func optionRow(_ food: Food, divided: Bool, add: (() -> Void)? = nil) -> some View {
        let selection = ScanReviewMatcher.selection(of: food, grams: 100, id: "row")
        let on = chosen?.id == food.id
        return Button {
            BakerHaptic.selection.fire()
            if item != nil { chosen = food } else { add?() }
        } label: {
            HStack(spacing: 12) {
                // At accessibility sizes the calories go under the name, so the name keeps the row's width.
                let text = dynamicTypeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                    : AnyLayout(HStackLayout(spacing: 12))
                text {
                    Text(food.name)
                        .bakerType(BakerType.body)
                        .foregroundStyle(palette.textPrimary.color)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text(formatter.calories(selection.totals.calories))
                            .nativeFont(size: 17, weight: .semibold, design: .serif).monospacedDigit()
                            .foregroundStyle(palette.textPrimary.color)
                        Text(l10n.text("v2.kcal")).nativeFont(size: 12).foregroundStyle(palette.textTertiary.color)
                    }
                    .fixedSize()
                }
                if item != nil {
                    ZStack {
                        Circle().strokeBorder(palette.textTertiary.color, lineWidth: 1.5).opacity(on ? 0 : 1)
                        if on {
                            Circle().fill(palette.accent.color)
                            Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(palette.onAccent.color)
                        }
                    }
                    .frame(width: 24, height: 24)
                    .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(NativeScanRowStyle(palette: palette))
        .overlay(alignment: .top) { if divided { NativeScanHairline(inset: 16, palette: palette) } }
        .disabled(model.isEditingLocked)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("native-scan-food-\(food.id)")
    }

    private func actionRow(systemImage: String, title: String, chevron: Bool, divided: Bool = false,
                           role: ButtonRole? = nil, action: @escaping () -> Void) -> some View {
        Button(role: role) {
            BakerHaptic.light.fire()
            action()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: systemImage).nativeFont(size: 19).foregroundStyle(role == .destructive ? Color.red : palette.textSecondary.color)
                    .frame(width: 30, height: 30)
                Text(title).bakerType(BakerType.body).foregroundStyle(role == .destructive ? Color.red : palette.textPrimary.color)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if chevron {
                    Image(systemName: "chevron.right").nativeFont(size: 13, weight: .semibold).foregroundStyle(palette.textTertiary.color)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(NativeScanRowStyle(palette: palette))
        .overlay(alignment: .top) { if divided { NativeScanHairline(inset: 58, palette: palette) } }
    }
}

// MARK: - Weigh

private struct NativeScanWeighSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var gramsInput: GramFieldInput
    private let originalInput: String

    let model: any ScanItemEditing
    let item: ScanReviewItem
    let region: ScanPhotoRegion?
    let imageURI: String?
    let l10n: BakerLocalization
    let formatter: NutritionFormatter
    let onRemoved: () -> Void
    let onChangeFood: () -> Void

    init(model: any ScanItemEditing, item: ScanReviewItem, region: ScanPhotoRegion?, imageURI: String?, l10n: BakerLocalization,
         formatter: NutritionFormatter, onRemoved: @escaping () -> Void, onChangeFood: @escaping () -> Void) {
        self.model = model
        self.item = item
        self.region = region
        self.imageURI = imageURI
        self.l10n = l10n
        self.formatter = formatter
        self.onRemoved = onRemoved
        self.onChangeFood = onChangeFood
        let input = CustomFoodDraft.fieldText(item.selection?.grams ?? 0)
        _gramsInput = State(initialValue: GramFieldInput(input))
        originalInput = input
    }

    private var palette: BakerPalette { colorScheme == .dark ? BakerColors.dark : BakerColors.light }

    private var grams: Double { gramsInput.grams ?? 0 }

    var body: some View {
        let food = item.selection?.food
        let totals = food.map { FoodSelection(id: item.id, food: $0, portion: .hundredGrams, quantity: grams / 100).totals } ?? .zero
        let estimate = item.perceived?.grams
        let scale = ScanWeighScale(grams: grams, estimate: estimate)
        ScrollView {
            VStack(spacing: 0) {
                VStack(spacing: 6) {
                    if let imageURI, let region { NativeScanSticker(imageURI: imageURI, region: region, diameter: 48) }
                    Text(food?.name ?? "")
                        .bakerType(BakerType.title3)
                        .foregroundStyle(palette.textPrimary.color)
                        .multilineTextAlignment(.center)
                        .padding(.top, 8)
                        .padding(.horizontal, BakerSpacing.screen)
                    if let perceived = item.perceived,
                       food?.source != ScanReviewMatcher.aiEstimateSource {
                        NativeScanSaid(perceived: perceived, l10n: l10n, formatter: formatter)
                    }
                }
                BakerNumberField(l10n.text("foods.weight"),
                                 text: Binding(get: { gramsInput.text }, set: { gramsInput.edit($0) }),
                                 prompt: "0", unit: l10n.text("scale.grams"),
                                 accessibilityIdentifier: "native-scan-grams-field")
                    .padding(.top, 14)
                if !gramsInput.amount.isEmpty && gramsInput.grams == nil {
                    Label(l10n.text("foods.invalidAmount"), systemImage: "exclamationmark.circle")
                        .bakerType(BakerType.foot)
                        .foregroundStyle(palette.accent.color)
                        .padding(.top, 4)
                }
                let line = dynamicTypeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(spacing: 8))
                    : AnyLayout(HStackLayout(spacing: 14))
                line {
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text(formatter.calories(totals.calories)).nativeFont(size: 17, weight: .semibold).monospacedDigit()
                            .contentTransition(reduceMotion ? .identity : .numericText())
                        Text(l10n.text("v2.kcal")).nativeFont(size: 13).foregroundStyle(palette.textSecondary.color)
                    }
                    HStack(spacing: 14) {
                        macro(.protein, totals.protein)
                        macro(.carbs, totals.carbs)
                        macro(.fat, totals.fat)
                    }
                }
                .foregroundStyle(palette.textPrimary.color)
                .padding(.top, 10)
                BakerScale(value: Binding(get: { min(grams, scale.maximum) }, set: { gramsInput = GramFieldInput(CustomFoodDraft.fieldText($0)) }),
                           range: 0...scale.maximum, step: scale.step, major: 10,
                           label: l10n.text("foods.weight"), unit: .grams, ghost: estimate)
                    .accessibilityIdentifier("native-scan-scale")
                    .padding(.top, 16)
                chips(food: food, estimate: estimate)
                    .padding(.top, 6)
                let pair = dynamicTypeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(spacing: 10))
                    : AnyLayout(HStackLayout(spacing: 10))
                pair {
                    BakerActionButton(l10n.text("camera.remove"), role: .destructive, systemImage: "trash") {
                        onRemoved()
                    }
                    .accessibilityIdentifier("native-scan-item-remove")
                    BakerActionButton(l10n.text("camera.changeFood"), role: .secondary, systemImage: "arrow.left.arrow.right", disabled: gramsInput.grams == nil) {
                        if apply() { onChangeFood() }
                    }
                    .accessibilityIdentifier("native-scan-change-food")
                }
                .padding(.horizontal, BakerSpacing.screen)
                .padding(.top, 16)
                .disabled(model.isEditingLocked)
            }
            .padding(.vertical, 16)
            .bakerGroupCard()
            .padding(16)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(palette.background.color.ignoresSafeArea())
        .bakerFormSheetChrome(title: l10n.text("foods.weight"), saveTitle: l10n.text("common.done"),
                              canSave: gramsInput.grams != nil && !model.isEditingLocked, isDirty: gramsInput.amount != originalInput,
                              saveIdentifier: "native-scan-item-done", cancelIdentifier: "native-food-back") {
            if apply() { dismiss() }
        }

    }

    private func macro(_ macro: BakerMacro, _ amount: Double) -> some View {
        HStack(spacing: 5) {
            Text(l10n.text(macro.scanLetterKey)).bakerType(BakerType.metadataItalic)
            Text(formatter.number(amount.rounded())).nativeFont(size: 15, weight: .semibold).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }

    /// The model's guess first, then the food's own portions.
    private func chips(food: Food?, estimate: Double?) -> some View {
        let portions = (food?.portions ?? []).filter { $0 != .hundredGrams }
        let row = HStack(spacing: 8) {
            if let estimate {
                chip(outlined: true, label: l10n.text("camera.backToModel", values: ["count": formatter.number(estimate)]), grams: estimate) {
                    Text(l10n.text("camera.backToModel", values: ["count": formatter.number(estimate)]))
                }
            }
            ForEach(portions, id: \.self) { portion in
                chip(outlined: false, label: nil, grams: portion.grams) {
                    Text("\(portion.label) · \(formatter.macro(portion.grams))")
                }
            }
        }
        // Centred when the chips fit, scrolling when they don't.
        return ViewThatFits(in: .horizontal) {
            row.padding(.horizontal, BakerSpacing.screen)
            ScrollView(.horizontal, showsIndicators: false) { row.padding(.horizontal, BakerSpacing.screen) }
        }
    }

    private func chip<Label: View>(outlined: Bool, label: String?, grams: Double, @ViewBuilder content: () -> Label) -> some View {
        Button {
            BakerHaptic.selection.fire()
            withAnimation(BakerMotion.resolved(BakerMotion.numberTick, reduceMotion: reduceMotion)) { gramsInput = GramFieldInput(CustomFoodDraft.fieldText(grams)) }
        } label: {
            content()
                .nativeFont(size: 15, weight: .medium)
                .foregroundStyle(palette.textPrimary.color)
                .padding(.horizontal, 14)
                .frame(minHeight: 34)
                .background {
                    if outlined {
                        Capsule().strokeBorder(palette.hairline.color, lineWidth: 1.2)
                    } else {
                        Capsule().fill(palette.fill.color)
                    }
                }
                .frame(minHeight: 44)
        }
        .buttonStyle(NativeScanPressStyle())
        .modifier(NativeOptionalLabel(label: label))
    }

    private func apply() -> Bool {
        guard !model.isEditingLocked, let grams = gramsInput.grams else { return false }
        if gramsInput.amount == originalInput || grams == item.selection?.grams { return true }
        if let review = model as? ScanReviewModel { return review.setGrams(gramsInput, for: item.id) }
        model.setGrams(grams, for: item.id)
        return true
    }
}

// MARK: - Grouped rows

private struct NativeOptionalLabel: ViewModifier {
    let label: String?
    func body(content: Content) -> some View {
        if let label { content.accessibilityLabel(label) } else { content }
    }
}

/// A row's press: the fill shows under the finger.
struct NativeScanRowStyle: ButtonStyle {
    let palette: BakerPalette
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.background { Rectangle().fill(configuration.isPressed ? palette.fill.color : .clear) }
    }
}

struct NativeScanHairline: View {
    let inset: CGFloat
    let palette: BakerPalette
    var body: some View {
        Rectangle().fill(palette.hairline.color).frame(height: 0.5).padding(.leading, inset)
    }
}
