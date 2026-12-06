import SwiftUI
import BakerFoodFacts
import BakerNutrition

extension EnvironmentValues {
    /// Barcode lookups and custom foods for the food search; set by the app from its runtime.
    @Entry var barcodeLookup: BarcodeLookupService? = nil
}

// The Barcode mode's pieces inside the capture surface (prototype `barcode`): the reticle that
// locks on the bars, the provider row, the product card that rises, the lookup's state in place, and the
// number panel. The user's own foods answer first, then Open Food Facts (only the number is sent,
// and the provider label says so as the code is read). Every result ends in a food the user confirmed.

/// Corner-bracket barcode aperture so users immediately recognize live auto-scanning.
struct NativeBarcodeReticleLayer: View {
    let locked: Bool
    let size: CGSize

    var body: some View {
        let w = size.width * 0.86
        let h = size.width * 0.36
        let color = locked ? BakerColors.coverDark.ink.color : Color.white.opacity(0.85)
        ZStack {
            BarcodeCornerBrackets(cornerLength: 22, cornerRadius: 8)
                .stroke(color, style: StrokeStyle(lineWidth: locked ? 3 : 2.5, lineCap: .round, lineJoin: .round))
                .frame(width: w, height: h)
            Rectangle()
                .fill(color.opacity(locked ? 0.9 : 0.4))
                .frame(width: w - 28, height: 1)
        }
        .frame(width: size.width, height: size.height)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct BarcodeCornerBrackets: Shape {
    let cornerLength: CGFloat
    let cornerRadius: CGFloat

    func path(in rect: CGRect) -> Path {
        let l = min(cornerLength, rect.width / 3, rect.height / 3)
        let r = min(cornerRadius, l / 2)
        var p = Path()
        // Top-left
        p.move(to: CGPoint(x: rect.minX, y: rect.minY + l))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
        p.addQuadCurve(to: CGPoint(x: rect.minX + r, y: rect.minY), control: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.minX + l, y: rect.minY))
        // Top-right
        p.move(to: CGPoint(x: rect.maxX - l, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
        p.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY + r), control: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + l))
        // Bottom-right
        p.move(to: CGPoint(x: rect.maxX, y: rect.maxY - l))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
        p.addQuadCurve(to: CGPoint(x: rect.maxX - r, y: rect.maxY), control: CGPoint(x: rect.maxX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.maxX - l, y: rect.maxY))
        // Bottom-left
        p.move(to: CGPoint(x: rect.minX + l, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
        p.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.maxY - r), control: CGPoint(x: rect.minX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - l))
        return p
    }
}

/// Above the strip in Barcode mode: the product card that rises once the bars are
/// read, or the lookup's state in place. An error shakes the row with the warning haptic.
struct NativeBarcodeStatus: View {
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let model: BarcodeLookupModel
    let l10n: BakerLocalization
    let formatter: NutritionFormatter
    let contentColorScheme: ColorScheme
    /// A sheet shows the answer: the card steps aside.
    let hidesResult: Bool
    let shakes: Int
    let onCard: () -> Void

    private var palette: BakerPalette { contentColorScheme == .dark ? BakerColors.dark : BakerColors.light }

    var body: some View {
        VStack { statusRow }.nativeErrorShake(shakes)
            .animation(BakerMotion.resolved(BakerMotion.reveal, reduceMotion: reduceMotion), value: model.screen)
    }

    @ViewBuilder
    private var statusRow: some View {
        switch model.state {
        case let .result(gtin, .found(product)) where !hidesResult:
            foundCard(name: product.name ?? gtin.value, detail: [product.brand, servingText(product)].compactMap { $0 }.joined(separator: " · "),
                      calories: ProductPortion.values(grams: ProductPortion.initialGrams(for: product), product: product).calories)
        case let .result(gtin, .incomplete(product)) where !hidesResult:
            foundCard(name: product.name ?? gtin.value, detail: product.brand ?? BarcodeLookupModel.groupedCode(gtin.value),
                      calories: nil)
        case .looking(let gtin):
            HStack(spacing: 10) {
                ProgressView().tint(.white)
                Text(l10n.text("barcode.looking", values: ["code": BarcodeLookupModel.groupedCode(gtin.value)]))
                    .bakerType(BakerType.sub)
            }
            .padding(.horizontal, 16).frame(minHeight: 44)
            .foregroundStyle(.white).nativeCoverGlass(cornerRadius: 16)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("native-barcode-looking")
        case let .result(gtin, .failed(failure)):
            errorRow(title: l10n.text(NativeBarcodeMissingView.failureTitle(failure)), gtin: gtin)
                .accessibilityIdentifier("native-barcode-failed")
        case .invalidCode:
            errorRow(title: l10n.text("barcode.invalid"), gtin: nil)
                .accessibilityIdentifier("native-barcode-invalid")
        case .idle:
            Label(l10n.text("barcode.pointPrompt"), systemImage: "barcode.viewfinder")
                .bakerType(BakerType.sub)
                .foregroundStyle(BakerColors.coverDark.ink2.color)
                .accessibilityIdentifier("native-barcode-idle-prompt")
        default:
            EmptyView()
        }
    }

