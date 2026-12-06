import SwiftUI
import BakerNutrition

/// "This meal": the foods so far, what they add up to, and what they do to today before
/// anything is saved. Each food can be weighed again or removed (with Undo) until Save.
struct NativeFoodBasketView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @LogPalette private var palette
    @State private var editing: FoodSelection?
    @State private var toast = BakerToastState()
    let model: FoodLogModel
    let dayCalories: Double
    /// The reference target, nil on a skipped diary (D1): then no reference line and never "over".
    let reference: Int?
    let l10n: BakerLocalization
    let formatter: NutritionFormatter
    let onSave: () async -> Void

    var body: some View {
        List {
            if model.basket.isEmpty {
                empty.logPlainRow()
            } else {
                hero.logPlainRow()
                ForEach(Array(model.basket.enumerated()), id: \.element.id) { index, line in
                    row(line)
                        .logGroupRow(isFirst: index == 0, isLast: index == model.basket.count - 1, inset: 14)
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            if !model.saveState.isEditingLocked {
                                Button(l10n.text("log.remove"), role: .destructive) { remove(line) }
                            }
                        }
                }
            }
            if model.saveState.errorKey != nil {
                Label(l10n.text("meals.saveUncertain"), systemImage: "exclamationmark.circle")
                    .bakerType(BakerType.foot)
                    .foregroundStyle(palette.ink.color)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, BakerSpacing.screen).padding(.top, 12)
                    .logPlainRow()
            }
            Color.clear.frame(height: 8).logPlainRow()
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 0)
        .accessibilityIdentifier("native-food-basket-sheet")
        .background(palette.background.color.ignoresSafeArea())
        .bakerFlowSheetChrome(title: l10n.text("feLog.thisMeal"), cancelTitle: l10n.text("common.cancel"),
                              saving: model.saveState.isSaving, cancelIdentifier: "native-food-basket-close") {
            dismiss()
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                BakerMealTimeControl(time: Binding(get: { model.loggedAt }, set: { model.selectTime($0) }),
                                     range: { model.timeRange() }, selectedPreset: model.destinationDay == model.today ? model.minutesAgo : nil,
                                     onSelectPreset: model.destinationDay == model.today ? { model.selectMinutesAgo($0) } : nil)
                .disabled(model.saveState.isEditingLocked)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { footer }
        .sheet(item: $editing) { line in
            NavigationStack {
                NativeFoodPortionSheet(initial: line, startInGrams: false, l10n: l10n, formatter: formatter, actionKey: "log.update") {
                    model.updateBasketLine($0)
                    editing = nil
                }
            }
            .presentationDragIndicator(.visible)
            .presentationDetents(dynamicTypeSize.isAccessibilitySize ? [.large] : [.fraction(0.84), .large])
        }
        .onDisappear { toast.dismiss(); model.clearRemoval() }
    }

    private var hero: some View {
        let totals = model.basketTotals
        return VStack(spacing: 8) {
            LogNutritionHero(totals: totals, formatter: formatter, l10n: l10n)
            dayPreview
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, BakerSpacing.screen).padding(.vertical, 18)
    }

    // MARK: - Rows

    private func row(_ line: FoodSelection) -> some View {
        let detail = FoodServingText.detail(label: line.portion.label, quantity: line.quantity, grams: line.grams, formatter: formatter)
        let calories = formatter.calories(line.totals.calories)
        return HStack(spacing: 8) {
            Button {
                BakerHaptic.selection.fire()
                editing = line
            } label: {
                let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))
                layout {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(line.food.name).bakerType(BakerType.bodyMedium)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                            .multilineTextAlignment(.leading)
                        Text(detail).bakerType(BakerType.foot).monospacedDigit()
                            .foregroundStyle(palette.textSecondary.color)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Text(calories).bakerType(BakerType.bodyMedium.weight(600)).monospacedDigit().fixedSize()
                }
                .foregroundStyle(palette.textPrimary.color)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(model.saveState.isEditingLocked)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(l10n.text("log.lineLabel", values: ["name": line.food.name, "serving": detail, "calories": calories]))
            .accessibilityHint(l10n.text("log.lineHint"))
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("native-food-basket-row")
            if !model.saveState.isEditingLocked {
                Button(role: .destructive) {
                    remove(line)
                } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 22))
                        .foregroundStyle(.red)
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(BakerPressStyle())
                .accessibilityLabel(l10n.text("foods.remove", values: ["name": line.food.name]))
            }
        }
        .padding(.leading, 14).padding(.trailing, 4).padding(.vertical, 10)
        .frame(minHeight: 64)
    }

    private func remove(_ line: FoodSelection) {
        BakerHaptic.light.fire()
        withAnimation(BakerMotion.resolved(BakerMotion.snap, reduceMotion: reduceMotion)) { model.remove(id: line.id) }
        toast.post(l10n.text("log.removed", values: ["name": line.food.name]),
                   accessibilityIdentifier: "native-food-basket-toast") {
            withAnimation(BakerMotion.resolved(BakerMotion.snap, reduceMotion: reduceMotion)) { model.undoRemoval() }
        }
    }

    // MARK: - Today

    private var dayPreview: some View {
        let day = FoodLogMoment.label(model.destinationDay, today: model.today, l10n: l10n)
        let total = formatter.calories(dayCalories + model.basketTotals.calories)
        return VStack(spacing: 2) {
            Text(l10n.text("feLog.dayBecomes", values: ["day": day, "total": total]))
            if let reference {
                Text(l10n.text("feLog.reference", values: ["target": formatter.calories(Double(reference))]))
            }
        }
        .bakerType(BakerType.metadataItalic)
        .monospacedDigit()
        .foregroundStyle(palette.ink2.color)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("native-food-basket-move")
    }

    // MARK: - Empty

    private var empty: some View {
        VStack(spacing: 18) {
            BakerActionButton(l10n.text("log.addFood"), role: .secondary, size: .compact, systemImage: "magnifyingglass") { dismiss() }
                .accessibilityIdentifier("native-basket-empty-add")
        }
        .frame(maxWidth: .infinity).padding(.horizontal, BakerSpacing.screen).padding(.vertical, 70)
    }

    // MARK: - Bottom

    private var footer: some View {
        VStack(spacing: 10) {
            BakerToastHost(state: toast).disabled(model.saveState.isEditingLocked)
            if !model.basket.isEmpty {
                HStack(spacing: 10) {
                    Button {
                        BakerHaptic.light.fire()
                        dismiss()
                    } label: {
                        Image(systemName: "plus").font(.system(size: 19, weight: .semibold))
                            .foregroundStyle(palette.textPrimary.color)
                            .frame(width: 52, height: 52)
                            .background(palette.fill.color, in: Circle())
                    }
                    .buttonStyle(BakerPressStyle())
                    .accessibilityLabel(l10n.text("log.addAnother"))
                    .disabled(model.saveState.isEditingLocked)
                    let title = l10n.text(model.saveState.errorKey == nil ? "v2.saveMeal" : "scan.retrySave")
                    BakerActionButton(title,
                              systemImage: "checkmark", loading: model.saveState.isSaving, tapHaptic: nil) {
                        Task { await onSave() }
                    }
                    .disabled(!model.canSave && !model.saveState.isSaving)
                    .accessibilityLabel(model.saveState.isSaving ? l10n.text("scan.saving") : title)
                    .accessibilityIdentifier("native-food-basket-save")
                }
                .padding(.horizontal, BakerSpacing.screen)
            }
        }
        .padding(.top, 8).padding(.bottom, 10)
        .background(palette.background.color.ignoresSafeArea())
        .animation(BakerMotion.resolved(BakerMotion.snap, reduceMotion: reduceMotion), value: model.removedName)
    }
}
