import SwiftUI
import BakerNutrition
import BakerLedger

/// What the food search needs to offer "Describe a meal": the provider, the analysis and the
/// review that follows.
struct NativeDescribeContext {
    enum Outcome {
        case cancelled
        case analysis(MealAnalysis)
        case failure(messageKey: String)
    }

    var isAvailable: Bool = true
    var offersApple = false
    let provider: PhotoAnalysisProvider
    let subscription: BakerPlusModel?
    var requiresCloudConsent: @MainActor () -> Bool = { false }
    var onGrantCloudConsent: @MainActor () -> Void = {}
    var onSwitchToApple: @MainActor () -> Void = {}
    fileprivate let send: @MainActor (String, PhotoAnalysisProvider) async -> Outcome
    let makeReview: @MainActor (MealAnalysis, FoodLogMoment) -> ScanReviewModel

    @MainActor
    func analyze(_ words: String, using overrideProvider: PhotoAnalysisProvider? = nil) async -> Outcome {
        guard !Task.isCancelled else { return .cancelled }
        return await send(words, overrideProvider ?? provider)
    }
}

/// Describe a meal (prototype `describe`): words in, draft rows out, read on this iPhone from
/// the food bank as they are typed. Matched rows count; a vague portion holds Add until it is
/// checked or estimated; a part with no food holds Add until it has one. Only an Estimate tap
/// sends words to a model, and with Cloud Scan the provider label says so on that button.
struct NativeDescribeMealView: View {
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(BakerRouter.self) private var router
    @Environment(\.dismiss) private var dismiss
    @State private var leavingForSettings = false
    @FocusState private var focused: Bool
    @State private var text: String
    @State private var reading: Task<Void, Never>?
    @State private var estimating: String?
    @State private var pendingConsentLine: LocalMealLine?
    @State private var task: Task<Void, Never>?
    @State private var errorKey: String?
    @State private var review: Review?
    @State private var picking: FoodSelection?
    @State private var finding: LocalMealLine?
    @State private var originalQuery: String?
    @State private var added = false
    /// The draft as it stood at Add: the page keeps drawing it while the basket rises over it,
    /// so adding never shows an emptied page for a frame.
    @State private var addedDraft: LocalMealDraft?
    @State private var appliedDev = false
    /// The words the draft was read from; removing a part edits `text` without re-reading.
    @State private var readText = ""

    /// The review a tap on Estimate opens: one part of the draft, or all of it.
    struct Review: Identifiable, Hashable {
        let id = UUID()
        let model: ScanReviewModel
        let part: LocalMealLine?
        /// The words the estimate was asked for, fixed when the review opens.
        let text: String
        static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
        func hash(into hasher: inout Hasher) { hasher.combine(id) }
    }

    let model: FoodLogModel
    let context: NativeDescribeContext
    /// Dev routes only: opens the review of this fixture analysis right away.
    let devAnalysis: MealAnalysis?
    let l10n: BakerLocalization
    let formatter: NutritionFormatter
    /// The draft went into the meal: the search shows its basket.
    let onAdded: () -> Void

    init(initialText: String, model: FoodLogModel, context: NativeDescribeContext, devAnalysis: MealAnalysis? = nil,
         l10n: BakerLocalization, formatter: NutritionFormatter, onAdded: @escaping () -> Void) {
        _text = State(initialValue: initialText)
        self.model = model
        self.context = context
        self.devAnalysis = devAnalysis
        self.l10n = l10n
        self.formatter = formatter
        self.onAdded = onAdded
    }

    private var palette: BakerPalette { colorScheme == .dark ? BakerColors.dark : BakerColors.light }
    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var tooLong: Bool { trimmed.count > PerceptionInput.maxDescriptionLength }
    private var draft: LocalMealDraft? { addedDraft ?? (trimmed.isEmpty ? nil : model.localDraft) }
    private var draftView: DescribeDraftView { DescribeDraftView(draft: draft) }
    private var canEstimate: Bool { context.isAvailable }