    private func foundCard(name: String, detail: String, calories: Double?) -> some View {
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 12))
        return Button {
            BakerHaptic.selection.fire()
            onCard()
        } label: {
            layout {
                VStack(alignment: .leading, spacing: 2) {
                    // Capped at AX sizes so the card never pushes the viewfinder off the cover.
                    Text(name).bakerType(BakerType.head).lineLimit(textSize.isAccessibilitySize ? 3 : 1)
                    Text(detail).bakerType(BakerType.foot).foregroundStyle(palette.textSecondary.color).lineLimit(textSize.isAccessibilitySize ? 2 : 1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let calories {
                    Text(formatter.calories(calories)).bakerType(NativeLogType.kcalLarge).monospacedDigit()
                }
                if !textSize.isAccessibilitySize {
                    Image(systemName: "chevron.forward").bakerType(BakerType.sub).fontWeight(.semibold)
                        .foregroundStyle(palette.textTertiary.color)
                        .accessibilityHidden(true)
                }
            }
            .foregroundStyle(palette.textPrimary.color)
            .padding(.vertical, 10).padding(.leading, 10).padding(.trailing, 12)
            .bakerGroupCard()
        }
        .buttonStyle(BakerPressStyle())
        .environment(\.colorScheme, contentColorScheme)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(l10n.text("s5.checkIt", values: ["name": name, "detail": detail,
                                                             "kcal": calories.map(formatter.calories) ?? "?"]))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("native-barcode-found")
        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
    }

    private func errorRow(title: String, gtin: GTIN?) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.circle").accessibilityHidden(true)
            Text(title).bakerType(BakerType.sub).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let gtin {
                BakerActionButton(l10n.text("common.retry"), size: .compact) {
                    Task { await model.lookup(gtin) }
                }
                .accessibilityIdentifier("native-barcode-retry")
            }
        }
        .padding(.leading, 16).padding(.trailing, 8).frame(minHeight: 52)
        .foregroundStyle(.white).nativeCoverGlass(cornerRadius: 16)
        .accessibilityElement(children: .contain)
    }

    private func servingText(_ product: FoodFactsProduct) -> String? {
        product.servingText ?? ProductPortion.serving(of: product)?.label
    }
}

/// "Type the number" (`.log-numpanel`): the panel rises inside the camera with the
/// number field and lookup action.
struct NativeBarcodeNumberPanel: View {
    let model: BarcodeLookupModel
    let l10n: BakerLocalization
    let contentColorScheme: ColorScheme
    let nudges: Int
    let onLookUp: () -> Void
    @State private var entryText = ""
    @FocusState private var focused: Bool

    private var palette: BakerPalette { contentColorScheme == .dark ? BakerColors.dark : BakerColors.light }

    var body: some View {
        ScrollView {
            BakerNumberField(l10n.text("barcode.entryLabel"), text: $entryText,
                             prompt: l10n.text("barcode.placeholder"), keyboardType: .numberPad,
                             accessibilityIdentifier: "native-barcode-entry")
                .focused($focused)
                .disabled(model.isLooking)
                .nativeErrorShake(nudges, feedback: false)
                .bakerGroupCard()
                .padding(BakerSpacing.screen)
        }
        .scrollDismissesKeyboard(.interactively)
        .onAppear { entryText = model.entry }
        .onChange(of: entryText) { _, value in
            let clamped = String(value.filter { $0.isASCII && $0.isNumber }.prefix(BarcodeLookupModel.maximumDigits))
            if clamped != entryText { entryText = clamped }
            if model.state == .invalidCode, clamped != model.entry { model.reset() }
            if model.entry != clamped { model.entry = clamped }
        }
        .onChange(of: model.entry) { _, value in
            if entryText != value { entryText = value }
        }
        .task { focused = true }
        .safeAreaInset(edge: .bottom) {
            lookupButton.padding(.vertical, 8)
        }
        .background(palette.paper.color.ignoresSafeArea())
        .accessibilityElement(children: .contain)
        .accessibilityLabel(l10n.text("s5.typePanel"))
        .accessibilityIdentifier("native-barcode-number-panel")
    }

