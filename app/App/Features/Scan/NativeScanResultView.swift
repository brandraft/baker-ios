import SwiftUI
import BakerNutrition

// MARK: - The photo and its stickers

/// Reads a capture, a library pick or a bundled fixture photo, on the device only.
enum NativeScanPhotoStore {
    private static let cache = NSCache<NSString, UIImage>()

    static func image(_ imageURI: String) -> UIImage? {
        if let cached = cache.object(forKey: imageURI as NSString) { return cached }
        guard let url = URL(string: imageURI) else { return nil }
        let image: UIImage?
        switch url.scheme {
        case "asset":
            image = UIImage(named: (url.host ?? url.path).trimmingCharacters(in: CharacterSet(charactersIn: "/")))
        case "mock":
            image = UIImage(named: "ChickenKabsaFixture")
        default:
            image = url.isFileURL ? UIImage(contentsOfFile: url.path) : nil
        }
        if let image { cache.setObject(image, forKey: imageURI as NSString) }
        return image
    }

    /// A circular sticker's square, cut from the photo at the item's region.
    static func sticker(_ imageURI: String, region: ScanPhotoRegion) -> UIImage? {
        let key = "\(imageURI)#\(region.center.x),\(region.center.y),\(region.radius)" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        guard let photo = image(imageURI), let cgImage = photo.cgImage else { return nil }
        let rect = region.pixelRect(width: Double(cgImage.width), height: Double(cgImage.height))
        guard let cut = cgImage.cropping(to: rect) else { return nil }
        let sticker = UIImage(cgImage: cut, scale: photo.scale, orientation: photo.imageOrientation)
        cache.setObject(sticker, forKey: key)
        return sticker
    }
}

struct NativeScanEvidenceImage: View {
    let imageURI: String

    var body: some View {
        if let image = NativeScanPhotoStore.image(imageURI) {
            Image(uiImage: image).resizable().scaledToFill()
        } else {
            BakerSemanticColor.secondaryGroupedPage.color
        }
    }
}

/// A circular cut-out of the user's own photo: the food the model pointed at.
struct NativeScanSticker: View {
    let imageURI: String
    let region: ScanPhotoRegion
    let diameter: CGFloat

    var body: some View {
        Group {
            if let sticker = NativeScanPhotoStore.sticker(imageURI, region: region) {
                Image(uiImage: sticker).resizable().scaledToFill()
            } else {
                Color.gray.opacity(0.3)
            }
        }
        .frame(width: diameter, height: diameter)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }
}

/// The original description and grams stay visible when the user changes a match.
struct NativeScanSaid: View {
    let perceived: PerceivedItem
    let l10n: BakerLocalization
    let formatter: NutritionFormatter
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let palette = colorScheme == .dark ? BakerColors.dark : BakerColors.light
        Text(l10n.text("feScan.model", values: ["said": perceived.description, "grams": formatter.number(perceived.grams)]))
            .bakerType(BakerType.foot).monospacedDigit()
            .foregroundStyle(palette.ink2.color)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(l10n.text("camera.saidLabel", values: [
            "said": perceived.description, "grams": formatter.number(perceived.grams),
            "sure": perceived.confidence.map { l10n.text(ScanConfidenceLevel(confidence: $0).reviewKey).lowercased() } ?? "",
        ]))
    }
}

/// Buttons sink to 96.5% while held.
struct NativeScanPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.965 : 1)
            .animation(BakerMotion.resolved(BakerMotion.press, reduceMotion: reduceMotion), value: configuration.isPressed)
    }
}

/// Maps the existing size-based call sites to the bundled typefaces.
extension View {
    /// design.md §4 allows two weights, 400 and 500: medium and heavier all map to 500.
    func nativeFont(size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default, italic: Bool = false) -> some View {
        bakerType(Self.nativeType(size: size, weight: weight, design: design, italic: italic))
    }

    static func nativeType(size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default, italic: Bool = false) -> BakerTypeToken {
        let style: Font.TextStyle = size >= 34 ? .largeTitle : size >= 20 ? .title3 : size >= 17 ? .body : .footnote
        let weightValue: Double = weight == .regular || weight == .light || weight == .thin || weight == .ultraLight ? 400 : 500
        return BakerTypeToken(face: design == .serif ? .serif : .sans, size: size, weight: weightValue, textStyle: style, italic: italic)
    }
}