    var body: some View {
        ScrollViewReader { proxy in
            GeometryReader { page in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if canEstimate || !trimmed.isEmpty { editor }
                        if !canEstimate {
                            VStack(spacing: 6) {
                                Text(l10n.text("feLog.noModel")).bakerType(BakerType.large)
                                Text(l10n.text("feLog.providerChoices")).bakerType(BakerType.metadataItalic)
                                    .multilineTextAlignment(.center)
                                if !trimmed.isEmpty { noModelActions.padding(.top, 8) }
                            }
                            .frame(maxWidth: .infinity).padding(.vertical, 14)
                            .accessibilityElement(children: .contain)
                            .accessibilityIdentifier("native-describe-no-model")
                        }
                        if tooLong {
                            Text(l10n.text("describe.tooLong")).bakerType(BakerType.foot).foregroundStyle(palette.ink.color)
                                .padding(.horizontal, 4).padding(.top, 6)
                        }
                        rows
                        if let errorKey {
                            Text(l10n.text(errorKey))
                                .bakerType(BakerType.sub)
                                .foregroundStyle(palette.textSecondary.color)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.top, 14)
                                .accessibilityIdentifier("native-describe-error")
                        }
                    }
                    .padding(.horizontal, BakerSpacing.screen)
                    .padding(.bottom, 24)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: page.size.height, alignment: .top)
                    .background {
                        Color.clear
                            .contentShape(Rectangle())
                            .onTapGesture { if focused { focused = false } }
                    }
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if canEstimate || !trimmed.isEmpty { cta(proxy) }
                else { noModelActions.padding(.horizontal, BakerSpacing.screen).padding(.bottom, 10) }
            }
        }
        .bakerPaperGround()
        .navigationTitle(l10n.text("s5.describeTitle")).navigationBarTitleDisplayMode(.inline)
        .bakerDraftGuard(isDirty: !trimmed.isEmpty && !added, isBusy: estimating != nil)
        .navigationDestination(item: $review) { review in
            NativeDescribeReviewView(
                review: review.model, text: review.text, part: review.part,
                matched: review.part == nil ? [] : draftView.matched.map(\.line),
                l10n: l10n, formatter: formatter,
                othersBlocking: othersBlocking(besides: review.part),
                onAccept: { accept(review) }
            )
        }
        .onChange(of: review) { _, value in if value == nil { model.cancelEstimate() } }
        .alert(l10n.text("cloudConsent.title"), isPresented: Binding(
            get: { pendingConsentLine != nil },
            set: { if !$0 { pendingConsentLine = nil } }
        )) {
            Button(l10n.text("cloudConsent.allow")) {
                guard let line = pendingConsentLine else { return }
                pendingConsentLine = nil
                context.onGrantCloudConsent()
                runEstimate(line, using: .cloud)
            }
            if context.offersApple {
                Button(l10n.text("camera.useApple")) {
                    guard let line = pendingConsentLine else { return }
                    pendingConsentLine = nil
                    context.onSwitchToApple()
                    runEstimate(line, using: .apple)
                }
            }
            Button(l10n.text("camera.cancel"), role: .cancel) {
                pendingConsentLine = nil
            }
        } message: {
            Text(l10n.text("cloudConsent.message"))
        }
        .sheet(item: $picking) { selection in
            NavigationStack {
                NativeFoodPortionSheet(initial: selection, l10n: l10n, formatter: formatter, actionKey: "foods.localApply") { chosen in
                    model.replaceDraftLine(id: selection.id, selection: chosen)
                    picking = nil
                }
            }
            .presentationDetents([.fraction(0.7), .large])
        }
        .sheet(item: $finding) { line in
            NavigationStack {
                NativeDescribeFindView(query: Self.findQuery(line.text), l10n: l10n, formatter: formatter,
                                       search: { model.search($0) }) { food in
                    finding = nil
                    picking = FoodSelection(id: line.id, food: food, portion: FoodSelection.defaultPortion(of: food), quantity: 1)
                }
            }
            .presentationDetents([.large])
        }
        .onChange(of: text) { _, value in
            guard value != readText else { return }
            errorKey = nil
            reading?.cancel()
            reading = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(180))
                guard !Task.isCancelled else { return }
                read(value)
            }
        }
        .onChange(of: model.loadState) { _, state in if state == .ready && devAnalysis == nil { read(text) } }
        .alert(l10n.text("common.discardChanges"), isPresented: $leavingForSettings) {
            Button(l10n.text("common.keepEditing"), role: .cancel) {}
            Button(l10n.text("common.discard"), role: .destructive) { openProviderSettings() }
        }
        .onAppear(perform: start)
        .onDisappear {
            if review == nil {
                task?.cancel()
                estimating = nil
                model.cancelEstimate()
            }
            // Leaving without adding gives the search its own words back.
            if review == nil, !added, let originalQuery { model.query = originalQuery }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("native-describe-meal")
    }

    // MARK: Words

    private var editor: some View {
        ZStack(alignment: .topLeading) {
            highlighted
                .padding(.horizontal, 5).padding(.vertical, 8)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            if text.isEmpty {
                Text(l10n.text("s5.describePrompt"))
                    .bakerType(NativeLogType.describe)
                    .foregroundStyle(palette.textTertiary.color)
                    .padding(.horizontal, 5).padding(.vertical, 8)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            TextEditor(text: $text)
                .bakerType(NativeLogType.describe)
                .lineSpacing(4)
                .scrollContentBackground(.hidden)
                .scrollDisabled(true)
                .tint(palette.ink.color)
                .focused($focused)
                .frame(minHeight: 104)
                .disabled(estimating != nil)
                .accessibilityLabel(l10n.text("s5.describePrompt"))
                .accessibilityIdentifier("native-describe-text")
        }
        .padding(.horizontal, 13).padding(.top, 10).padding(.bottom, 12)
        .bakerGroupCard()
        .padding(.top, 6)
    }

    /// The same words, transparent, with each part underlined by how it was read: solid for a
    /// food, dashed for a vague portion, dotted for no food yet.
    private var highlighted: some View {
        var attributed = AttributedString(text)
        attributed.foregroundColor = .clear
        let marks = text == readText ? draftView.highlights(in: text) : []
        for mark in marks {
            guard let lower = AttributedString.Index(mark.range.lowerBound, within: attributed),
                  let upper = AttributedString.Index(mark.range.upperBound, within: attributed) else { continue }
            let pattern: Text.LineStyle.Pattern = switch mark.kind {
            case .matched: .solid
            case .vague: .dash
            case .unmatched: .dot
            }
            let color = mark.kind == .vague ? palette.ink.color : palette.textTertiary.color
            attributed[lower..<upper].underlineStyle = Text.LineStyle(pattern: pattern, color: color)
        }
        return Text(attributed).bakerType(NativeLogType.describe).lineSpacing(4)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Draft rows

    @ViewBuilder
    private var rows: some View {
        let view = draftView
        if !view.matched.isEmpty {
            VStack(spacing: 0) {
                ForEach(Array(view.matched.enumerated()), id: \.element.id) { index, row in
                    if index > 0 { Divider().padding(.leading, 14) }
                    matchedRow(row.line)
                }
            }
            .bakerGroupCard()
            .padding(.top, 18)
        }
        ForEach(view.vague) { row in
            vagueRow(row.line).id(row.id)
        }
        ForEach(view.unmatched) { row in
            unmatchedRow(row.line).id(row.id)
        }
        if let draft, draft.selections.isEmpty, let whole = draft.estimatePart(originalText: model.query), canEstimate {
            estimateAllRow(whole)
        }
    }

    private func matchedRow(_ line: LocalMealLine) -> some View {
        let selection = line.selection!
        let totals = selection.totals
        let hint = FoodServingText.detail(label: selection.portion.label, quantity: selection.quantity, grams: selection.grams, formatter: formatter)
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 12))
        return Button {
            BakerHaptic.selection.fire()
            picking = selection
        } label: {
            layout {
                VStack(alignment: .leading, spacing: 2) {
                    Text(selection.food.name).bakerType(BakerType.body).lineLimit(textSize.isAccessibilitySize ? nil : 2)
                    Text(hint).bakerType(BakerType.foot).monospacedDigit().foregroundStyle(palette.textSecondary.color)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(formatter.calories(totals.calories)).bakerType(BakerType.numeral).monospacedDigit()
            }
            .foregroundStyle(palette.textPrimary.color)
            .padding(.horizontal, 14).padding(.vertical, 9)
            .frame(minHeight: 60)
            .contentShape(Rectangle())
        }
        .buttonStyle(BakerPressStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(l10n.text("s5.rowLabel", values: ["name": selection.food.name, "amount": hint, "kcal": formatter.calories(totals.calories)]))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("native-describe-row-\(line.id)")
    }

    private func vagueRow(_ line: LocalMealLine) -> some View {
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            Button {
                BakerHaptic.selection.fire()
                picking = line.selection
            } label: {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("“\(line.text)”").bakerType(NativeLogType.said).italic()
                            .fixedSize(horizontal: false, vertical: true)
                        if let selection = line.selection {
                            Text(selection.food.name).bakerType(BakerType.foot).monospacedDigit()
                                .foregroundStyle(palette.textSecondary.color).lineLimit(textSize.isAccessibilitySize ? nil : 1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .foregroundStyle(palette.textPrimary.color)
                .contentShape(Rectangle())
            }
            .buttonStyle(BakerPressStyle())
            .accessibilityHint(l10n.text("scan.portionTitle"))
            if canEstimate { estimateButton(line) }
        }
        .padding(.vertical, 10).padding(.leading, 14).padding(.trailing, 10)
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(palette.hairline.color, lineWidth: 0.5)
        }
        .padding(.top, 10)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("native-describe-vague-\(line.id)")
    }

    private func estimateButton(_ line: LocalMealLine, title: String? = nil) -> some View {
        let busy = estimating == line.id
        let isCloud = context.provider == .cloud
        return VStack(alignment: .trailing, spacing: 6) {
            Button {
                estimate(line)
            } label: {
                HStack(spacing: 6) {
                    if busy {
                        ProgressView().tint(palette.background.color).controlSize(.small)
                    }
                    Text(title ?? l10n.text("s5.estimate")).bakerType(BakerType.sub).fontWeight(.semibold)
                }
                .lineLimit(1).fixedSize()
                .foregroundStyle(palette.background.color)
                .padding(.vertical, 6).padding(.leading, 11).padding(.trailing, 14).frame(minHeight: 44)
                .background(palette.textPrimary.color, in: Capsule())
            }
            .buttonStyle(BakerPressStyle())
            .disabled(estimating != nil || line.text.count > PerceptionInput.maxDescriptionLength)
            .accessibilityLabel(l10n.text(busy ? "s5.estimating" : (isCloud ? "s5.estimateCloud" : "s5.estimateApple"), values: ["part": line.text]))
            .accessibilityIdentifier("native-describe-estimate")
            Text(l10n.text(isCloud ? "settings.cloud" : "settings.appleIntelligence"))
                .bakerType(BakerType.foot).foregroundStyle(palette.ink2.color)
                .accessibilityHidden(true)
        }
    }

    private func unmatchedRow(_ line: LocalMealLine) -> some View {
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            Text("“\(line.text)”").bakerType(NativeLogType.said).italic()
                .foregroundStyle(palette.textPrimary.color)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            BakerActionButton(l10n.text("s5.find"), role: .secondary, size: .compact, systemImage: "magnifyingglass") { finding = line }
            .accessibilityHint(l10n.text("s5.findHint", values: ["part": line.text]))
            .accessibilityIdentifier("native-describe-find")
            Button {
                BakerHaptic.light.fire()
                remove(line)
            } label: {
                Image(systemName: "xmark.circle.fill").font(.system(size: 22))
                    .foregroundStyle(palette.textTertiary.color)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(BakerPressStyle())
            .accessibilityLabel(l10n.text("s5.removePart", values: ["part": line.text]))
            .accessibilityIdentifier("native-describe-remove")
        }
        .padding(.vertical, 6).padding(.leading, 14).padding(.trailing, 4)
        .background(palette.fill.color, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .padding(.top, 10)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("native-describe-unmatched-\(line.id)")
    }

    /// Nothing in the words matched the bank: the model can list the foods for all of it.
    private func estimateAllRow(_ whole: LocalMealLine) -> some View {
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            Text(l10n.text("s5.estimateAll")).bakerType(BakerType.sub).foregroundStyle(palette.textSecondary.color)
                .frame(maxWidth: .infinity, alignment: .leading)
            estimateButton(whole)
        }
        .padding(.vertical, 10).padding(.leading, 14).padding(.trailing, 10)
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(palette.hairline.color, lineWidth: 0.5)
        }
        .padding(.top, 10)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("native-describe-analyze")
    }

    // MARK: The one button

    private func cta(_ proxy: ScrollViewProxy) -> some View {
        let view = draftView
        let title: String
        switch view.action {
        case .empty: title = l10n.text("s5.typeMeal")
        case .find(let count): title = l10n.text(count == 1 ? "s5.findOne" : "s5.findMany", values: ["count": count])
        case .estimate(let count):
            // A held status, not a second Estimate: the row's button is the one that sends (P10).
            title = canEstimate ? l10n.text(count == 1 ? "s5.estimateOne" : "s5.estimateMany", values: ["count": count]) : l10n.text("s5.checkPortion", values: ["part": view.vague.first?.line.text ?? ""])
        case .add(let calories): title = l10n.text("s5.addKcal", values: ["kcal": formatter.calories(calories)])
        }
        return BakerActionButton(title, role: view.isBlocked || tooLong ? .secondary : .primary, systemImage: view.isBlocked || tooLong ? nil : "plus", tapHaptic: nil) { act(view, proxy: proxy) }
            .frame(maxWidth: .infinity)
            .accessibilityIdentifier("native-describe-add")
            .padding(.horizontal, BakerSpacing.screen).padding(.top, 8).padding(.bottom, 10)
            .bakerFooterGround(palette)
    }

    /// Add, or (Article 4) take the user to what holds it: the row scrolls in and breathes.
    private func act(_ view: DescribeDraftView, proxy: ScrollViewProxy) {
        guard !view.isBlocked, !tooLong, estimating == nil else {
            guard let id = view.blockingRowID else {
                focused = true
                return
            }
            withAnimation(BakerMotion.resolved(.smooth(duration: BakerMotion.push), reduceMotion: reduceMotion)) {
                proxy.scrollTo(id, anchor: .center)
            }
            return
        }
        let shown = model.localDraft
        guard model.addDraft() else { return }
        addedDraft = shown
        added = true
        onAdded()
    }

    /// No provider (screen 25): set one up, or go back to the food bank.
    private var noModelActions: some View {
        VStack(spacing: 10) {
            BakerActionButton(l10n.text("scan.openSettings")) {
                if model.hasDraft || !trimmed.isEmpty { leavingForSettings = true }
                else { openProviderSettings() }
            }
            .accessibilityIdentifier("native-describe-open-settings")
            BakerActionButton(l10n.text("feLog.searchBank"), role: .secondary) { dismiss() }
            .accessibilityIdentifier("native-describe-search-bank")
        }
    }

    // MARK: Actions

    private func openProviderSettings() {
        router.dismissPresented()
        router.open(.provider)
    }

    private func start() {
        if originalQuery == nil { originalQuery = model.query }
        guard !appliedDev else { return }
        appliedDev = true
        if devAnalysis == nil { read(text) }
        #if DEBUG
        if DevRouteGate.isEnabled, CommandLine.arguments.contains("-consentPreview"), let part = draft?.gap {
            estimate(part)
            return
        }
        #endif
        if let devAnalysis {
            readText = devAnalysis.text ?? text
            #if DEBUG
            let part = model.prepareDescriptionReviewFixture(readText)
            review = Review(model: context.makeReview(devAnalysis, model.moment), part: part, text: readText)
            #endif
        } else if DevRouteGate.isEnabled, CommandLine.arguments.contains(FoodSearchStage.describePartReview.rawValue), !CommandLine.arguments.contains("-manualEstimate"), let part = draft?.gap {
            #if DEBUG
            if model.beginEstimate(part) {
                var fixture = ScanDevFixtures.describeAnalysis(provider: context.provider)
                fixture.text = part.text
                fixture.items = [PerceivedItem(description: "mixed nuts", grams: 35, confidence: 0.7)]
                review = Review(model: context.makeReview(fixture, model.moment), part: part, text: readText)
            }
            #endif
        } else if trimmed.isEmpty && canEstimate {
            focused = true
        }
    }

    private func read(_ value: String) {
        guard estimating == nil, review == nil else { return }
        readText = value
        let words = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if words.isEmpty { model.query = "" } else { model.readDescription(words) }
    }

    /// Takes a part out of the words and the draft; the other rows keep what was chosen.
    private func remove(_ line: LocalMealLine) {
        model.removeDraftLine(id: line.id)
        let next = Self.removing(line.text, from: text)
        readText = next
        text = next
    }

    static func removing(_ part: String, from text: String) -> String {
        let escaped = NSRegularExpression.escapedPattern(for: part)
        let pattern = #"\s*(?:,|&|\band\b|\bwith\b)?\s*"# + escaped
        let removed = text.replacingOccurrences(of: pattern, with: "", options: [.regularExpression, .caseInsensitive])
        return removed.replacingOccurrences(of: #"^\s*(?:,|&|and|with)\s*"#, with: "", options: [.regularExpression, .caseInsensitive])
    }

    /// The words a Find search starts from: the part without its count and vague amount.
    static func findQuery(_ part: String) -> String {
        part.replacingOccurrences(of: #"^(?:\d+(?:\.\d+)?|a|an|one|two|three|some|half)\s+"#, with: "", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: #"\b(?:pinch|handful|splash|drizzle|bowl|plate|bit)\s+of\s+"#, with: "", options: [.regularExpression, .caseInsensitive])
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func estimate(_ line: LocalMealLine) {
        guard estimating == nil else { return }
        if context.provider == .cloud && context.requiresCloudConsent() {
            focused = false
            pendingConsentLine = line
            return
        }
        runEstimate(line, using: context.provider)
    }

    private func runEstimate(_ line: LocalMealLine, using chosenProvider: PhotoAnalysisProvider) {
        guard estimating == nil else { return }
        guard model.beginEstimate(line) else { return }
        BakerHaptic.light.fire()
        focused = false
        errorKey = nil
        estimating = line.id
        task = Task { @MainActor in
            let outcome = await context.analyze(line.text, using: chosenProvider)
            guard !Task.isCancelled else { return }
            estimating = nil
            switch outcome {
            case .cancelled: model.cancelEstimate()
            case .analysis(let analysis):

                review = Review(model: context.makeReview(analysis, model.moment), part: line, text: readText)
            case .failure(let key):
                errorKey = key
                model.cancelEstimate()
            }
        }
    }

    private func othersBlocking(besides part: LocalMealLine?) -> Bool {
        guard let part, part.id != "unmatched-draft" else { return false }
        return draftView.rows.contains { $0.kind != .matched && $0.id != part.id }
    }

    private func accept(_ review: Review) {
        guard let part = review.part else { return }
        model.acceptEstimate(review.model.items, analysis: review.model.analysis, replacing: part.id)
        self.review = nil
        let shown = model.localDraft
        if !DescribeDraftView(draft: shown).isBlocked, model.addDraft() {
            addedDraft = shown
            added = true
            onAdded()
        }
    }
}

// MARK: - Find a food for a part

/// The bank searched for a part the words did not match. Choosing a food opens its portion.
struct NativeDescribeFindView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var query: String
    @FocusState private var focused: Bool
    let l10n: BakerLocalization
    let formatter: NutritionFormatter
    let search: (String) -> [FoodSearchResult]
    let onFood: (Food) -> Void

    init(query: String, l10n: BakerLocalization, formatter: NutritionFormatter,
         search: @escaping (String) -> [FoodSearchResult], onFood: @escaping (Food) -> Void) {
        _query = State(initialValue: query)
        self.l10n = l10n
        self.formatter = formatter
        self.search = search
        self.onFood = onFood
    }

    private var palette: BakerPalette { colorScheme == .dark ? BakerColors.dark : BakerColors.light }

    var body: some View {
        List {
            ForEach(search(query).prefix(30), id: \.food.id) { result in
                let selection = FoodSelection.defaultSelection(of: result.food)
                LogFoodRow(name: AttributedString(result.food.name), detail: selection.portion.label,
                           calories: formatter.calories(selection.totals.calories),
                           openLabel: result.food.name, identifier: "native-describe-find-\(result.food.id)",
                           addLabel: l10n.text("log.add"), onOpen: { onFood(result.food) }, onAdd: { onFood(result.food) })
                .foodPaperRows()
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .safeAreaInset(edge: .top, spacing: 0) {
            BakerSearchField(l10n.text("s5.searchFood"), text: $query, focused: $focused, identifier: "native-food-query")
            .padding(.horizontal, BakerSpacing.screen).padding(.vertical, 8)
        }
        .bakerPaperGround()
        .foodPaper(title: l10n.text("s5.findTitle"), l10n: l10n)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(l10n.text("common.cancel")) { dismiss() }
            }
        }
        .onAppear { focused = query.isEmpty }
    }
}

// MARK: - describe-review

/// The model's words beside the food and the grams (prototype `describe-review`): what was
/// said, what it maps to in the bank, a scale for the grams and the other foods it could be.
/// Every item is reviewed here before it counts; an item without a food holds the button.
struct NativeDescribeReviewView: View {
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dismiss) private var dismiss
    @State private var focusedID: String?
    @State private var finding: String?

    let review: ScanReviewModel
    let text: String
    /// The part estimated; nil when the model listed all of the words.
    let part: LocalMealLine?
    /// The draft's matched lines, shown under "Matched" when one part was estimated.
    let matched: [LocalMealLine]
    let l10n: BakerLocalization
    let formatter: NutritionFormatter
    let othersBlocking: Bool
    let onAccept: () -> Void

    private var palette: BakerPalette { colorScheme == .dark ? BakerColors.dark : BakerColors.light }
    private var total: Double {
        review.totals.calories + matched.compactMap(\.selection).reduce(0) { $0 + $1.totals.calories }
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    nutritionSummary
                    quote
                    if review.loadState == .loading {
                        ProgressView().frame(maxWidth: .infinity, minHeight: 120)
                    }
                    VStack(spacing: 12) {
                        ForEach(Array(review.items.enumerated()), id: \.element.id) { index, item in
                            card(item, index: index).id(item.id)
                        }
                    }
                    if !matched.isEmpty {
                        header(title: l10n.text("s5.matched")) { BakerPhoneMark().bakerType(BakerType.callout) }
                            .padding(.top, 24)
                        VStack(spacing: 0) {
                            ForEach(Array(matched.enumerated()), id: \.element.id) { index, line in
                                if index > 0 { Divider().padding(.leading, 14) }
                                matchedRow(line)
                            }
                        }
                        .bakerGroupCard()
                    }

                }
                .padding(.horizontal, BakerSpacing.screen)
                .padding(.bottom, 24)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { if !review.items.isEmpty { cta(proxy) } }
        }
        .bakerPaperGround()
        .navigationTitle(l10n.text(estimatesAPart ? "feLog.estimatedPart" : "s5.review")).navigationBarTitleDisplayMode(.inline)
        .bakerDraftGuard(isDirty: false, isBusy: false)
        .sheet(item: Binding(get: { finding.map(FindTarget.init) }, set: { finding = $0?.id })) { target in
            NavigationStack {
                NativeDescribeFindView(query: review.item(id: target.id)?.perceived?.description ?? "", l10n: l10n, formatter: formatter,
                                       search: { review.search($0) }) { food in
                    review.choose(food, for: target.id)
                    finding = nil
                }
            }
            .presentationDetents([.large])
        }
        .task {
            await review.load()
            if review.loadState == .ready && review.items.isEmpty { dismiss(); return }
            focusedID = review.items.first { !$0.isMatched }?.id ?? review.items.first?.id
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("native-describe-review")
    }

    private struct FindTarget: Identifiable { let id: String }

    /// One part of a longer description, not the whole meal sent as one estimate.
    private var estimatesAPart: Bool { part.map { $0.id != "unmatched-draft" } ?? false }

    private var nutritionSummary: some View {
        let selections = review.items.compactMap(\.selection) + matched.compactMap(\.selection)
        let totals = LedgerMeal.totals(of: selections.map { $0.ledgerItem(id: $0.id) })
        return LogNutritionHero(totals: totals, formatter: formatter, l10n: l10n).padding(.vertical, 16)
    }

    /// The words, with the estimated part marked.
    private var quote: some View {
        var attributed = AttributedString("“\(text)”")
        attributed.foregroundColor = palette.textSecondary.color
        if estimatesAPart, let part, let range = attributed.range(of: part.text, options: .caseInsensitive) {
            attributed[range].foregroundColor = palette.textPrimary.color
            attributed[range].underlineStyle = Text.LineStyle(pattern: .dash, color: palette.ink.color)
        }
        return Text(attributed).bakerType(NativeLogType.describe).italic()
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 4)
            .accessibilityIdentifier("native-describe-quote")
    }

    private func header<Icon: View>(title: String, @ViewBuilder icon: () -> Icon) -> some View {
        HStack(spacing: 8) {
            icon().accessibilityHidden(true)
            Text(title).bakerType(BakerType.head).accessibilityAddTraits(.isHeader)
        }
        .foregroundStyle(palette.textPrimary.color)
        .padding(.bottom, 10)
    }

    private var activeItemID: String? {
        if let focusedID, review.item(id: focusedID) != nil { return focusedID }
        return review.items.first { !$0.isMatched }?.id ?? review.items.first?.id
    }

    private func card(_ item: ScanReviewItem, index: Int) -> some View {
        let columns = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        let open = activeItemID == item.id
        let said = item.perceived?.description ?? item.selection?.food.name ?? ""
        let modelGrams = item.perceived?.grams
        return VStack(spacing: 0) {
            Button {
                BakerHaptic.selection.fire()
                withAnimation(BakerMotion.resolved(.smooth(duration: BakerMotion.micro), reduceMotion: reduceMotion)) { focusedID = item.id }
            } label: {
                columns {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(l10n.text("feLog.model")) · “\(said)”").bakerType(BakerType.metadataItalic).italic().fixedSize(horizontal: false, vertical: true)
                        if let modelGrams {
                            Text("\(formatter.number(modelGrams)) \(l10n.text("common.gram"))").bakerType(BakerType.sub).monospacedDigit()
                                .foregroundStyle(palette.textSecondary.color)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: textSize.isAccessibilitySize ? "arrow.down" : "arrow.right").bakerType(BakerType.sub).fontWeight(.medium)
                        .foregroundStyle(palette.textTertiary.color)
                        .fixedSize()
                    VStack(alignment: .leading, spacing: 4) {
                        if let selection = item.selection {
                            Text(selection.food.name).bakerType(BakerType.body).fontWeight(.semibold).fixedSize(horizontal: false, vertical: true)
                            HStack(alignment: .firstTextBaseline, spacing: 0) {
                                Text(formatter.number(selection.grams)).bakerType(BakerType.numeral).foregroundStyle(palette.textPrimary.color)
                                Text(" \(l10n.text("common.gram")) · \(formatter.calories(selection.totals.calories)) \(l10n.text("v2.kcal"))")
                                    .bakerType(BakerType.sub).foregroundStyle(palette.textSecondary.color)
                            }
                            .monospacedDigit()
                        } else {
                            Text("–").accessibilityLabel(l10n.text("s5.noMatch")).bakerType(BakerType.body).fontWeight(.semibold).foregroundStyle(palette.textTertiary.color)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .foregroundStyle(palette.textPrimary.color)
                .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, open ? 4 : 12)
                .contentShape(Rectangle())
            }
            .buttonStyle(BakerPressStyle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(cardLabel(item, said: said))
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("native-scan-item-\(index)")
            if open || !item.isMatched { cardDetail(item) }
        }
        .bakerGroupCard()
    }

    private func cardLabel(_ item: ScanReviewItem, said: String) -> String {
        guard let selection = item.selection else { return "\(said), \(l10n.text("scan.noMatch"))" }
        return l10n.text("s5.saidLabel", values: ["said": said, "grams": formatter.number(item.perceived?.grams ?? selection.grams)])
            + ", " + l10n.text("s5.rowLabel", values: ["name": selection.food.name, "amount": "\(formatter.number(selection.grams)) \(l10n.text("common.gram"))",
                                                        "kcal": formatter.calories(selection.totals.calories)])
    }

    @ViewBuilder
    private func cardDetail(_ item: ScanReviewItem) -> some View {
        if let selection = item.selection {
            let upper = max(120, ((max(item.perceived?.grams ?? 0, selection.grams) * 3) / 10).rounded(.up) * 10)
            let range = ScanReviewModel.gramScaleRange(upper: upper)
            let step: Double = range.upperBound > 300 ? 5 : 1
            BakerScale(value: Binding(get: { selection.grams }, set: { review.setGrams(max(step, $0), for: item.id) }),
                       range: range, step: step, major: 10, label: selection.food.name, unit: .grams)
                .frame(height: 66)
                .accessibilityIdentifier("native-describe-review-scale")
                .padding(.top, 4)
        }
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(item.candidates.prefix(4), id: \.id) { food in
                        let on = item.selection?.food.id == food.id
                        LogChip(title: food.name, isOn: on, type: NativeLogType.pill) { review.choose(food, for: item.id) }
                        .accessibilityIdentifier("native-scan-food-\(food.id)")
                    }
                    BakerActionButton(l10n.text("s5.find"), role: .secondary, size: .compact, systemImage: "magnifyingglass") { finding = item.id }
                    .accessibilityIdentifier("native-scan-item-find")
                }
                .padding(.leading, 16)
            }
            Button {
                BakerHaptic.light.fire()
                withAnimation(BakerMotion.resolved(.smooth(duration: BakerMotion.micro), reduceMotion: reduceMotion)) {
                    review.remove(id: item.id)
                    if review.items.isEmpty { dismiss(); return }
                    focusedID = review.items.first { !$0.isMatched }?.id ?? review.items.first?.id
                }
            } label: {
                Image(systemName: "xmark.circle.fill").font(.system(size: 22))
                    .foregroundStyle(palette.textTertiary.color)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(BakerPressStyle())
            .accessibilityLabel(l10n.text("scan.removeItem"))
            .accessibilityIdentifier("native-scan-item-remove")
            .padding(.trailing, 6)
        }
        .padding(.top, 4).padding(.bottom, 10)
    }

    private func matchedRow(_ line: LocalMealLine) -> some View {
        let selection = line.selection!
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            Text("“\(line.text)”").bakerType(NativeLogType.saidSmall).italic().foregroundStyle(palette.textSecondary.color)
                .frame(width: textSize.isAccessibilitySize ? nil : 112, alignment: .leading)
            Image(systemName: textSize.isAccessibilitySize ? "arrow.down" : "arrow.right").bakerType(BakerType.sub).foregroundStyle(palette.textTertiary.color)
                .fixedSize().accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(selection.food.name).bakerType(BakerType.sub).fontWeight(.medium).fixedSize(horizontal: false, vertical: true)
                Text(FoodServingText.detail(label: selection.portion.label, quantity: selection.quantity, grams: selection.grams, formatter: formatter))
                    .bakerType(BakerType.foot).monospacedDigit().foregroundStyle(palette.textSecondary.color)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(formatter.calories(selection.totals.calories)).bakerType(NativeLogType.kcalSmall).monospacedDigit()
        }
        .foregroundStyle(palette.textPrimary.color)
        .padding(.horizontal, 14).padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }

    private func cta(_ proxy: ScrollViewProxy) -> some View {
        let unmatched = review.unmatchedCount
        let blocked = unmatched > 0 || review.items.isEmpty
        let title = blocked ? l10n.text(unmatched == 1 ? "s5.chooseOne" : "s5.chooseMany", values: ["count": unmatched]) :
            othersBlocking ? l10n.text("feLog.useItem") : l10n.text("s5.addKcal", values: ["kcal": formatter.calories(total)])
        return BakerActionButton(title, role: blocked ? .secondary : .primary, systemImage: blocked ? nil : (othersBlocking ? "checkmark" : "plus"), tapHaptic: othersBlocking ? .light : nil) {
            guard !blocked else {
                guard let id = review.items.first(where: { !$0.isMatched })?.id else { return }
                withAnimation(BakerMotion.resolved(.smooth(duration: BakerMotion.push), reduceMotion: reduceMotion)) {
                    proxy.scrollTo(id, anchor: .center)
                    focusedID = id
                }
                return
            }
            onAccept()
        }
        .accessibilityIdentifier("native-scan-save-button")  // on the pill itself, not the footer's ground
        .frame(maxWidth: .infinity)
        .padding(.horizontal, BakerSpacing.screen).padding(.top, 8).padding(.bottom, 10)
        .bakerFooterGround(palette)
    }
}