    private var lookupButton: some View {
        let ready = model.canLookUp
        return BakerActionButton(l10n.text("barcode.lookUp"), loading: model.isLooking, disabled: !ready, tapHaptic: nil, action: onLookUp)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, BakerSpacing.screen)
        .accessibilityIdentifier("native-barcode-lookup")
    }
}

/// Photo mode's card when the meal camera sees bars: the product, or the user's own food, with
/// Add. It never interrupts a meal photo; Add opens the same answer Barcode mode would.
struct NativePhotoBarcodeCard: View {
    let model: BarcodeLookupModel
    let l10n: BakerLocalization
    let formatter: NutritionFormatter
    let onAdd: () -> Void

    var body: some View {
        switch model.state {
        case .looking:
            ProgressView(l10n.text("barcode.looking", values: ["code": BarcodeLookupModel.groupedCode(model.entry)]))
                .tint(.white).foregroundStyle(.white).padding(16)
        case let .result(code, result):
            VStack(alignment: .leading, spacing: 12) {
                Text(l10n.text(sourceKey(result))).bakerType(BakerType.cap)
                switch result {
                case .found(let product), .incomplete(let product):
                    Text(product.name ?? code.value).bakerType(BakerType.numeral)
                    Text([product.brand, code.value].compactMap { $0 }.joined(separator: " · ")).bakerType(BakerType.caption)
                        .fixedSize(horizontal: false, vertical: true)
                    if product.isComplete {
                        let portion = product.portions.first(where: { $0 != .hundredGrams }) ?? .hundredGrams
                        let serving = product.servingText ?? FoodServingText.detail(label: portion.label, quantity: 1, grams: portion.grams, formatter: formatter)
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(formatter.calories(product.nutrients.scaled(by: portion.grams / 100).nutritionValues.calories))
                                .bakerType(BakerType.numeral).fixedSize()
                            Text("\(l10n.text("v2.kcal")) · \(serving)")
                                .bakerType(BakerType.foot).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                case .saved(let food):
                    Text(food.name).bakerType(BakerType.numeral)
                    Text(l10n.text("foods.yourFoods")).bakerType(BakerType.caption)
                case .notFound:
                    Text(l10n.text("barcode.notFoundTitle")).bakerType(BakerType.body)
                case .failed:
                    Text(l10n.text("barcode.unavailableTitle")).bakerType(BakerType.body)
                }
                BakerCapsuleButton(l10n.text("camera.barcodeAdd"), systemImage: "plus") {
                    BakerHaptic.light.fire()
                    onAdd()
                }
                .accessibilityIdentifier("native-camera-barcode-add")
            }
            .padding(16)
            .foregroundStyle(BakerColors.dark.textPrimary.color)
            .background(BakerColors.dark.surfaceElevated.color, in: RoundedRectangle(cornerRadius: 16, style: .continuous))  // The prototype's 16 px camera card; no shared token.
            .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(BakerColors.dark.border.color, lineWidth: 1) }
            .background { Color.clear.accessibilityElement().accessibilityIdentifier("native-camera-barcode-card") }
        case .idle, .invalidCode:
            EmptyView()
        }
    }

    private func sourceKey(_ result: BarcodeLookupResult) -> String {
        if case .saved = result { return "camera.savedSource" }
        return "camera.barcodeSource"
    }
}

/// The fixture frame the simulator shows instead of the live camera: a packet whose bars sit
/// where the locked reticle lands. DEBUG routes only.
struct NativeBarcodeFixtureFrame: View {
    let code: String

    var body: some View {
        Text(BarcodeLookupModel.groupedCode(code))
            .bakerType(BakerType.body).monospacedDigit()
            .foregroundStyle(BakerColors.coverDark.ink2.color)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(BakerColors.coverDark.paper.color)
            .accessibilityHidden(true)
    }
}

