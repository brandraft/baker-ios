import SwiftUI
import BakerNutrition
import UIKit

/// Food logging uses the same paper, type and native navigation as Today and review.
/// Lists retain platform scrolling, field editing, context menus and swipe actions.
private struct NativeFoodPaper: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    let title: String
    let back: String
    let navigationEnabled: Bool
    let l10n: BakerLocalization

    func body(content: Content) -> some View {
        content
            .bakerType(BakerType.body)
            .foregroundStyle((colorScheme == .dark ? BakerColors.dark : BakerColors.light).textPrimary.color)
            .tint(BakerSemanticColor.primaryLabel.color)
            .scrollContentBackground(.hidden)
            .bakerPaperGround()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
            .navigationBarBackButtonHidden(!navigationEnabled)
            .toolbar {
                if back != l10n.text("common.back") {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(l10n.text("common.cancel")) { dismiss() }
                            .disabled(!navigationEnabled)
                            .accessibilityIdentifier("native-food-back")
                    }
                }
            }

    }
}

/// Native editing controls on the same flat paper as food lists.
struct NativePaperForm<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View {
        List {
            content().listRowBackground(Color.clear)
                .listRowSeparatorTint(BakerSemanticColor.separator.color)
                .listSectionSeparator(.hidden)
        }
        // Grouped, not plain: plain lists pin section headers with no ground, so they float over rows.
        .listStyle(.grouped)
        .scrollDismissesKeyboard(.interactively)
        .scrollContentBackground(.hidden)
        .bakerType(BakerType.body)
        // Keep native row/footer hierarchy; a form-wide foreground makes help text as dark as rows.
        .buttonStyle(NativePaperRowButtonStyle())
        .tint(BakerSemanticColor.primaryLabel.color)
        .bakerPaperGround()
    }
}

private struct NativePaperRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(configuration.role == .destructive ? BakerBrand.action : BakerSemanticColor.primaryLabel.color)
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

extension View {
    func foodPaper(title: String, l10n: BakerLocalization, back: String? = nil, navigationEnabled: Bool = true) -> some View {
        modifier(NativeFoodPaper(title: title, back: back ?? l10n.text("common.back"), navigationEnabled: navigationEnabled,
                                 l10n: l10n))
    }

    func foodPaperRows() -> some View {
        listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 12, leading: 20, bottom: 12, trailing: 20))
            .listRowSeparatorTint(BakerSemanticColor.separator.color)
            .listSectionSeparator(.hidden)
    }
}

extension View {
    /// A paper title band content scrolls under. On iOS 26 it is a safe-area bar, so the
    /// band cuts scrolled content cleanly with the edge effect off; a plain inset let the soft
    /// edge blur half a heading through the title, which read as overlapping text.
    @ViewBuilder
    func bakerTitleBar<Bar: View>(@ViewBuilder _ bar: () -> Bar) -> some View {
        if #available(iOS 26.0, *) {
            safeAreaInset(edge: .top, spacing: 0, content: bar)
                .scrollEdgeEffectHidden(true, for: .top)
        } else {
            safeAreaInset(edge: .top, spacing: 0, content: bar)
        }
    }
}

/// The existing food title treatment, shared by native forms and pushed pages.
private struct NativePageTitle: ViewModifier {
    let title: String
    var trailing: AnyView? = nil
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    func body(content: Content) -> some View {
        content
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .bakerTitleBar {
                (dynamicTypeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
                    : AnyLayout(HStackLayout(spacing: 12))) {
                    Text(title)
                        .bakerType(BakerType.title)
                        .foregroundStyle(BakerSemanticColor.primaryLabel.color)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let trailing { trailing }
                }
                .padding(.horizontal, BakerSpacing.screen)
                .padding(.vertical, 12)
                .bakerPaperGround()
            }
    }
}
extension View {
    func bakerPageTitle(_ title: String) -> some View { modifier(NativePageTitle(title: title)) }
    func bakerPageTitle<Trailing: View>(_ title: String, @ViewBuilder trailing: () -> Trailing) -> some View {
        modifier(NativePageTitle(title: title, trailing: AnyView(trailing())))
    }
}