extension BakerMacro {
    var scanLetterKey: String {
        switch self {
        case .protein: "feScan.p"
        case .carbs: "feScan.c"
        case .fat: "feScan.f"
        }
    }
}

/// How long a toast stays: long enough to read, longer with VoiceOver.
enum NativeToastTiming {
    @MainActor static var duration: Duration { .seconds(BakerMotion.toastDuration(voiceOver: UIAccessibility.isVoiceOverRunning)) }
}

// MARK: - Review

/// Where a review came from: the photo it shows, or the words the user typed.
enum NativeScanReviewSource: Equatable {
    case photo(imageURI: String)
    case description(String)
}

/// The review: the photo's own cut-outs, the food each matched, what the model said and how sure
/// it was, and the user's grams. Nothing saves unseen, and an unnamed food blocks Save. Every
/// number comes from the chosen foods' per-100 g values.
struct NativeScanReviewView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    @State private var model: ScanReviewModel
    @State private var editing: ScanReviewItemTarget?
    @State private var appliedDevStage = false
    @State private var removalToast: UUID?

    private let proofBottomID = "native-scan-result-proof-bottom"
    let loggedAt: Date?
    @State private var showSaveError = false
    let daySummary: DashboardSummary?
    let source: NativeScanReviewSource
    /// Inside the food search's navigation stack (descriptions) rather than a full-screen cover.
    let embedded: Bool
    let devStage: ScanReviewDevStage?
    let regions: [Int: ScanPhotoRegion]
    let l10n: BakerLocalization
    let formatter: NutritionFormatter
    let proofScrollAnchor: DevProofScrollAnchor?
    let onCancel: () -> Void
    let onRetake: (() -> Void)?
    let onAccepted: (([ScanReviewItem], MealAnalysis) -> Void)?
    let onSaved: (Meal) -> Void

    init(
        model: @autoclosure @escaping () -> ScanReviewModel,
        source: NativeScanReviewSource,
        embedded: Bool = false,
        loggedAt: Date? = nil,
        daySummary: DashboardSummary? = nil,
        devStage: ScanReviewDevStage? = nil,
        regions: [Int: ScanPhotoRegion] = [:],
        l10n: BakerLocalization,
        formatter: NutritionFormatter,
        proofScrollAnchor: DevProofScrollAnchor? = nil,
        onCancel: @escaping () -> Void,
        onRetake: (() -> Void)? = nil,
        onAccepted: (([ScanReviewItem], MealAnalysis) -> Void)? = nil,
        onSaved: @escaping (Meal) -> Void
    ) {
        _model = State(wrappedValue: model())
        self.loggedAt = loggedAt
        self.daySummary = daySummary
        self.source = source
        self.embedded = embedded
        self.devStage = devStage
        self.regions = regions
        self.l10n = l10n
        self.formatter = formatter
        self.proofScrollAnchor = proofScrollAnchor
        self.onCancel = onCancel
        self.onRetake = onRetake
        self.onAccepted = onAccepted
        self.onSaved = onSaved
    }

    private var palette: BakerPalette { colorScheme == .dark ? BakerColors.dark : BakerColors.light }

    private var imageURI: String? {
        if case .photo(let uri) = source { return uri }
        return nil
    }

    var body: some View {
        if embedded {
            content
                .bakerPageTitle(l10n.text("v2.review"))
                .navigationBarTitleDisplayMode(.inline)
                .navigationBarBackButtonHidden(model.saveState.isLocked)
                .bakerDraftGuard(isDirty: true, isBusy: model.saveState.isLocked)
        } else {
            NavigationStack {
                content
                    .bakerFlowSheetChrome(title: loggedAt.map { EntryTimestampFormatter.clockString(for: $0) } ?? l10n.text("v2.review"),
                                          isDirty: true, onCancel: onCancel)
                    .toolbar {
                        if let onRetake {
                            ToolbarItem(placement: .primaryAction) {
                                Button(l10n.text("camera.retake"), action: onRetake)
                                    .disabled(model.isEditingLocked)
                                    .accessibilityIdentifier("native-scan-retake")
                            }
                        }
                    }
            }
            .disabled(model.saveState.isLocked)
            .bakerDraftGuard(isDirty: false, isBusy: model.saveState.isLocked)
        }
    }

    private var content: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    evidence
                        // A marker for tests; an identifier on a container would replace its children's.
                        .background { Color.clear.accessibilityElement().accessibilityIdentifier("native-scan-result-cover") }
                    switch model.loadState {
                    case .loading:
                        HStack(spacing: 10) {
                            ProgressView()
                            Text(l10n.text("scan.matching")).bakerType(BakerType.sub).foregroundStyle(palette.textSecondary.color)
                        }
                        .padding(.vertical, 24)
                        .padding(.horizontal, BakerSpacing.screen)
                        .accessibilityIdentifier("native-scan-matching")
                    case .failed:
                        VStack(alignment: .leading, spacing: 8) {
                            BakerCaption(l10n.text("foods.loadFailed"))
                            Button(l10n.text("common.retry")) { Task { await model.load() } }
                        }
                        .padding(.horizontal, BakerSpacing.screen)
                        .padding(.top, 16)
                    case .ready:
                        summary.padding(.horizontal, BakerSpacing.screen)
                        list.padding(.horizontal, BakerSpacing.screen)
                        portionChips
                    }
                    if proofScrollAnchor == .bottom {
                        Color.clear.frame(height: 1).id(proofBottomID)
                    }
                }
                .padding(.vertical, 8)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { saveBar(proxy) }
            .overlay(alignment: .bottom) { toast.padding(.bottom, 104) }
            .onAppear { scrollProofToBottom(proxy) }
            .onChange(of: proofScrollAnchor) { _, _ in scrollProofToBottom(proxy) }
            .onChange(of: model.loadState) { _, _ in scrollProofToBottom(proxy) }
        }
        .background(palette.background.color.ignoresSafeArea())
        .onChange(of: model.saveState.errorKey) { _, key in showSaveError = key != nil }
        .alert(l10n.text("meals.saveUncertain"), isPresented: $showSaveError) {
            Button(l10n.text("common.ok"), role: .cancel) {}
                .accessibilityIdentifier("native-scan-save-error")
        }
        .sheet(item: $editing) { target in
            NativeScanItemSheet(model: model, target: target, imageURI: imageURI, regions: regions, l10n: l10n, formatter: formatter,
                                onRemoved: showRemovalToast,
                                onChangeFood: { id in
                                    Task { @MainActor in
                                        try? await Task.sleep(for: .seconds(BakerMotion.sheetHandoff))
                                        editing = .item(id)
                                    }
                                })
                .presentationDetents(target.isWeighing && !dynamicTypeSize.isAccessibilitySize ? [.height(540), .large] : [.large])
                .dynamicTypeSize(dynamicTypeSize)
                .presentationDragIndicator(.visible)
                .presentationBackground(palette.background.color)
                .preferredColorScheme(colorScheme)
        }
        .task {
            await model.load()
            applyDevStage()
        }
    }

    private func scrollProofToBottom(_ proxy: ScrollViewProxy) {
        guard proofScrollAnchor == .bottom else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 300_000_000)
            proxy.scrollTo(proofBottomID, anchor: .bottom)
        }
    }

    private func applyDevStage() {
        guard !appliedDevStage, model.loadState == .ready else { return }
        appliedDevStage = true
        switch devStage {
        case .weigh:
            if let item = model.items.first(where: { $0.analysisIndex == 1 && $0.isMatched }) ?? model.items.first(where: \.isMatched) {
                if DevRouteGate.isEnabled { model.setGrams(250, for: item.id) }
                editing = .weigh(item.id)
            }
        case .changeMatch:
            // The per-100 g picker as the design shows it: a matched food with alternatives.
            if let item = model.items.first(where: { $0.isMatched && !$0.candidates.isEmpty }) ?? model.items.first { editing = .item(item.id) }
        case .photoReview, nil: break
        }
    }

    // MARK: Evidence

    @ViewBuilder
    private var evidence: some View {
        switch source {
        case .photo(let imageURI):
            photoBand(imageURI)
        case .description(let text):
            VStack(alignment: .leading, spacing: 6) {
                BakerCaption(l10n.text("describe.youWrote"))
                Text("“\(text)”")
                    .bakerType(BakerType.title3)
                    .foregroundStyle(palette.textPrimary.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .bakerGroupCard()
            .padding(.horizontal, BakerSpacing.screen)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("native-scan-description")
        }
    }

    private func photoBand(_ imageURI: String) -> some View {
        Color.clear.aspectRatio(4 / 2.1, contentMode: .fit)
            .overlay { NativeScanEvidenceImage(imageURI: imageURI) }.clipped()
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .padding(.horizontal, BakerSpacing.screen)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(l10n.text("camera.yourPhoto"))
            .accessibilityAddTraits(.isImage)
    }

    // MARK: Summary

    private var summary: some View {
        let totals = model.totals
        let open = model.unmatchedCount
        let totalLabel: String = switch open {
        case 0: l10n.text("camera.totalLabel", values: ["count": formatter.calories(totals.calories)])
        case 1: l10n.text("camera.totalOpenOne", values: ["count": formatter.calories(totals.calories)])
        default: l10n.text("camera.totalOpenMany", values: ["count": formatter.calories(totals.calories), "open": open])
        }
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 14))
            : AnyLayout(HStackLayout(alignment: .bottom, spacing: 12))
        return VStack(alignment: .leading, spacing: 6) {
            layout {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(formatter.calories(totals.calories))
                            .bakerType(BakerType.heroCompact.tracked(-1.68))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                            .contentTransition(reduceMotion ? .identity : .numericText())
                        Text(l10n.text("v2.kcal")).bakerType(BakerType.sub).foregroundStyle(palette.textSecondary.color)
                    }
                    .foregroundStyle(palette.textPrimary.color)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(totalLabel)
                    let macros = dynamicTypeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                        : AnyLayout(HStackLayout(spacing: 12))
                    macros {
                        macro(.protein, totals.protein)
                        macro(.carbs, totals.carbs)
                        macro(.fat, totals.fat)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(l10n.text("fe.macroGrams", values: [
                        "p": formatter.number(totals.protein.rounded()), "c": formatter.number(totals.carbs.rounded()),
                        "f": formatter.number(totals.fat.rounded()),
                    ]))
                }
                if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 0) }
                if totals.protein + totals.carbs + totals.fat > 0 {
                    BakerMacroSquare(protein: totals.protein, carbs: totals.carbs, fat: totals.fat, seamColor: palette.surfaceCard.color)
                        .frame(width: 44, height: 44)
                }
            }
            if let daySummary {
                Text(l10n.text("feScan.dayTotal", values: ["count": formatter.calories(daySummary.consumedCalories + totals.calories)]))
                    .bakerType(BakerType.metadata).foregroundStyle(palette.ink2.color)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .bakerGroupCard()
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("native-scan-total")
    }

    private func macro(_ macro: BakerMacro, _ grams: Double) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(formatter.number(grams.rounded())).bakerType(BakerType.bodyMedium).monospacedDigit()
            Text(l10n.text(macro.scanLetterKey)).bakerType(BakerType.foot).foregroundStyle(palette.ink2.color)
        }
    }

    // MARK: Rows

    private var list: some View {
        VStack(spacing: 12) {
            VStack(spacing: 0) {
                ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
                    Group {
                        if item.isMatched { matchedRow(item, index: index) } else { unmatchedRow(item, index: index) }
                    }
                    .overlay(alignment: .top) {
                        if index > 0 { Rectangle().fill(palette.hairline.color).frame(height: 0.5).padding(.leading, 12) }
                    }
                    .id(item.id)
                }
            }
            .bakerGroupCard()
            BakerActionButton(l10n.text("camera.addFood"), role: .secondary, systemImage: "plus") {
                editing = .add
            }
            .accessibilityIdentifier("native-scan-add-food")
        }
        .disabled(model.isEditingLocked)
    }

    private func matchedRow(_ item: ScanReviewItem, index: Int) -> some View {
        let selection = item.selection
        let name = selection?.food.name ?? ""
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 12))
        return layout {
            HStack(alignment: dynamicTypeSize.isAccessibilitySize ? .top : .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Button {
                        BakerHaptic.light.fire()
                        editing = .item(item.id)
                    } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 3) {
                            Text(name)
                                .bakerType(BakerType.bodyMedium)
                                .foregroundStyle(palette.textPrimary.color)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                            Image(systemName: "chevron.up.chevron.down")
                                .nativeFont(size: 10, weight: .semibold)
                                .foregroundStyle(palette.textTertiary.color)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(l10n.text("camera.changeFoodLabel", values: ["name": name]))
                    .accessibilityIdentifier("native-scan-item-\(index)")
                    if let perceived = item.perceived,
                       selection?.food.source != ScanReviewMatcher.aiEstimateSource {
                        NativeScanSaid(perceived: perceived, l10n: l10n, formatter: formatter)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            VStack(alignment: dynamicTypeSize.isAccessibilitySize ? .leading : .trailing, spacing: 5) {
                Button {
                    BakerHaptic.light.fire()
                    editing = .weigh(item.id)
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text(formatter.number(selection?.grams ?? 0)).nativeFont(size: 15, weight: .semibold).monospacedDigit()
                        Text(l10n.text("scale.grams")).nativeFont(size: 13, weight: .medium).foregroundStyle(palette.textSecondary.color)
                    }
                    .foregroundStyle(palette.textPrimary.color)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 32)
                    .background(palette.paper2.color, in: Capsule())
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(NativeScanPressStyle())
                .accessibilityLabel(l10n.text("camera.weighLabel", values: ["grams": formatter.number(selection?.grams ?? 0)]))
                .accessibilityIdentifier("native-scan-weigh-\(index)")
                Text("\(formatter.calories(selection?.totals.calories ?? 0)) \(l10n.text("v2.kcal"))")
                    .bakerType(BakerType.foot).monospacedDigit()
                    .foregroundStyle(palette.textSecondary.color)
                    .padding(.trailing, 2)
                    .padding(.top, -6)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .frame(minHeight: 74)
    }

    private func unmatchedRow(_ item: ScanReviewItem, index: Int) -> some View {
        let said = item.perceived?.description ?? l10n.text("scan.noMatch")
        let grams = item.perceived?.grams ?? 0
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        return layout {
            VStack(alignment: .leading, spacing: 4) {
                // The words open Choose food, like a matched row's name; VoiceOver hears the whole state here.
                Button {
                    BakerHaptic.light.fire()
                    editing = .item(item.id)
                } label: {
                    Text(l10n.text("s5.noMatch"))
                        .nativeFont(size: 17, weight: .medium, italic: true)
                        .tracking(-0.17)
                        .foregroundStyle(palette.textPrimary.color)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(l10n.text("camera.unmatchedLabel", values: ["said": said, "grams": formatter.number(grams)]))
                .accessibilityIdentifier("native-scan-item-\(index)")
                if let perceived = item.perceived {
                    NativeScanSaid(perceived: perceived, l10n: l10n, formatter: formatter)
                }
                let fix = dynamicTypeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                    : AnyLayout(HStackLayout(spacing: 8))
                fix {
                    BakerActionButton(l10n.text("camera.chooseFood"), size: .compact, systemImage: "magnifyingglass") {
                        editing = .item(item.id)
                    }
                    .accessibilityIdentifier("native-scan-choose-\(index)")
                    Button(role: .destructive) {
                        BakerHaptic.light.fire()
                        remove(item.id)
                    } label: {
                        Image(systemName: "trash")
                            .nativeFont(size: 17, weight: .medium)
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.borderless).tint(.red)
                    .accessibilityLabel(l10n.text("camera.removeNamed", values: ["name": said]))
                }
                .padding(.top, 6)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(verbatim: "–").bakerType(BakerType.body).foregroundStyle(palette.ink2.color).accessibilityHidden(true)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, minHeight: 74, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture { BakerHaptic.light.fire(); editing = .item(item.id) }
    }

    private func remove(_ id: String) {
        withAnimation(BakerMotion.resolved(BakerMotion.listChange, reduceMotion: reduceMotion)) { model.remove(id: id) }
        showRemovalToast()
    }

    private func showRemovalToast() {
        let id = UUID()
        removalToast = id
        Task { @MainActor in
            try? await Task.sleep(for: NativeToastTiming.duration)
            if removalToast == id { withAnimation(BakerMotion.resolved(BakerMotion.reveal, reduceMotion: reduceMotion)) { removalToast = nil } }
        }
    }

    @ViewBuilder
    private var toast: some View {
        if removalToast != nil, model.canUndoRemoval {
            TodayUndoToast(labelKey: "camera.removed", buttonID: "native-undo-toast-button", toastID: "native-undo-toast") {
                BakerHaptic.light.fire()
                withAnimation(BakerMotion.resolved(BakerMotion.snap, reduceMotion: reduceMotion)) { model.undoRemoval() }
                removalToast = nil
                return true
            }
            .transition(BakerMotion.resolvedTransition(.move(edge: .bottom).combined(with: .opacity), reduceMotion: reduceMotion))
        }
    }

    // MARK: Portion and details

    private var portionChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(ReviewPortion.allCases) { choice in
                    let selected = choice == model.portion
                    Button {
                        BakerHaptic.selection.fire()
                        withAnimation(BakerMotion.resolved(BakerMotion.numberTick, reduceMotion: reduceMotion)) { model.setPortion(choice) }
                    } label: {
                        Text(chipTitle(choice))
                            .bakerType(BakerType.foot)
                            .fixedSize()
                            .foregroundStyle(selected ? palette.onAccent.color : palette.ink.color)
                            .frame(minHeight: 28)
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .tint(selected ? palette.ink.color : palette.paper2.color)
                    .disabled(model.isEditingLocked)
                    .accessibilityLabel(l10n.text(choiceKey(choice)))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(.horizontal, BakerSpacing.screen)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(l10n.text("scan.portionTitle"))
        .accessibilityIdentifier("native-scan-portion-picker")
    }

    private func choiceKey(_ choice: ReviewPortion) -> String {
        if choice == .scanned, case .description = source { return "scan.portionDescribed" }
        return choice.localizationKey
    }

    private func chipTitle(_ choice: ReviewPortion) -> String {
        switch choice {
        case .half: return "½"
        case .threeQuarters: return "¾"
        case .scanned: return "\(l10n.text(choiceKey(choice))) · \(formatter.macro(model.modelGrams))"
        case .oneAndHalf: return "1½"
        case .double: return "2×"
        }
    }

    // MARK: Save

    private func saveBar(_ proxy: ScrollViewProxy) -> some View {
        let action = model.saveAction
        let title: String = switch action {
        case .save:
            onAccepted != nil
                ? l10n.text(model.items.count == 1 ? "foods.localAddOne" : "foods.localAdd", values: ["count": model.items.count])
                : l10n.text(model.saveState.errorKey == nil ? "camera.save" : "scan.retrySave")
        case .choose(let count, _):
            l10n.text(action.titleKey, values: ["count": count])
        }
        return VStack(spacing: 8) {
            BakerActionButton(title, role: action.isBlocked ? .secondary : .primary, systemImage: action.isBlocked ? nil : "checkmark",
                              loading: model.saveState.isSaving, tapHaptic: nil) {
                switch action {
                case .choose(_, let firstID):
                    // Take the reviewer to the first unresolved match.
                    if reduceMotion {
                        proxy.scrollTo(firstID, anchor: .center)
                    } else {
                        withAnimation(BakerMotion.resolved(BakerMotion.navigation, reduceMotion: reduceMotion)) {
                            proxy.scrollTo(firstID, anchor: .center)
                        }
                    }
                case .save:
                    commitSave()
                }
            }
            .disabled(model.loadState != .ready || model.items.isEmpty || model.isEditingLocked && !model.saveState.isSaving)
            .accessibilityLabel(model.saveState.isSaving ? l10n.text("scan.saving") : title)
            .accessibilityIdentifier("native-scan-save-button")
        }
        .padding(.horizontal, BakerSpacing.screen)
        .padding(.top, 8)
        .padding(.bottom, 8)
        .bakerFooterGround(palette, fade: 26)
    }

    private func commitSave() {
        if let onAccepted {
            guard model.canSave else { return }
            onAccepted(model.items, model.analysis)
            return
        }
        Task { @MainActor in
            guard let meal = await model.save() else { return }
            onSaved(meal)
        }
    }
}

/// Which row the item sheets edit, or a new food to add.
enum ScanReviewItemTarget: Identifiable, Hashable {
    /// Choose food: alternatives, search, label and remove.
    case item(String)
    /// Weigh one food on the scale.
    case weigh(String)
    case add

    var isWeighing: Bool {
        if case .weigh = self { return true }
        return false
    }

    var id: String {
        switch self {
        case .weigh(let id): return "weigh-" + id
        case .item(let id): return id
        case .add: return "add"
        }
    }
}