// MARK: - barcode-found

/// An Open Food Facts product before it is saved (prototype `barcode-found`): the product and
/// its plate, the scale over its per-100 g values, the number that was sent and where, and Add.
/// Add saves the product as the user's food and hands it, with the grams on the scale, to the
/// portion sheet.
struct NativeFoodFactsConfirmView: View {
    private let squareSide: CGFloat = 72
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.colorScheme) private var scheme
    @State private var saving = false
    @State private var saveFailed = false
    @State private var grams: Double
    @State private var showsDetail = false

    let product: FoodFactsProduct
    let l10n: BakerLocalization
    let formatter: NutritionFormatter
    let save: @MainActor () async throws -> Food
    let onFood: (Food, Double) -> Void
    let onScanLabel: () -> Void
    let onClose: () -> Void

    init(product: FoodFactsProduct, l10n: BakerLocalization, formatter: NutritionFormatter,
         save: @escaping @MainActor () async throws -> Food, onFood: @escaping (Food, Double) -> Void,
         onScanLabel: @escaping () -> Void, onClose: @escaping () -> Void) {
        self.product = product
        self.l10n = l10n
        self.formatter = formatter
        self.save = save
        self.onFood = onFood
        self.onScanLabel = onScanLabel
        self.onClose = onClose
        _grams = State(initialValue: ProductPortion.initialGrams(for: product))
    }

    private var palette: BakerPalette { scheme == .dark ? BakerColors.dark : BakerColors.light }
    private var unit: String { l10n.text(product.isLiquid ? "log.ml" : "common.gram") }
    private var values: NutritionValues { ProductPortion.values(grams: grams, product: product) }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                BakerCircleButton(l10n.text("s5.close"), symbol: "xmark", action: onClose)
                    .accessibilityIdentifier("native-off-close")
                Spacer()
                BakerCircleButton(l10n.text("s5.readLabelInstead"), symbol: "doc.text.viewfinder", action: onScanLabel)
                    .accessibilityIdentifier("native-off-scan-label")
            }.padding(.horizontal, 16).padding(.top, 8)
            ScrollView {
                VStack(spacing: 16) {
                    VStack(spacing: 16) {
                        header
                        portionBlock
                    }
                    .padding(.vertical, 16)
                    .bakerGroupCard()
                    sentRow
                    detail
                }.padding(16)
            }
        }
        .disabled(saving)
        .background(palette.paper.color.ignoresSafeArea())
        .safeAreaInset(edge: .bottom, spacing: 0) { addBar }
        .bakerDraftGuard(isDirty: false, isBusy: saving)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("native-off-confirm")
    }

    private var header: some View {
        VStack(spacing: 8) {
            BakerMacroSquare(protein: values.protein, carbs: values.carbs, fat: values.fat, seamColor: palette.surfaceCard.color)
                .frame(width: squareSide, height: squareSide)
            Text(product.name ?? BarcodeLookupModel.groupedCode(product.gtin.value))
                .bakerType(BakerType.large)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if let brand = product.brand, brand.caseInsensitiveCompare(product.name ?? "") != .orderedSame {
                Text(brand).bakerType(BakerType.metadataItalic).foregroundStyle(palette.ink2.color)
            }
        }.padding(.horizontal, BakerSpacing.screen)
    }

    private var portionBlock: some View {
        let household = ProductPortion.household(grams: grams, product: product)
        let scale = ProductPortion.scale(for: product)
        let macroLayout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 20))
        return VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(formatter.number(grams)).bakerType(BakerType.large).monospacedDigit()
                    .bakerNumberTransition(value: grams)
                Text(unit).bakerType(BakerType.title).foregroundStyle(palette.textSecondary.color)
            }
            .padding(.top, 8)
            .accessibilityElement(children: .combine)
            HStack(spacing: 0) {
                if let household {
                    Text(household.label(formatter: formatter)).fontWeight(.semibold).foregroundStyle(palette.textPrimary.color)
                    Text("·").foregroundStyle(palette.textTertiary.color).padding(.horizontal, 8)
                }
                Text(formatter.calories(values.calories)).fontWeight(.semibold).foregroundStyle(palette.textPrimary.color).monospacedDigit()
                Text(" \(l10n.text("v2.kcal"))")
            }
            .bakerType(BakerType.callout)
            .foregroundStyle(palette.textSecondary.color)
            .padding(.top, 8)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("native-off-portion")
            macroLayout {
                macro(.protein, values.protein)
                macro(.carbs, values.carbs)
                macro(.fat, values.fat)
            }
            .padding(.top, 12)
            BakerScale(value: $grams, range: scale.range, step: scale.step, major: 10,
                       label: product.name ?? l10n.text("scan.portionTitle"), unit: product.isLiquid ? .millilitres : .grams)
                .padding(.top, 20)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(ProductPortion.choices(for: product).enumerated()), id: \.offset) { _, choice in
                        let on = abs(choice.grams - grams) < 0.5
                        LogChip(title: choice.label(formatter: formatter), isOn: on) { grams = choice.grams }

                    }
                }
                .padding(.horizontal, BakerSpacing.screen)
            }
            .padding(.top, 14)
        }
        .frame(maxWidth: .infinity)
    }

    private func macro(_ macro: BakerMacro, _ grams: Double) -> some View {
        let value = (grams * 10).rounded() / 10
        // The review screens' notation, "7.7 P" (feScan.macros, spec 45/46/50): grams, then the italic letter (P13).
        return HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(formatter.macroAmount(value)).bakerType(BakerType.sub).fontWeight(.semibold).monospacedDigit()
            Text(l10n.text(macro.scanLetterKey)).bakerType(BakerType.metadataItalic)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(l10n.text("dashboard.\(macro)")) \(formatter.number(value)) \(l10n.text("common.gram"))")
    }

    /// The barcode number, plus the ODbL attribution only when the result came from Open Food Facts.
    private var sentRow: some View {
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            HStack(spacing: 6) {
                Image(systemName: "barcode").bakerType(BakerType.sub)
                Text(BarcodeLookupModel.groupedCode(product.gtin.value))
                    .bakerType(BakerType.cap.tracked(0.75)).monospacedDigit().fontWeight(.medium)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(l10n.text("barcode.entryLabel")) \(product.gtin.value)")
            if product.source == .openFoodFacts {
                Text(l10n.text("log.sourceOFF")).opacity(0.7)
                    .accessibilityLabel(l10n.text("barcode.attribution"))
                    .accessibilityIdentifier("native-off-attribution")
            }
        }
        .bakerType(BakerType.foot)
        .foregroundStyle(palette.textSecondary.color)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, BakerSpacing.screen)
        .padding(.top, 18)
    }

    /// Values per 100 g, plus the Open Food Facts product link only for OFF fallback results.
    private var detail: some View {
        DisclosureGroup(isExpanded: $showsDetail) {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(FoodFactsProduct.requiredKeys, id: \.self) { key in
                    HStack {
                        Text(l10n.text("nutrient.\(key.rawValue)")).bakerType(BakerType.sub)
                        Spacer()
                        Text(product.nutrients[key].map { "\(formatter.nutrientAmount($0)) \(key.unit)" } ?? "–")
                            .bakerType(BakerType.sub).monospacedDigit().foregroundStyle(palette.textSecondary.color)
                    }
                    .accessibilityElement(children: .combine)
                }
                if product.source == .openFoodFacts,
                   let url = URL(string: "https://world.openfoodfacts.org/product/\(product.gtin.openFoodFactsCode)") {
                    Link(destination: url) {
                        HStack {
                            Text(l10n.text("barcode.viewOnOFF")).bakerType(BakerType.sub)
                            Spacer()
                            Image(systemName: "chevron.forward").bakerType(BakerType.foot).fontWeight(.semibold)
                                .foregroundStyle(palette.textTertiary.color).accessibilityHidden(true)
                        }
                        .frame(minHeight: 44)
                    }
                    .accessibilityIdentifier("native-off-link")
                }
            }
            .padding(.top, 10)
        } label: {
            Text(l10n.text(product.isLiquid ? "barcode.per100ml" : "barcode.per100g")).bakerType(BakerType.sub)
        }
        .tint(palette.textSecondary.color)
        .foregroundStyle(palette.textPrimary.color)
        .padding(.horizontal, BakerSpacing.screen)
        .padding(.top, 24)
        .accessibilityIdentifier("native-off-detail")
    }

    private var addBar: some View {
        VStack(spacing: 8) {
            if saveFailed {
                Text(l10n.text("customFood.saveFailed")).bakerType(BakerType.foot).foregroundStyle(palette.accent.color)
                    .accessibilityIdentifier("native-off-save-failed")
            }
            BakerPrimaryButton(l10n.text(ProductPortion.canAdd(grams: grams) ? "s5.add" : "log.chooseAmount"),
                               held: !ProductPortion.canAdd(grams: grams), loading: saving, action: use)
            .frame(maxWidth: .infinity)
            .accessibilityIdentifier("native-off-use")
        }
        .padding(.horizontal, BakerSpacing.screen).padding(.top, 8).padding(.bottom, 10)
        .bakerFooterGround(palette)
    }

    private func use() {
        let chosenGrams = grams
        guard !saving, ProductPortion.canAdd(grams: chosenGrams) else { return }
        BakerHaptic.light.fire()
        saving = true
        saveFailed = false
        Task { @MainActor in
            defer { saving = false }
            do {
                onFood(try await save(), chosenGrams)
            } catch {
                saveFailed = true
            }
        }
    }
}