private struct NativeDraftGuard: ViewModifier {
    let isDirty: Bool
    let isBusy: Bool
    func body(content: Content) -> some View {
        content.background {
            BakerDraftDismissal(isDirty: isDirty, isBusy: isBusy, title: BakerLocalization().text("common.discardChanges"),
                                message: BakerLocalization().text("common.discardMessage"), onDiscard: nil)
                .frame(width: 0, height: 0).allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}
extension View {
    func bakerDraftGuard(isDirty: Bool, isBusy: Bool = false) -> some View {
        modifier(NativeDraftGuard(isDirty: isDirty, isBusy: isBusy))
    }
}

// MARK: - Log (S4): the parts the hub, results, portion, basket, quick add and new food share

/// The palette for the current scheme; the log screens draw with the prototype's tokens.
@propertyWrapper
struct LogPalette: DynamicProperty {
    @Environment(\.colorScheme) private var scheme
    var wrappedValue: BakerPalette { scheme == .dark ? BakerColors.dark : BakerColors.light }
}

extension View {
    func logCard(_ palette: BakerPalette, radius: CGFloat = 16) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return clipShape(shape)
            .background {
                shape.fill(palette.surfaceCard.color)
                    .shadow(color: .black.opacity(palette == BakerColors.light ? 0.03 : 0), radius: 3, y: 1)
            }
            .overlay { shape.strokeBorder(palette.rule.color, lineWidth: 0.5).allowsHitTesting(false) }
    }
}

extension View {
    /// A bottom pill's footer ground: solid paper behind the whole padded container, and the fade
    /// drawn strictly above it, so nothing scrolled ever shows through the pill (AX5 included).
    func bakerFooterGround(_ palette: BakerPalette, fade: CGFloat = 18) -> some View {
        bakerFooterGround(palette.background.color, fade: fade)
    }

