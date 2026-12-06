import SwiftUI
import UniformTypeIdentifiers
import BakerLedger

struct NativeMacroFactorActions: View {
    let l10n: BakerLocalization
    let historyChanged: () async -> Void
    @Environment(\.diaryLedger) private var ledger
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var colorScheme
    @Environment(BakerRouter.self) private var router
    @State private var openedProof = false
    @State private var picking = false
    @State private var review: MacroFactorReview?
    @State private var destinationDay: String?
    @State private var confirming = false
    @Binding var busy: Bool
    @State private var hasHistory = false
    @State private var message: String?

    var body: some View {
        if let ledger {
            VStack(spacing: 0) {
                YouDivider()
                YouLinkRow(title: l10n.text("mf.import")) { choose(ledger) }
                    .accessibilityIdentifier("mf-choose")
                YouDivider()
                Button(role: .destructive) { confirming = true } label: {
                    YouRowLabel(title: l10n.text("mf.remove"))
                }
                    .accessibilityIdentifier("mf-remove")
                    .disabled(!hasHistory)
            }
            .disabled(busy)
            .task(id: busy) {
                if !busy { hasHistory = (try? await ledger.open().snapshot().hasMacroFactorHistory) == true }
            }
            .task {
                #if DEBUG
                if DevLaunchArguments.parse(CommandLine.arguments)?.screenName == "MacroFactorReview", !openedProof {
                    openedProof = true
                    choose(ledger)
                }
                #endif
            }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.commaSeparatedText]) { result in
                switch result {
                case .success(let url): read(url, ledger)
                case .failure(let error):
                    if (error as NSError).code != NSUserCancelledError { reportError("settings.importFailed") }
                }
            }
            .sheet(item: $review, onDismiss: {
                if let destinationDay { router.push(.day(destinationDay)) }
                destinationDay = nil
            }) { source in
                NativeMacroFactorReview(source: source, l10n: l10n, historyChanged: {
                    hasHistory = await source.store.snapshot().hasMacroFactorHistory
                    await historyChanged()
                }) { day in
                    destinationDay = day
                    review = nil
                }
                .presentationDragIndicator(.visible)
                .preferredColorScheme(colorScheme)
                .dynamicTypeSize(typeSize)
            }
            .confirmationDialog(l10n.text("mf.remove"), isPresented: $confirming, titleVisibility: .visible) {
                Button(l10n.text("mf.remove"), role: .destructive) {
                    BakerHaptic.warning.fire()
                    busy = true
                    Task {
                        defer { busy = false }
                        do {
                            try await ledger.open().removeMacroFactorHistory()
                            await historyChanged()
                            message = l10n.text("mf.removed")
                        } catch { reportError("mf.removeFailed") }
                    }
                }
                Button(l10n.text("common.cancel"), role: .cancel) {}
            } message: { Text(l10n.text("mf.confirm")) }
            .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button(l10n.text("common.ok")) { message = nil }
            }
        }
    }

    private func reportError(_ key: String) {
        BakerHaptic.warning.fire()
        message = l10n.text(key)
    }

    private func choose(_ ledger: LocalLedger) {
        #if DEBUG
        let proof = DevLaunchArguments.parse(CommandLine.arguments)?.screenName == "MacroFactorReview"
        let sample = """
        Date,Time,Food Name,Serving Size,Serving Qty,Serving Weight (g),Calories (kcal),Fat (g),Carbs (g),Protein (g)
        2026-12-01,08:00,Oats,g,100,1,150,3,22,5
        2026-12-02,08:00,Oats,g,100,1,150,3,22,5
        """
        if let csv = ProcessInfo.processInfo.environment["BAKER_TEST_MACROFACTOR_CSV"] ?? (proof ? sample : nil) {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("fixture-\(UUID()).csv")
            do {
                try Data(csv.utf8).write(to: url)
                read(url, ledger, temporary: true)
            } catch { reportError("settings.importFailed") }
            return
        }
        #endif
        picking = true
    }

    private func read(_ url: URL, _ ledger: LocalLedger, temporary: Bool = false) {
        busy = true
        Task {
            defer {
                busy = false
                if temporary { try? FileManager.default.removeItem(at: url) }
            }
            do { review = try await MacroFactorReview.read(url, ledger: ledger) }
            catch MacroFactorHeaderError.dailySummary { reportError("mf.summary") }
            catch { reportError("settings.importFailed") }
        }
    }
}