// MARK: - barcode-missing

/// Not in the book, numbers missing, or Open Food Facts unreachable (prototype
/// `barcode-missing`): the label, read on this iPhone, and typed values always work.
struct NativeBarcodeMissingView: View {
    @Environment(\.colorScheme) private var scheme
    let gtin: GTIN
    let result: BarcodeLookupResult
    let l10n: BakerLocalization
    let onClose: () -> Void
    let onScanLabel: (CustomFoodDraft) -> Void
    let onTypeValues: (CustomFoodDraft) -> Void
    let onRetry: () -> Void

    private var palette: BakerPalette { scheme == .dark ? BakerColors.dark : BakerColors.light }

    static func failureTitle(_ failure: BarcodeLookupFailure) -> String {
        switch failure {
        case .offline: "barcode.offlineTitle"
        case .timedOut: "barcode.timedOutTitle"
        case .rateLimited: "barcode.rateLimitedTitle"
        case .unavailable: "barcode.unavailableTitle"
        }
    }

    private var copy: (title: String, body: String?, id: String, draft: CustomFoodDraft, retry: Bool) {
        switch result {
        case .incomplete(let product):
            ("barcode.incompleteTitle", "barcode.incompleteBody", "native-barcode-incomplete", CustomFoodDraft(product: product), false)
        case .failed(let failure):
            (Self.failureTitle(failure), failure == .offline ? "barcode.offlineBody" : "barcode.failureBody",
             "native-barcode-failed", CustomFoodDraft(barcode: gtin), true)
        default:
            ("s5.missing", nil, "native-barcode-not-found", CustomFoodDraft(barcode: gtin), false)
        }
    }