    func bakerFooterGround(_ ground: Color, fade: CGFloat = 18) -> some View {
        // The ground only paints: touches pass through it, as the scan bar's always did, so a row
        // partly under the footer still opens (UI tests tap such rows).
        background { ground.ignoresSafeArea(edges: .bottom).allowsHitTesting(false).accessibilityHidden(true) }
            .overlay(alignment: .top) {
                LinearGradient(colors: [ground.opacity(0), ground], startPoint: .top, endPoint: .bottom)
                    .frame(height: fade).offset(y: -fade)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
    }
}

/// `.chip`: a 34 pt capsule; on is ink on the page colour.
struct LogChip: View {
    @LogPalette private var palette
    let title: String
    let isOn: Bool
    var type = BakerType.sub
    let action: () -> Void
    var body: some View {
        Button {
            BakerHaptic.selection.fire()
            action()
        } label: {
            Text(title).bakerType(type).fontWeight(.medium).lineLimit(1)
                .padding(.horizontal, 14).frame(minHeight: 44)
                .foregroundStyle(isOn ? palette.background.color : palette.textPrimary.color)
                .background(isOn ? palette.textPrimary.color : palette.fill.color, in: Capsule())
        }
        .buttonStyle(BakerPressStyle())
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// `.log-h`: a serif section heading, an optional symbol, and a count on the right.
struct LogSectionHeader: View {
    @LogPalette private var palette
    let title: String
    var systemImage: String?
    var trailing: String?
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if let systemImage {
                Image(systemName: systemImage).font(.system(.caption, weight: .medium)).accessibilityHidden(true)
            }
            Text(title.uppercased()).bakerType(BakerType.cap.tracked(0.9)).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if let trailing {
                Text(trailing).bakerType(BakerType.foot).monospacedDigit().foregroundStyle(palette.textSecondary.color)
            }
        }
        .foregroundStyle(palette.ink3.color)
        .padding(.horizontal, BakerSpacing.screen)
        .padding(.top, 22).padding(.bottom, 10)
    }
}

/// A collapsible section header for Log hub lists (`Often`, `Recipes`, `Yours`).
/// Uses a rotating disclosure chevron (`chevron.down`) distinct from navigation arrows (`›`),
/// 44 pt minimum tap targets, and stacked layout at accessibility text sizes.
struct LogCollapsibleSectionHeader: View {
    @LogPalette private var palette
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let title: String
    var systemImage: String?
    let count: String
    @Binding var isExpanded: Bool
    let l10n: BakerLocalization
    let identifier: String
    var trailingActionTitle: String?
    var trailingActionLabel: String?
    var trailingActionIdentifier: String?
    var onTrailingAction: (() -> Void)?

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 8))
        layout {
            Button {
                BakerHaptic.selection.fire()
                withAnimation(reduceMotion ? nil : BakerMotion.snap) {
                    isExpanded.toggle()
                }
            } label: {
                HStack(alignment: .center, spacing: 8) {
                    if let systemImage {
                        Image(systemName: systemImage).font(.system(.caption, weight: .medium)).accessibilityHidden(true)
                    }
                    Text(title.uppercased())
                        .bakerType(BakerType.cap.tracked(0.9))
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    HStack(spacing: 6) {
                        Text(count).bakerType(BakerType.foot).monospacedDigit().foregroundStyle(palette.textSecondary.color)
                        Image(systemName: "chevron.down")
                            .font(.system(.caption2, weight: .semibold))
                            .foregroundStyle(palette.textTertiary.color)
                            .rotationEffect(.degrees(isExpanded ? 180 : 0))
                            .accessibilityHidden(true)
                    }
                    .fixedSize()
                }
                .foregroundStyle(palette.ink3.color)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityAddTraits(.isHeader)
            .accessibilityLabel("\(title), \(count)")
            .accessibilityValue(l10n.text(isExpanded ? "s10.expanded" : "s10.collapsed"))
            .accessibilityIdentifier(identifier)

            if let trailingActionTitle, let onTrailingAction {
                Button {
                    BakerHaptic.light.fire()
                    onTrailingAction()
                } label: {
                    HStack(spacing: 3) {
                        Text(trailingActionTitle).bakerType(BakerType.foot)
                        Text("›").bakerType(BakerType.foot).accessibilityHidden(true)
                    }
                    .foregroundStyle(palette.textSecondary.color)
                    .padding(.leading, dynamicTypeSize.isAccessibilitySize ? 0 : 8)
                    .frame(minWidth: 44, minHeight: 44, alignment: dynamicTypeSize.isAccessibilitySize ? .leading : .trailing)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .fixedSize(horizontal: !dynamicTypeSize.isAccessibilitySize, vertical: false)
                .accessibilityLabel(trailingActionLabel ?? trailingActionTitle)
                .accessibilityIdentifier(trailingActionIdentifier ?? "\(identifier)-action")
            }
        }
        .padding(.horizontal, BakerSpacing.screen)
        .padding(.top, 10)
        .padding(.bottom, isExpanded ? 4 : 2)
        .overlay(alignment: .bottom) {
            if !isExpanded {
                Rectangle()
                    .fill(palette.rule.color)
                    .frame(height: 0.5)
                    .padding(.horizontal, BakerSpacing.screen)
                    .accessibilityHidden(true)
            }
        }
    }
}

/// The plus stages the exact serving printed beside it.
private struct LogPlusButton: View {
    @LogPalette private var palette
    let label: String
    let action: () -> Void
    var body: some View {
        Button(action: {
            BakerHaptic.light.fire()
            action()
        }) {
            Image(systemName: "plus").font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.ink.color)
                .frame(width: 30, height: 30).background(palette.paper2.color, in: Circle())
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// One food row: lead, name and serving, calories, and the plus.
struct LogFoodRow: View {
    @LogPalette private var palette
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let name: AttributedString
    let detail: String
    let calories: String
    var lineLimit = 2
    let openLabel: String
    let identifier: String
    let addLabel: String
    let onOpen: () -> Void
    let onAdd: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button {
                BakerHaptic.selection.fire()
                onOpen()
            } label: {
                let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))
                layout {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name).bakerType(BakerType.bodyMedium)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : lineLimit)
                            .multilineTextAlignment(.leading)
                        if !detail.isEmpty {
                            Text(detail).bakerType(BakerType.foot).monospacedDigit()
                                .foregroundStyle(palette.ink2.color)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Text(calories).bakerType(BakerType.bodyMedium.weight(600)).monospacedDigit()
                        .fixedSize()
                }
                .foregroundStyle(palette.textPrimary.color)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(openLabel)
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier(identifier)
            LogPlusButton(label: addLabel, action: onAdd)
                .accessibilityIdentifier("add-" + identifier)
        }
        .padding(.leading, 14).padding(.trailing, 8).padding(.vertical, 10)
        .frame(minHeight: 64)
    }
}

