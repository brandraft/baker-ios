import Foundation
import BakerLedger
import BakerNutrition

public extension Meal {
    var isMacroFactorEntry: Bool { id.hasPrefix(MacroFactorPlan.mealPrefix) }
}

/// Owns the decoded rows for one review. Changing either option reuses the parsed data.
public struct MacroFactorReview: Identifiable, Sendable {
    public let id = UUID()
    public let initialPreview: MacroFactorPreview
    public let parsed: MacroFactorParseResult
    public let document: LedgerDocument
    public let store: LedgerStore

    public static func read(_ url: URL, ledger: LocalLedger) async throws -> Self {
        let parsed = try await Task.detached(priority: .userInitiated) {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            return try MacroFactorFoodLog.parse(Data(contentsOf: url))
        }.value
        let store = try await ledger.open()
        let document = await store.snapshot()
        return await Task.detached(priority: .userInitiated) {
            let preview = Self.makePreview(parsed: parsed, document: document, includeOverlap: false, includeSingles: false)
            return Self(initialPreview: preview, parsed: parsed, document: document, store: store)
        }.value
    }

    public func preview(includeOverlap: Bool, includeSingles: Bool) async -> MacroFactorPreview {
        if !includeOverlap && !includeSingles { return initialPreview }
        return await Task.detached(priority: .userInitiated) {
            Self.makePreview(parsed: parsed, document: document, includeOverlap: includeOverlap, includeSingles: includeSingles)
        }.value
    }

    private static func makePreview(parsed: MacroFactorParseResult, document: LedgerDocument, includeOverlap: Bool, includeSingles: Bool) -> MacroFactorPreview {
        let plan = MacroFactorPlan(parsed, document: document, includeLoggedDays: includeOverlap, includeSingleMealFoods: includeSingles)
        let skipped = Set(plan.skipped.map(\.line))
        let weighed = parsed.rows.filter { row in
            !skipped.contains(row.line) && (includeOverlap || !plan.overlappingDays.contains(row.day))
                && (row.servingQuantity ?? 0) > 0 && (row.servingWeightGrams ?? 0) > 0
        }
        let groups = Dictionary(grouping: weighed) { FoodSearchText.fold($0.name) }
        let ranked = groups.values.sorted { lhs, rhs in
            lhs.count == rhs.count ? lhs[0].line < rhs[0].line : lhs.count > rhs.count
        }
        let examples = ranked.prefix(3).compactMap { rows in
            let servings = Dictionary(grouping: rows, by: Serving.init)
            return servings.values.sorted {
                $0.count == $1.count ? $0[0].line < $1[0].line : $0.count > $1.count
            }.first?.first
        }
        return MacroFactorPreview(counts: plan.counts(in: document), plan: plan, examples: examples)
    }
}

private struct Serving: Hashable {
    let quantity: Double?
    let label: String
    let weight: Double?

    init(_ row: MacroFactorFoodLogRow) {
        quantity = row.servingQuantity
        label = row.servingLabel
        weight = row.servingWeightGrams
    }
}

public struct MacroFactorPreview: Sendable {
    public let counts: MacroFactorImportCounts
    public let plan: MacroFactorPlan
    public let examples: [MacroFactorFoodLogRow]
}