    var body: some View {
        let copy = copy
        VStack {
            HStack {
                BakerCircleButton(l10n.text("s5.close"), symbol: "xmark", action: onClose)
                Spacer()
                Text(BarcodeLookupModel.groupedCode(gtin.value)).bakerType(BakerType.metadata)
                    .accessibilityLabel(l10n.text("barcode.entryLabel") + " " + gtin.value)
                Spacer()
                Color.clear.frame(width: 50, height: 1).accessibilityHidden(true)
            }
            BakerCenterField {
                VStack(spacing: 8) {
                    Text(l10n.text(copy.title)).bakerType(BakerType.large)
                        .accessibilityAddTraits(.isHeader)
                    if let body = copy.body { Text(l10n.text(body)).bakerType(BakerType.body) }
                }.multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(16)
                    .bakerGroupCard()
            }
            VStack(spacing: 10) {
                BakerPrimaryButton(l10n.text("barcode.scanLabel")) { onScanLabel(copy.draft) }
                    .accessibilityIdentifier("native-barcode-scan-label")
                BakerOutlineButton(l10n.text("feScan.createFood")) { onTypeValues(copy.draft) }
                    .accessibilityIdentifier("native-barcode-type-values")
                if copy.retry {
                    BakerOutlineButton(l10n.text("common.retry")) { onRetry() }
                        .accessibilityIdentifier("native-barcode-retry")
                }
            }
        }
        .padding(16)
        .background(palette.paper.color.ignoresSafeArea())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(copy.id)
    }
}
