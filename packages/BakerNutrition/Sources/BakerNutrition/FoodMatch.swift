import Foundation

/// A food proposed for a model's description, with how much of the description it covers.
public struct FoodMatch: Equatable, Sendable {
    public var result: FoodSearchResult
    /// Description words the search required (all of them, or the largest subset with results).
    public var matchedTerms: Int
    /// Description words that appear in the food's name or aliases.
    public var overlap: Int

    public var food: Food { result.food }

    /// Best first: more of the description searched, then more words shared, then search score
    /// in whole points; within a point, everyday foods (those with hand-written aliases, such
    /// as the generic roasted chicken) before specialised ones (a chicken roll).
    public static func ranked(_ matches: [FoodMatch]) -> [FoodMatch] {
        matches.sorted { lhs, rhs in
            if lhs.matchedTerms != rhs.matchedTerms { return lhs.matchedTerms > rhs.matchedTerms }
            if lhs.overlap != rhs.overlap { return lhs.overlap > rhs.overlap }
            let lhsPoints = lhs.result.score.rounded(.down), rhsPoints = rhs.result.score.rounded(.down)
            if lhsPoints != rhsPoints { return lhsPoints > rhsPoints }
            if lhs.food.aliases.isEmpty != rhs.food.aliases.isEmpty { return !lhs.food.aliases.isEmpty }
            if lhs.result.score != rhs.result.score { return lhs.result.score > rhs.result.score }
            if lhs.food.name.count != rhs.food.name.count { return lhs.food.name.count < rhs.food.name.count }
            return lhs.food.id < rhs.food.id
        }
    }
}

public extension FoodBank {
    /// Foods for a database-style description from a model ("basmati rice, cooked"), best first.
    ///
    /// Deterministic: the whole description is searched first; when nothing matches, the
    /// largest subsets of its words are tried (at most six words are used), pooling every
    /// subset of that size and ranking by how many description words each food shares.
    /// Returns an empty list when no word matches any food.
    func matches(
        for description: String,
        history: FoodSearchHistory = .empty,
        limit: Int = 5,
        now: Date = Date()
    ) -> [FoodMatch] {
        let words = FoodMatching.words(description)
        guard !words.isEmpty, limit > 0 else { return [] }
        let stems = Set(words.map(FoodSearchText.stem))

        func run(_ terms: [String]) -> [FoodSearchResult] {
            // A trailing space marks the query complete, so the last word is not a prefix.
            search(terms.joined(separator: " ") + " ", history: history, limit: 30, now: now)
        }

        // A preparation alone ("whole cooked") can match an unrelated food. If the
        // bank knows a food word in the description, keep one when dropping words.
        let preparation = FoodSearchText.plainWords.union(["sliced", "diced", "chopped", "peeled", "cubed", "grilled", "baked", "fried", "boiled", "roasted", "steamed"])
        var foodWords = Set<Int>()
        for size in stride(from: words.count, through: 1, by: -1) {
            if size == words.count - 1 {
                foodWords = Set(words.indices.filter { !preparation.contains(words[$0]) && matchCount(words[$0] + " ") > 0 })
            }
            var pooled: [String: FoodMatch] = [:]
            for subset in FoodMatching.subsets(of: words.count, size: size) {
                if !foodWords.isEmpty && foodWords.isDisjoint(with: subset) { continue }
                for result in run(subset.map { words[$0] }) {
                    if let existing = pooled[result.food.id], existing.result.score >= result.score { continue }
                    pooled[result.food.id] = FoodMatch(
                        result: result, matchedTerms: size, overlap: FoodMatching.overlap(stems, result.food))
                }
            }
            if !pooled.isEmpty {
                return Array(FoodMatch.ranked(Array(pooled.values)).prefix(limit))
            }
        }
        return []
    }
}

enum FoodMatching {
    static let maxWords = 6

    /// Folded words of a description without joining words, numbers or repeats.
    static func words(_ description: String) -> [String] {
        var seen = Set<String>()
        return FoodSearchText.tokens(description)
            .filter { !FoodSearchText.optionalWords.contains($0) && !$0.allSatisfy(\.isNumber) }
            .filter { seen.insert(FoodSearchText.stem($0)).inserted }
            .prefix(maxWords)
            .map { $0 }
    }

    static func overlap(_ stems: Set<String>, _ food: Food) -> Int {
        let tokens = ([food.name] + food.aliases).flatMap(FoodSearchText.tokens).map(FoodSearchText.stem)
        return stems.intersection(tokens).count
    }

    /// Index subsets of `0..<count` with `size` members, in lexicographic order.
    static func subsets(of count: Int, size: Int) -> [[Int]] {
        guard size > 0, size <= count else { return [] }
        var result: [[Int]] = []
        var current: [Int] = []
        func build(from start: Int) {
            if current.count == size {
                result.append(current)
                return
            }
            guard start < count else { return }
            for index in start..<count where count - index >= size - current.count {
                current.append(index)
                build(from: index + 1)
                current.removeLast()
            }
        }
        build(from: 0)
        return result
    }
}
