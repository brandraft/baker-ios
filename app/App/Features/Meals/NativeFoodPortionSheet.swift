import SwiftUI
import BakerNutrition

/// Weighs one food. The grams are the hero; the scale, the chips and the typed number all
/// move the same weight, and every number is the food bank's per-100 g values times the grams.
struct NativeFoodPortionSheet: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @LogPalette private var palette
    @FocusState private var gramsFocused: Bool
    @State private var scale: PortionScale
    @State private var gramsInput: GramFieldInput

    let lineID: String
    let l10n: BakerLocalization
    let formatter: NutritionFormatter
    let actionKey: String
    let onSave: ((FoodSelection) -> Void)?
    let onAdd: (FoodSelection) -> Void

    /// `startInGrams`: a row from search, a barcode or a new food weighs; a line already in the
    /// meal keeps its household portion. `actionKey` names the button ("Add", "Update", "Apply").
    init(initial: FoodSelection, startInGrams: Bool = true, l10n: BakerLocalization, formatter: NutritionFormatter,
         actionKey: String = "foods.add", onSave: ((FoodSelection) -> Void)? = nil, onAdd: @escaping (FoodSelection) -> Void) {
        let scale = PortionScale(selection: initial, startInGrams: startInGrams)
        _scale = State(initialValue: scale)
        _gramsInput = State(initialValue: GramFieldInput(CustomFoodDraft.fieldText(scale.grams)))
        lineID = initial.id
        self.l10n = l10n
        self.formatter = formatter
        self.actionKey = actionKey
        self.onSave = onSave
        self.onAdd = onAdd
    }

    private var food: Food { scale.food }

    private var selection: FoodSelection? {
        gramsInput.selection(on: scale, id: lineID)
    }

    var body: some View {
        ScrollView {
            // At accessibility sizes the gaps tighten so the first row of chips shows whole
            // above Add, reading as content that scrolls rather than a clipped sliver.
            let large = dynamicTypeSize.isAccessibilitySize
            VStack(spacing: 0) {
                if !gramsFocused {
                    let totals = selection?.totals ?? .zero
                    LogNutritionHero(totals: totals, formatter: formatter, l10n: l10n)
                        .padding(.horizontal, BakerSpacing.screen)
                        .padding(.top, 8)
                }
                source
                summary
                    .padding(.top, large ? 6 : 12)
                if !gramsFocused {
                    scaleView
                        .padding(.top, large ? 8 : 18)
                        .id("ruler")
                    chips
                        .padding(.top, large ? 10 : 16)
                }
            }
            .animation(BakerMotion.resolved(BakerMotion.snap, reduceMotion: reduceMotion), value: gramsFocused)
            .padding(.bottom, 16)
        }
        .scrollBounceBehavior(.always)
        .scrollDismissesKeyboard(.interactively)
        .contentShape(Rectangle())
        .onTapGesture { if gramsFocused { gramsFocused = false } }
        .accessibilityIdentifier("native-food-portion-sheet")
        .textFieldStyle(.plain)
        .background(palette.background.color.ignoresSafeArea())
        .bakerFlowSheetChrome(title: food.name, cancelIdentifier: "native-food-portion-close")
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 6) {
                if let onSave {
                    BakerActionButton(l10n.text("common.save"), disabled: selection == nil) {
                        if let selection { onSave(selection) }
                    }
                    .accessibilityIdentifier("native-food-portion-save")
                }
                BakerActionButton(l10n.text(onSave == nil ? actionKey : "foods.add"),
                                  role: onSave == nil ? .primary : .secondary, disabled: selection == nil) {
                    if let selection { onAdd(selection) }
                }
                .accessibilityIdentifier("native-food-add")
            }
            .padding(.horizontal, BakerSpacing.screen)
            .padding(.top, 8).padding(.bottom, 10)
            .background(palette.background.color.ignoresSafeArea())
        }
        .task {
            #if DEBUG
            if DevRouteGate.isEnabled && CommandLine.arguments.contains("-typeQuantity") { gramsFocused = true }
            #endif
        }

    }

    // MARK: - Header

    /// User-created foods carry a person mark; bank and barcode-matched foods need no source line.
    @ViewBuilder
    private var source: some View {
        if !food.id.hasPrefix("fdc:") && !food.id.hasPrefix("off:") && !food.id.hasPrefix("custom:barcode-") {
            let recipe = food.id.hasPrefix("recipe:")
            Label(l10n.text(recipe ? "library.recipe" : "log.yours"), systemImage: recipe ? "book" : "person")
                .labelStyle(LogTightLabel())
                .bakerType(BakerType.foot).foregroundStyle(palette.textSecondary.color)
                .accessibilityIdentifier("native-food-source")
        }
    }

    // MARK: - Summary

    /// The grams (typed in place), the household words with the calories, and the macros.
    private var summary: some View {
        let totals = selection?.totals ?? .zero
        return VStack(spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                TextField("", text: Binding(get: { gramsInput.text }, set: { text in
                    guard gramsInput.text != text else { return }
                    gramsInput.edit(text)
                    if let grams = gramsInput.grams { scale.setGrams(grams) }
                }), prompt: Text("0"))
                .focused($gramsFocused)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .bakerType(dynamicTypeSize.isAccessibilitySize ? BakerType.heroCompact : BakerType.hero)
                .monospacedDigit()
                .foregroundStyle(palette.textPrimary.color)
                .tint(palette.ink.color)
                .fixedSize()
                .accessibilityValue(gramsInput.amount)
                .accessibilityLabel(l10n.text("log.gramsLabel"))
                .accessibilityIdentifier("native-food-quantity")
                Text(l10n.text("meals.gramUnit")).bakerType(BakerType.title).foregroundStyle(palette.textSecondary.color)
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .onTapGesture { gramsFocused = true }

            if gramsFocused {
                subText(totals)
                    .bakerType(BakerType.sub).monospacedDigit()
                    .foregroundStyle(palette.ink2.color)
                    .contentTransition(reduceMotion ? .identity : .numericText())
            } else if let chip = scale.household {
                Text(FoodServingText.serving(label: chip.portion.label, quantity: chip.quantity, formatter: formatter))
                    .bakerType(BakerType.foot).foregroundStyle(palette.ink2.color)
            }
        }
        .padding(.horizontal, BakerSpacing.screen)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("native-food-portion-summary")
        .accessibilityLabel(summaryLabel(totals))
    }

    /// "1 pot · 124 kcal", or only the calories when the weight is no household amount.
    private func subLine(_ totals: NutritionValues) -> String {
        let calories = l10n.text("log.kcalValue", values: ["calories": formatter.calories(totals.calories)])
        guard gramsInput.grams != nil, let chip = scale.household else { return calories }
        return FoodServingText.serving(label: chip.portion.label, quantity: chip.quantity, formatter: formatter) + " · " + calories
    }

    /// The sub line as drawn: the household words and the number strong, "kcal" quiet.
    private func subText(_ totals: NutritionValues) -> Text {
        let ink = palette.textPrimary.color
        let calories = Text(formatter.calories(totals.calories)).fontWeight(.semibold).foregroundColor(ink)
            + Text(" ") + Text(l10n.text("v2.kcal"))
        guard let chip = scale.household else { return calories }
        return Text(FoodServingText.serving(label: chip.portion.label, quantity: chip.quantity, formatter: formatter)).fontWeight(.semibold).foregroundColor(ink)
            + Text("  ·  ") + calories
    }

    private func summaryLabel(_ totals: NutritionValues) -> String {
        LogSpeech.portion(name: food.name, grams: gramsInput.grams ?? 0, detail: subLine(totals),
                          protein: totals.protein, carbs: totals.carbs, fat: totals.fat, l10n: l10n, formatter: formatter)
    }

    // MARK: - Scale

    private func syncWeightFromScale() {
        gramsInput = GramFieldInput(CustomFoodDraft.fieldText(scale.grams))
    }

    private var scaleView: some View {
        let ruler = scale.ruler
        let unit: BakerScaleUnit
        switch scale.unit {
        case .grams: unit = .grams
        case .portion(let portion): unit = .portion(portion.label)
        }
        return BakerScale(
            value: Binding(get: { scale.value }, set: { scale.set($0); syncWeightFromScale() }),
            range: ruler.range, step: ruler.step, major: ruler.major,
            label: l10n.text("foods.quantity"), unit: unit
        )
        .id(scale.unit)
        .padding(.horizontal, 4)
        .accessibilityIdentifier("native-food-scale")
    }

    // MARK: - Chips

    private var chips: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(scale.chips, id: \.self) { chip in
                    LogChip(title: chipTitle(chip), isOn: scale.isOn(chip)) {
                        scale.choose(chip)
                        syncWeightFromScale()
                    }
                    .accessibilityIdentifier("native-food-chip-\(chip.portion.label)")
                }
            }
            .padding(.horizontal, BakerSpacing.screen)
        }
        .scrollIndicators(.hidden)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(l10n.text("foods.portion"))
    }

    private func chipTitle(_ chip: PortionScale.Chip) -> String {
        if chip.portion == .hundredGrams {
            return "\(formatter.number(chip.grams)) \(l10n.text("meals.gramUnit"))"
        }
        return FoodServingText.serving(label: chip.portion.label, quantity: chip.quantity, formatter: formatter)
    }
}

