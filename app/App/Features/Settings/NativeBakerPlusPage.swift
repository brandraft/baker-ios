import SwiftUI
import StoreKit

struct NativeBakerPlusPage: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @Bindable var model: BakerPlusModel
    let l10n: BakerLocalization
    @State private var managing = false

    private var palette: BakerPalette { scheme == .dark ? BakerColors.dark : BakerColors.light }
    private var selectedProduct: BakerPlusProduct? { model.products.first { $0.plan == model.plan } }

    var body: some View {
        YouPage(title: l10n.text("plus.title")) {
            Text(l10n.text("plus.description"))
                .bakerType(BakerType.body)
                .foregroundStyle(palette.ink.color)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, BakerSpacing.screen)
                .padding(.bottom, 18)

            if model.isActive {
                YouGroup {
                    YouRowLabel(title: l10n.text("plus.active"))
                    YouDivider()
                    YouLinkRow(title: l10n.text("plus.manage")) {
                        BakerHaptic.selection.fire()
                        managing = true
                    }
                    .accessibilityIdentifier("baker-plus-manage")
                }
            } else {
                YouGroup {
                    ForEach(BakerPlusPlan.allCases, id: \.self) { plan in
                        if plan == .yearly { YouDivider() }
                        planRow(plan)
                    }
                }
                if let trial = selectedProduct?.introductoryOfferDescription {
                    YouFootnote(text: trial)
                }
                VStack(spacing: 8) {
                    let ctaKey = selectedProduct?.introductoryOfferDescription != nil ? "plus.startTrial" : "plus.subscribe"
                    BakerActionButton(l10n.text(ctaKey), loading: model.isBusy, disabled: selectedProduct == nil) {
                        Task { await model.purchase() }
                    }
                    .accessibilityIdentifier("baker-plus-subscribe")

                    if model.messageKey == "plus.loadFailed" {
                        BakerActionButton(l10n.text("common.retry"), role: .secondary, loading: model.isLoading, disabled: model.isBusy) {
                            Task { await model.load() }
                        }
                        .accessibilityIdentifier("baker-plus-retry")
                    }
                }
                .padding(.horizontal, BakerSpacing.screen)
                .padding(.top, 18)
            }

            if let key = model.messageKey {
                BakerCaption(l10n.text(key))
                    .padding(.horizontal, BakerSpacing.screen + 16)
                    .padding(.top, 6)
            }

            YouGroup {
                Button {
                    BakerHaptic.selection.fire()
                    Task { await model.restore() }
                } label: {
                    YouRowLabel(title: l10n.text("plus.restore"))
                }
                .buttonStyle(YouRowButtonStyle())
                .disabled(model.isBusy)
                .accessibilityIdentifier("baker-plus-restore")
                YouDivider()
                if let termsURL = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/") {
                    Link(destination: termsURL) {
                        YouRowLabel(title: l10n.text("settings.appleStandardEula"), chevron: true)
                    }
                    .buttonStyle(YouRowButtonStyle())
                    .accessibilityIdentifier("baker-plus-terms")
                }
                YouDivider()
                if let privacyURL = URL(string: "https://github.com/brandraft/baker-ios/blob/main/PRIVACY.md") {
                    Link(destination: privacyURL) {
                        YouRowLabel(title: l10n.text("settings.privacyPolicy"), chevron: true)
                    }
                    .buttonStyle(YouRowButtonStyle())
                    .accessibilityIdentifier("baker-plus-privacy")
                }
            }
            .padding(.top, 18)

            if !model.isActive {
                YouFootnote(text: l10n.text("plus.renewal"))
            }
        }
        .manageSubscriptionsSheet(isPresented: $managing)
        .task { await model.load() }
    }

    private func planRow(_ plan: BakerPlusPlan) -> some View {
        let product = model.products.first { $0.plan == plan }
        let selected = model.plan == plan
        return Button {
            BakerHaptic.selection.fire()
            model.plan = plan
        } label: {
            HStack(spacing: 12) {
                (typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout())) {
                    Text(l10n.text("plus." + plan.rawValue))
                        .bakerType(BakerType.body)
                        .foregroundStyle(palette.ink.color)
                    if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                    if let price = product?.displayPrice {
                        Text(price)
                            .bakerType(BakerType.body)
                            .monospacedDigit()
                            .foregroundStyle(palette.ink.color)
                    } else if model.isLoading {
                        ProgressView().controlSize(.small)
                    } else {
                        Text(l10n.text("plus.priceUnavailable"))
                            .bakerType(BakerType.metadata)
                            .foregroundStyle(palette.ink2.color)
                    }
                }
                if typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                Image(systemName: "checkmark")
                    .foregroundStyle(palette.ink.color)
                    .opacity(selected ? 1 : 0)
                    .accessibilityHidden(true)
            }
            .youRow(8)
            .contentShape(Rectangle())
        }
        .buttonStyle(YouRowButtonStyle())
        .disabled(model.isBusy)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("baker-plus-" + plan.rawValue)
    }
}

struct BakerPlusPresentation: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    let subscription: BakerPlusModel?
    @Binding var presented: Bool
    var l10n: BakerLocalization = .shared
    var onDismiss: () -> Void = {}

    func body(content: Content) -> some View {
        content.sheet(isPresented: $presented, onDismiss: onDismiss) {
            if let subscription {
                NavigationStack {
                    NativeBakerPlusPage(model: subscription, l10n: l10n)
                        .bakerReadOnlySheetChrome(title: l10n.text("plus.title"), doneIdentifier: "baker-plus-done") {
                            presented = false
                        }
                }
                .dynamicTypeSize(typeSize)
                .preferredColorScheme(scheme)
                .environment(\.colorScheme, scheme)
                .presentationDragIndicator(.visible)
            }
        }
    }
}