/// Draws one segment of the surrounding group card.
struct LogGroupRowBackground: View {
    @LogPalette private var palette
    let isFirst: Bool
    let isLast: Bool
    var inset: CGFloat = 14
    var body: some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: isFirst ? 16 : 0, bottomLeadingRadius: isLast ? 16 : 0,
                                           bottomTrailingRadius: isLast ? 16 : 0, topTrailingRadius: isFirst ? 16 : 0,
                                           style: .continuous)
        // Extend adjacent edges outside the row, so only the group's perimeter casts a shadow.
        let top: CGFloat = isFirst ? 0 : -6
        let bottom: CGFloat = isLast ? 0 : -6
        shape.fill(palette.surfaceCard.color)
            .overlay { shape.strokeBorder(palette.rule.color, lineWidth: 0.5) }
            .shadow(color: .black.opacity(palette == BakerColors.light ? 0.03 : 0), radius: 3, y: 1)
            .padding(.top, top).padding(.bottom, bottom)
            .overlay(alignment: .top) {
                if !isFirst {
                    Rectangle().fill(palette.rule.color).frame(height: 0.5).padding(.leading, inset)
                }
            }
            .padding(.horizontal, BakerSpacing.screen)
            .clipped()
    }
}

extension View {
    /// A row inside a grouped card in a plain list.
    func logGroupRow(isFirst: Bool, isLast: Bool, inset: CGFloat = 14) -> some View {
        listRowBackground(LogGroupRowBackground(isFirst: isFirst, isLast: isLast, inset: inset))
            .listRowInsets(EdgeInsets(top: 0, leading: BakerSpacing.screen, bottom: 0, trailing: BakerSpacing.screen))
            .listRowSeparator(.hidden)
    }

    /// A full-width list row with no ground, for headings, tiles and controls.
    func logPlainRow() -> some View {
        listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
            .listRowSeparator(.hidden)
    }
}

struct LogBasketBar: View {
    @LogPalette private var palette
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let lines: [FoodSelection]
    let calories: Double
    let accessibilityLabel: String
    let saveTitle: String
    let canSave: Bool
    let saving: Bool
    let formatter: NutritionFormatter
    let l10n: BakerLocalization
    let onOpen: () -> Void
    let onSave: () -> Void

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        layout {
            Button {
                BakerHaptic.light.fire()
                onOpen()
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(l10n.text("v2.review")).bakerType(BakerType.bodyMedium)
                    Text(l10n.text(lines.count == 1 ? "feLog.itemCountOne" : "feLog.itemCount",
                                   values: ["count": formatter.integer(lines.count)]) + " · " +
                         l10n.text("log.kcalValue", values: ["calories": formatter.calories(calories)]))
                        .bakerType(BakerType.foot).monospacedDigit()
                        .contentTransition(reduceMotion ? .identity : .numericText(value: calories))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .foregroundStyle(palette.ink.color)
            }
            .buttonStyle(.bordered).controlSize(.large).buttonBorderShape(.capsule)
            .tint(palette.ink.color)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityLabel)
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("native-food-basket")

            BakerActionButton(saveTitle, systemImage: "checkmark", loading: saving, tapHaptic: nil, action: onSave)
            .disabled(!canSave && !saving)
            .accessibilityIdentifier("native-food-save")
        }
        .padding(.horizontal, 16)
        .padding(.top, 8).padding(.bottom, 8)
    }
}