/// The same nutrition summary appears wherever a meal or portion is reviewed.
struct LogNutritionHero: View {
    @LogPalette private var palette
    @Environment(\.dynamicTypeSize) private var size
    let totals: NutritionValues
    let formatter: NutritionFormatter
    let l10n: BakerLocalization

    var body: some View {
        let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 16))
        VStack(spacing: 16) {
            layout {
                if totals.protein + totals.carbs + totals.fat > 0 {
                    BakerMacroSquare(protein: totals.protein, carbs: totals.carbs, fat: totals.fat,
                                     seamColor: palette.surfaceCard.color)
                        .frame(width: 64, height: 64)
                }
                VStack(alignment: .leading, spacing: 0) {
                    Text(formatter.calories(totals.calories)).bakerType(BakerType.heroCompact).monospacedDigit()
                    Text(l10n.text("v2.kcal")).bakerType(BakerType.foot).foregroundStyle(palette.ink2.color)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(l10n.text("log.kcalValue", values: ["calories": formatter.calories(totals.calories)]))
            }
            Divider()
            let macros = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
            macros {
                macro("today.protein", totals.protein)
                macro("today.carbs", totals.carbs)
                macro("today.fat", totals.fat)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(l10n.text("fe.macroGrams", values: ["p": formatter.macroAmount(totals.protein),
                "c": formatter.macroAmount(totals.carbs), "f": formatter.macroAmount(totals.fat)]))
        }
        .frame(maxWidth: .infinity).padding(BakerSpacing.screen).bakerGroupCard()
    }

    private func macro(_ key: String, _ grams: Double) -> some View {
        VStack(spacing: 3) {
            Text(l10n.text(key)).bakerType(BakerType.foot).foregroundStyle(palette.ink2.color)
            Text(formatter.macroAmount(grams) + " " + l10n.text("meals.gramUnit"))
                .bakerType(BakerType.bodyMedium).monospacedDigit()
        }.frame(maxWidth: .infinity)
    }
}

/// A label with the symbol close to the text, for source lines.
struct LogTightLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon.imageScale(.small)
            configuration.title
        }
    }
}