@MainActor
enum NativeDescribeContextFactory {
    static func make(service: FoodBankMealService,
                     provider: PhotoAnalysisProvider, connection: BakerPlusModel?,
                     analysisService: (any MealAnalyzing)?, hasDevRoute: Bool,
                     requiresCloudConsent: @escaping @MainActor () -> Bool = { false },
                     onGrantCloudConsent: @escaping @MainActor () -> Void = {},
                     onSwitchToApple: @escaping @MainActor () -> Void = {},
                     failureKey: @escaping (Error, PhotoAnalysisProvider) -> String) -> NativeDescribeContext? {
        let fixtureAvailable = hasDevRoute && !CommandLine.arguments.contains("-unavailableEstimate")
        let liveAvailable = analysisService != nil && (provider == .apple ? ApplePhotoAnalysis.isTextAvailable : connection != nil)
        return NativeDescribeContext(
            isAvailable: hasDevRoute ? fixtureAvailable : liveAvailable,
            offersApple: ApplePhotoAnalysis.isTextAvailable || hasDevRoute && CommandLine.arguments.contains("-proofConsent"),
            provider: provider, subscription: connection,
            requiresCloudConsent: requiresCloudConsent,
            onGrantCloudConsent: onGrantCloudConsent,
            onSwitchToApple: onSwitchToApple,
            send: { text, provider in
                if ScanProcessingPolicy.canUseOfflineFixtures(hasDevRoute: hasDevRoute) {
                    var analysis = ScanDevFixtures.describeAnalysis(provider: provider)
                    // The fixture estimates only the requested fragment, like the live prompt.
                    if CommandLine.arguments.contains(FoodSearchStage.describePartReview.rawValue),
                       text == "a handful of nuts" {
                        analysis.items = [PerceivedItem(description: "mixed nuts", grams: 35, confidence: 0.7)]
                    } else if let library = try? await service.library() {
                        let draft = LocalMealReader.read(text, library: library)
                        analysis.items = draft.lines.compactMap { line in
                            line.selection.map { PerceivedItem(description: line.text, grams: $0.grams, confidence: 0.7) }
                        }
                        if analysis.items.isEmpty { analysis.items = [PerceivedItem(description: text, grams: 100, confidence: 0.3)] }
                    }
                    analysis.text = text
                    return .analysis(analysis)
                }
                guard let analysisService else { return .failure(messageKey: "scan.analysisUnavailableMessage") }
                do { return .analysis(try await analysisService.analyze(.description(text), provider: provider)) }
                catch { return .failure(messageKey: failureKey(error, provider)) }
            },
            makeReview: { ScanReviewModel(analysis: $0, service: service, day: $1.day, loggedAt: $1.time, mealType: .snack) }
        )
    }
}