private struct MacroFactorOptions: Equatable {
    var overlap = false
    var singles = false
}

private struct NativeMacroFactorReview: View {
    let source: MacroFactorReview
    let l10n: BakerLocalization
    let historyChanged: () async -> Void
    let viewDay: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.locale) private var locale
    @State private var options = MacroFactorOptions()
    @State private var reviewedOptions = MacroFactorOptions()
    @State private var updatedPreview: MacroFactorPreview?
    private var preview: MacroFactorPreview { updatedPreview ?? source.initialPreview }
    @State private var result: MacroFactorImportCounts?
    @State private var writing = false
    @State private var failed = false
    @State private var showSkipped = false
    @State private var showUnsupported = false
    @State private var showOverlap = false

    var body: some View {
        NavigationStack {
            YouPage(title: l10n.text(result == nil ? "mf.save" : "mf.result")) {
                VStack(alignment: .leading, spacing: 0) {
                    if let result {
                        if result.hasAdditions {
                            header("mf.added")
                            group {
                                if result.mealsAdded > 0 { count("meals", result.mealsAdded).accessibilityIdentifier("mf-added-meals") }
                                if result.mealsAdded > 0, result.foodsAdded > 0 { YouDivider() }
                                if result.foodsAdded > 0 { count("foods", result.foodsAdded).accessibilityIdentifier("mf-added-foods") }
                            }
                        }
                        existingSections(result)
                        if let importedDay = result.latestAddedDay {
                            group {
                                YouLinkRow(title: l10n.text("mf.viewDay")) { viewDay(importedDay) }
                                    .accessibilityIdentifier("mf-view-day")
                            }
                            .padding(.top, 18)
                        }
                    } else {
                        details(preview)
                    }
                }.padding(.horizontal, BakerSpacing.screen).padding(.bottom, 16).bakerType(BakerType.body).monospacedDigit()
            }
            .toolbar {
                ToolbarItem(placement: result == nil ? .cancellationAction : .confirmationAction) {
                    Button(l10n.text(result == nil ? "common.cancel" : "common.done")) {
                        BakerHaptic.light.fire()
                        dismiss()
                    }
                        .disabled(writing)
                }
            }
            .safeAreaInset(edge: .bottom) {
                if result == nil {
                    BakerActionButton(l10n.text(!preview.counts.hasAdditions ? "mf.noRows" : "mf.save"),
                                       loading: writing || reviewedOptions != options, disabled: !preview.counts.hasAdditions) {
                        commit(preview)
                    }
                    .accessibilityIdentifier("mf-commit")
                    .padding(.horizontal, BakerSpacing.screen).padding(.top, 8).padding(.bottom, 10)
                    .frame(maxWidth: .infinity)
                    .background {
                        (scheme == .dark ? BakerColors.dark : BakerColors.light).background.color
                            .ignoresSafeArea().onTapGesture {}.accessibilityHidden(true)
                    }
                }
            }
        }
        .interactiveDismissDisabled(writing)
        .task(id: options) {
            guard options != reviewedOptions else { return }
            let current = options
            let next = await source.preview(includeOverlap: current.overlap, includeSingles: current.singles)
            guard !Task.isCancelled else { return }
            updatedPreview = next
            reviewedOptions = current
        }
        .alert(l10n.text("settings.importFailed"), isPresented: $failed) {
            Button(l10n.text("common.ok")) {}
        }
    }

    @ViewBuilder private func existingSections(_ counts: MacroFactorImportCounts) -> some View {
        if counts.mealsAlreadyPresent + counts.foodsAlreadyPresent > 0 {
            header("mf.kept")
            group {
                if counts.mealsAlreadyPresent > 0 { count("meals", counts.mealsAlreadyPresent) }
                if counts.mealsAlreadyPresent > 0, counts.foodsAlreadyPresent > 0 { YouDivider() }
                if counts.foodsAlreadyPresent > 0 { count("foods", counts.foodsAlreadyPresent) }
            }
        }
        if counts.mealsDeleted + counts.foodsDeleted > 0 {
            header("mf.deleted")
            group {
                if counts.mealsDeleted > 0 { count("meals", counts.mealsDeleted) }
                if counts.mealsDeleted > 0, counts.foodsDeleted > 0 { YouDivider() }
                if counts.foodsDeleted > 0 { count("foods", counts.foodsDeleted) }
            }
        }
    }

    /// One grouped card of rows, as the other Settings pages draw them.
    private func group<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0, content: content)
            .frame(maxWidth: .infinity, alignment: .leading).bakerGroupCard()
    }

    private func header(_ key: String) -> some View {
        BakerSectionHeader(l10n.text(key))
            .padding(.top, BakerSpacing.screen).padding(.bottom, 6)
    }

    private func note(_ text: String) -> some View {
        Text(text).bakerType(BakerType.metadataItalic).foregroundStyle(BakerSemanticColor.secondaryLabel.color)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 16).padding(.top, 8)
    }

    /// A row inside a group: the 16 pt inset and the 44 pt target.
    private func row<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content().padding(.horizontal, 16).padding(.vertical, 6).frame(minHeight: 44)
    }

    private func dateLabel(_ day: String) -> String {
        guard let date = YouDates.date(day) else { return day }
        // Day-month like the rest of the app, keeping the year: "1 Dec 2026". No-break spaces keep each date whole,
        // so a long span wraps only between the two dates.
        return date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: Locale(identifier: "en_GB"),
                                               calendar: YouDates.calendar, timeZone: YouDates.calendar.timeZone))
            .replacingOccurrences(of: " ", with: "\u{00A0}")
    }

    @ViewBuilder private func details(_ preview: MacroFactorPreview) -> some View {
        let plan = preview.plan
        VStack(spacing: 2) {
            Text(source.parsed.rowCountsByDay.count.formatted()).bakerType(BakerType.heroCompact)
            Text(l10n.text("fe.profileDays")).bakerType(BakerType.metadataItalic)
        }.frame(maxWidth: .infinity).padding(.bottom, 16).accessibilityElement(children: .combine)
        group {
            if let range = source.parsed.dateRange {
                // The span stacks under its label at accessibility sizes, as YouRowLabel does.
                YouRowLabel(title: l10n.text("fe.profileSpan"),
                            value: l10n.text("mf.range", values: ["first": dateLabel(range.lowerBound), "last": dateLabel(range.upperBound)]))
                    .accessibilityElement(children: .combine)
                YouDivider()
            }
            count("newMeals", preview.counts.mealsAdded)
            YouDivider()
            count("newFoods", preview.counts.foodsAdded)
            if preview.counts.mealsAdded > 0 {
                YouDivider()
                count("items", preview.counts.itemsAdded)
                YouDivider()
                count("itemless", preview.counts.itemlessMealsAdded)
                YouDivider()
                count("notime", preview.counts.missingTimeRows)
                if preview.counts.missingMacroRows > 0 {
                    YouDivider()
                    count("missing", preview.counts.missingMacroRows)
                }
            }
        }
        note(l10n.text("fe.profileImported"))
        existingSections(preview.counts)
        group {
            if !plan.overlappingDays.isEmpty {
                row { Toggle(l10n.text("mf.overlap"), isOn: $options.overlap).accessibilityIdentifier("mf-overlap") }
                YouDivider()
                DisclosureGroup(isExpanded: $showOverlap) {
                    ForEach(plan.overlappingDays.sorted(), id: \.self) { day in
                        let rows = source.parsed.rowCountsByDay[day, default: 0]
                        LabeledContent(dateLabel(day), value: l10n.text(rows == 1 ? "mf.oneRow" : "mf.rows", values: ["count": rows.formatted()]))
                            .monospacedDigit().frame(minHeight: 32)
                    }
                } label: {
                    LabeledContent {
                        Text(plan.overlappingDays.count.formatted()).bakerType(BakerType.numeral).monospacedDigit()
                            .foregroundStyle(BakerSemanticColor.primaryLabel.color)
                    } label: { Text(l10n.text("mf.days")) }
                        .accessibilityElement(children: .ignore).accessibilityLabel(l10n.text("mf.days"))
                        .accessibilityValue(plan.overlappingDays.count.formatted())
                }
                .padding(.horizontal, 16).padding(.vertical, 6).frame(minHeight: 44)
                YouDivider()
            }
            row { Toggle(l10n.text("mf.singles"), isOn: $options.singles).accessibilityIdentifier("mf-singles") }
        }
        .tint(nil)
        .onChange(of: options) { _, _ in BakerHaptic.selection.fire() }
        .disabled(writing || reviewedOptions != options)
        .padding(.top, 18)
        if !options.singles { note(l10n.text("fe.profileThreshold")) }
        let servings = preview.examples.filter { $0.servingQuantity != nil && $0.servingWeightGrams != nil }
        if !servings.isEmpty {
            header("mf.servings")
            group {
                ForEach(Array(servings.enumerated()), id: \.element.line) { index, item in
                    if index > 0 { YouDivider() }
                    if let quantity = item.servingQuantity, let weight = item.servingWeightGrams {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: item.name)
                            Text(l10n.text(item.servingLabel.isEmpty || item.servingLabel == "g" ? "mf.grams" : "mf.equation", values: ["quantity": quantity.formatted(),
                                "label": item.servingLabel, "weight": weight.formatted(), "grams": (quantity * weight).formatted()]))
                                .bakerType(BakerType.metadataItalic).foregroundStyle(BakerSemanticColor.secondaryLabel.color)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16).padding(.vertical, 8).frame(minHeight: 44)
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
        let columns = Set(source.parsed.unknownHeaders).union(source.parsed.unsupportedColumnCounts.keys).sorted()
        if !plan.skipped.isEmpty || !columns.isEmpty {
            group {
                if !plan.skipped.isEmpty {
                    DisclosureGroup(isExpanded: $showSkipped) {
                        ForEach(plan.skipped, id: \.line) { item in
                            Text(l10n.text("mf.row", values: ["line": String(item.line), "reason": item.reason]))
                                .bakerType(BakerType.metadata).fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 4)
                        }
                    } label: { skippedLabel("skipped", plan.skipped.count) }
                    .padding(.horizontal, 16).padding(.vertical, 6).frame(minHeight: 44)
                }
                if !plan.skipped.isEmpty, !columns.isEmpty { YouDivider() }
                if !columns.isEmpty {
                    DisclosureGroup(isExpanded: $showUnsupported) {
                        ForEach(columns, id: \.self) { header in
                            LabeledContent(header, value: source.parsed.unsupportedColumnCounts[header].map(String.init) ?? "")
                                .frame(minHeight: 32)
                        }
                    } label: { skippedLabel("unsupported", columns.count) }
                    .padding(.horizontal, 16).padding(.vertical, 6).frame(minHeight: 44)
                }
            }
            .tint(BakerSemanticColor.primaryLabel.color)
            .padding(.top, 18)
        }
    }

    private func skippedLabel(_ key: String, _ number: Int) -> some View {
        LabeledContent(l10n.text("mf." + key), value: number.formatted())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(l10n.text("mf." + key))
            .accessibilityValue(number.formatted())
    }

    private func count(_ key: String, _ number: Int) -> some View {
        // Spec ink role: counts are figures the user is checking, so --ink with serif numerals,
        // not LabeledContent's secondary grey.
        LabeledContent {
            Text(number.formatted()).bakerType(BakerType.numeral).monospacedDigit()
                .foregroundStyle(BakerSemanticColor.primaryLabel.color)
        } label: {
            Text(l10n.text("mf." + key))
        }
            .padding(.horizontal, 16).padding(.vertical, 6).frame(minHeight: 44)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(l10n.text("mf." + key))
            .accessibilityValue(number.formatted())
    }

    private func commit(_ preview: MacroFactorPreview) {
        guard preview.counts.hasAdditions, !writing, reviewedOptions == options else { return }
        writing = true
        Task {
            defer { writing = false }
            do {
                let counts = try await source.store.importMacroFactor(preview.plan)
                await historyChanged()
                result = counts
                BakerHaptic.success.fire()
            } catch {
                BakerHaptic.warning.fire()
                failed = true
            }
        }
    }
}
