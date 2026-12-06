import Foundation

// MARK: - Public types

/// The serving a person last logged for a food.
public struct FoodServing: Codable, Equatable, Hashable, Sendable {
    public var label: String
    public var quantity: Double
    public var grams: Double

    public init(label: String, quantity: Double, grams: Double) {
        self.label = label
        self.quantity = quantity
        self.grams = grams
    }
}

/// What a person has logged before, derived from the diary by the caller.
public struct FoodSearchHistory: Equatable, Sendable {
    public struct Entry: Equatable, Sendable {
        public var foodId: String
        public var count: Int
        public var lastUsed: Date
        public var lastServing: FoodServing?

        public init(foodId: String, count: Int, lastUsed: Date, lastServing: FoodServing? = nil) {
            self.foodId = foodId
            self.count = count
            self.lastUsed = lastUsed
            self.lastServing = lastServing
        }
    }

    public private(set) var entries: [String: Entry]

    public init(_ entries: [Entry] = []) {
        var byId: [String: Entry] = [:]
        for entry in entries {
            if let existing = byId[entry.foodId], existing.lastUsed >= entry.lastUsed { continue }
            byId[entry.foodId] = entry
        }
        self.entries = byId
    }

    public static let empty = FoodSearchHistory()

    public subscript(foodId: String) -> Entry? { entries[foodId] }

    /// Score added to a matching food: logged at all ranks above never logged,
    /// then more often and more recently ranks higher.
    func boost(for foodId: String, now: Date) -> Double {
        guard let entry = entries[foodId] else { return 0 }
        let days = max(0, now.timeIntervalSince(entry.lastUsed) / 86_400)
        return 25 + 4 * log2(1 + Double(max(entry.count, 1))) + 8 * exp(-days / 14)
    }
}

public struct FoodSearchResult: Equatable, Sendable {
    public var food: Food
    public var score: Double
    /// A complete food name, everyday alias, or named USDA food group heading matched.
    public var identifiesFood: Bool
    /// The alias that matched, when the match came from an everyday name.
    public var matchedAlias: String?
    /// The serving last logged for this food, from history.
    public var lastServing: FoodServing?

    public init(food: Food, score: Double, matchedAlias: String? = nil, lastServing: FoodServing? = nil, identifiesFood: Bool = false) {
        self.food = food
        self.identifiesFood = identifiesFood
        self.score = score
        self.matchedAlias = matchedAlias
        self.lastServing = lastServing
    }
}

public extension FoodBank {
    /// Count all matching foods without ranking or materializing result rows.
    func matchCount(_ query: String) -> Int { index.matchCount(query) }

    /// The unique shortest completion when several bank words share an unfinished word.
    func shortestCompletion(of prefix: String) -> String? { index.shortestCompletion(of: prefix) }

    /// Searches the whole bank. Every query term must match a name or alias
    /// token; the last term may be a prefix while the user is still typing.
    func search(
        _ query: String,
        history: FoodSearchHistory = .empty,
        limit: Int = 20,
        now: Date = Date()
    ) -> [FoodSearchResult] {
        index.search(query, history: history, limit: limit, now: now).map { hit in
            FoodSearchResult(
                food: foods[hit.position],
                score: hit.score,
                matchedAlias: hit.aliasIndex.map { foods[hit.position].aliases[$0] },
                lastServing: history[foods[hit.position].id]?.lastServing, identifiesFood: hit.identifiesFood
            )
        }
    }

    /// Foods from history, most recently logged first.
    func recentFoods(history: FoodSearchHistory, limit: Int = 20) -> [FoodSearchResult] {
        history.entries.values
            .sorted { ($0.lastUsed, $1.foodId) > ($1.lastUsed, $0.foodId) }
            .compactMap { entry in
                food(id: entry.foodId).map {
                    FoodSearchResult(food: $0, score: 0, matchedAlias: nil, lastServing: entry.lastServing)
                }
            }
            .prefix(limit)
            .map { $0 }
    }
}

// MARK: - Text

/// Case and diacritic folding, tokenising and light singularising, shared by
/// the index and queries so both sides normalise the same way.
public enum FoodSearchText {
    public static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).lowercased()
    }

    /// Folded alphanumeric tokens. Apostrophes are removed first ("tso's" -> "tsos").
    public static func tokens(_ text: String) -> [String] {
        if let ascii = asciiTokens(text) { return ascii }
        return fold(text)
            .replacingOccurrences(of: "'", with: "")
            .replacingOccurrences(of: "\u{2019}", with: "")
            .split(whereSeparator: { !($0.isLetter || $0.isNumber) })
            .map(String.init)
    }

    /// Fast path for plain ASCII text (nearly every USDA name); same result as
    /// the folding path.
    private static func asciiTokens(_ text: String) -> [String]? {
        var tokens: [String] = []
        var current: [UInt8] = []
        for byte in text.utf8 {
            switch byte {
            case 0x80...: return nil
            case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "0")...UInt8(ascii: "9"):
                current.append(byte)
            case UInt8(ascii: "A")...UInt8(ascii: "Z"):
                current.append(byte + 32)
            case UInt8(ascii: "'"):
                continue
            default:
                if !current.isEmpty {
                    tokens.append(String(decoding: current, as: UTF8.self))
                    current.removeAll(keepingCapacity: true)
                }
            }
        }
        if !current.isEmpty { tokens.append(String(decoding: current, as: UTF8.self)) }
        return tokens
    }

    /// "berries" -> "berry", "potatoes" -> "potato", "sandwiches" -> "sandwich",
    /// "cookie" and "cookies" -> "cooky". Only needs to agree with itself.
    public static func stem(_ token: String) -> String {
        var word = token
        if word.count > 3, word.hasSuffix("s"), !word.hasSuffix("ss"), !word.hasSuffix("us") {
            if word.hasSuffix("ches") || word.hasSuffix("shes") || word.hasSuffix("xes")
                || word.hasSuffix("zes") || word.hasSuffix("sses") {
                word.removeLast(2)
            } else {
                word.removeLast()
            }
        }
        if word.count > 3, word.hasSuffix("ie") {
            word.removeLast(2)
            word += "y"
        } else if word.count > 4, word.hasSuffix("oe") {
            word.removeLast()
        }
        return word
    }

    /// Joining words that may be absent from a name without failing the match.
    static let optionalWords: Set<String> = ["and", "with", "or", "of", "the", "a", "an", "in", "on", "w"]

    /// Words naming the default form of a food.
    static let plainWords: Set<String> = ["raw", "plain", "cooked", "regular", "fresh", "whole", "100"]
}

// MARK: - Index

struct FoodSearchIndex: Sendable {
    struct Token: Sendable {
        var raw: Int32
        var stem: Int32
    }

    struct Field: Sendable {
        var tokens: [Token]
        /// Comma segment of each token. USDA descriptions read head first
        /// ("Rice, white, cooked"), so earlier segments weigh more.
        var segments: [UInt8]
        /// What leaving each token unmatched costs.
        var cost: [Double]
        /// The head noun: the last word of the first segment ("peas" in
        /// "Green peas, raw", "salad" in "Pea salad").
        var head: Int
        /// Words naming the food itself: the first segment, up to an "or" that offers an
        /// alternative ("chicken tenders" in "Chicken tenders or strips, breaded").
        var headLength: Int
        var requiredSlots: [Int]
        var classNameSlots: [Int]
    }

    struct Hit {
        var position: Int
        var score: Double
        var aliasIndex: Int?
        var identifiesFood = false
    }

    /// Sorted, so a prefix is a contiguous id range.
    private let rawVocabulary: [String]
    private let stemIds: [String: Int32]
    private let postingsByRaw: [[Int32]]
    private let postingsByStem: [[Int32]]
    private let names: [Field]
    private let aliases: [[Field]]
    private let ids: [String]
    /// Leading entries of `aliases` that are hand-written; any after them is the source name.
    private let curatedAliasCounts: [Int]
    private let sourceBonus: [Double]
    private let nameLengths: [Int]

    private static let sourceBonusByKey: [String: Double] = [
        "usda_fdc_fndds": 2,
        "usda_fdc_foundation": 2,
        "usda_fdc_sr_legacy": 0,
    ]

    private let ownFood: [Bool]

    private static let classHeadings: Set<String> = ["nut", "seed", "fish", "crustacean", "beverage", "bread", "cheese", "coffee"]

    init(foods: [Food]) {
        typealias Parts = (tokens: [String], segments: [UInt8], cost: [Double], head: Int, headLength: Int)
        func split(_ text: String) -> Parts {
            var parts: Parts = ([], [], [], 0, 0)
            for (segment, part) in text.split(separator: ",", omittingEmptySubsequences: false).enumerated() {
                let partTokens = FoodSearchText.tokens(String(part))
                // "NS as to fat" (FNDDS: not specified) marks the default form.
                let unspecified = partTokens.starts(with: ["ns", "as", "to"])
                // "Vodka and lemonade" names two foods; neither side is a mere modifier.
                let compound = partTokens.contains { FoodSearchText.optionalWords.contains($0) }
                for (offset, token) in partTokens.enumerated() {
                    let cost: Double
                    if unspecified {
                        cost = 0.05
                    } else if FoodSearchText.plainWords.contains(token) {
                        cost = 0.25
                    } else if FoodSearchText.optionalWords.contains(token) {
                        cost = 0.3
                    } else if segment == 0 {
                        // A missing head changes what the food is; a missing modifier refines it.
                        cost = offset == partTokens.count - 1 || compound ? 2.5 : 1.5
                    } else {
                        cost = segment == 1 ? 1.2 : 0.5
                    }
                    parts.cost.append(cost)
                }
                if segment == 0 {
                    parts.head = max(0, partTokens.count - 1)
                    parts.headLength = partTokens.dropFirst().firstIndex(of: "or") ?? partTokens.count
                }
                parts.tokens += partTokens
                parts.segments += Array(repeating: UInt8(min(segment, 255)), count: partTokens.count)
            }
            return parts
        }

        let nameParts = foods.map { split($0.name) }
        // The source's own wording is searchable like an alias but earns no alias bonus.
        let aliasParts = foods.map { food in (food.aliases + (food.sourceName.map { [$0] } ?? [])).map { split($0) } }

        var rawSet = Set<String>()
        for part in nameParts { rawSet.formUnion(part.tokens) }
        for parts in aliasParts { for part in parts { rawSet.formUnion(part.tokens) } }
        let vocabulary = rawSet.sorted()
        var rawIds: [String: Int32] = [:]
        rawIds.reserveCapacity(vocabulary.count)
        for (id, token) in vocabulary.enumerated() { rawIds[token] = Int32(id) }

        var stemIds: [String: Int32] = [:]
        var rawToStem = [Int32](repeating: 0, count: vocabulary.count)
        for (id, token) in vocabulary.enumerated() {
            let stem = FoodSearchText.stem(token)
            let stemId: Int32
            if let existing = stemIds[stem] {
                stemId = existing
            } else {
                stemId = Int32(stemIds.count)
                stemIds[stem] = stemId
            }
            rawToStem[id] = stemId
        }

        func field(_ part: Parts) -> Field {
            Field(
                tokens: part.tokens.map { token in
                    let raw = rawIds[token]!
                    return Token(raw: raw, stem: rawToStem[Int(raw)])
                },
                segments: part.segments,
                cost: part.cost,
                head: part.head,
                headLength: part.headLength,
                requiredSlots: part.tokens.indices.filter { !FoodSearchText.optionalWords.contains(part.tokens[$0]) },
                classNameSlots: part.headLength == 1 && part.tokens.first.map({ Self.classHeadings.contains(FoodSearchText.stem($0)) }) == true
                    ? part.tokens.indices.filter { part.segments[$0] == 1 && !FoodSearchText.optionalWords.contains(part.tokens[$0]) } : []
            )
        }

        var postingsByRaw = [[Int32]](repeating: [], count: vocabulary.count)
        var postingsByStem = [[Int32]](repeating: [], count: stemIds.count)
        var names: [Field] = []
        var aliases: [[Field]] = []
        names.reserveCapacity(foods.count)
        aliases.reserveCapacity(foods.count)
        for position in foods.indices {
            let name = field(nameParts[position])
            let aliasFields = aliasParts[position].map(field)
            names.append(name)
            aliases.append(aliasFields)
            let food = Int32(position)
            for token in name.tokens + aliasFields.flatMap(\.tokens) {
                // Positions are visited in order, so a posting list stays sorted
                // and only needs a check against its last element.
                if postingsByRaw[Int(token.raw)].last != food { postingsByRaw[Int(token.raw)].append(food) }
                if postingsByStem[Int(token.stem)].last != food { postingsByStem[Int(token.stem)].append(food) }
            }
        }

        self.rawVocabulary = vocabulary
        self.stemIds = stemIds
        self.postingsByRaw = postingsByRaw
        self.postingsByStem = postingsByStem
        self.ownFood = foods.map { ["custom", "recipe"].contains($0.category) }
        self.names = names
        self.aliases = aliases
        self.ids = foods.map(\.id)
        self.curatedAliasCounts = foods.map(\.aliases.count)
        self.sourceBonus = foods.map { Self.sourceBonusByKey[$0.source] ?? 0 }
        self.nameLengths = foods.map { $0.name.count }
    }

    // MARK: Query

    private struct Term {
        var stem: Int32?
        /// Raw token ids sharing the typed prefix (last term only).
        var prefix: Range<Int32>?
        var optional: Bool
        var corrections: Set<Int32> = []

        func matches(_ token: Token) -> Bool {
            token.stem == stem || corrections.contains(token.stem) || (prefix?.contains(token.raw) ?? false)
        }

        func matchesExactly(_ token: Token) -> Bool {
            token.stem == stem || corrections.contains(token.stem)
        }
    }

    private func terms(for query: String) -> [Term] {
        let tokens = FoodSearchText.tokens(query)
        guard !tokens.isEmpty else { return [] }
        let stillTyping = query.last.map { $0.isLetter || $0.isNumber } ?? false
        let allOptional = tokens.allSatisfy { FoodSearchText.optionalWords.contains($0) }
        return tokens.enumerated().map { offset, token in
            let isLast = offset == tokens.count - 1
            let stem = stemIds[FoodSearchText.stem(token)]
            let prefix = isLast && stillTyping ? prefixRange(token) : nil
            var corrections: Set<Int32> = []
            if stem == nil && prefix == nil && token.count >= 4 {
                let matches = rawVocabulary.filter { Self.oneEditApart(token, $0) }
                let sameLength = matches.filter { $0.count == token.count }
                corrections = Set((sameLength.isEmpty ? matches : sameLength).compactMap { stemIds[FoodSearchText.stem($0)] })
            }
            return Term(stem: stem, prefix: prefix,
                optional: !allOptional && FoodSearchText.optionalWords.contains(token), corrections: corrections)
        }
    }

    /// A bounded spelling fallback, only after exact/stem/prefix matching fails.
    private static func oneEditApart(_ lhs: String, _ rhs: String) -> Bool {
        let a = Array(lhs), b = Array(rhs)
        guard abs(a.count - b.count) <= 1 else { return false }
        if a.count == b.count {
            let differences = a.indices.filter { a[$0] != b[$0] }
            if differences.count == 1 { return true }
            if differences.count == 2 {
                let i = differences[0], j = differences[1]
                return j == i + 1 && a[i] == b[j] && a[j] == b[i]
            }
            return false
        }
        let shorter = a.count < b.count ? a : b, longer = a.count < b.count ? b : a
        var i = 0, j = 0, skipped = false
        while i < shorter.count && j < longer.count {
            if shorter[i] == longer[j] { i += 1; j += 1 }
            else if !skipped { skipped = true; j += 1 }
            else { return false }
        }
        return true
    }

    func shortestCompletion(of prefix: String) -> String? {
        guard stemIds[FoodSearchText.stem(prefix)] == nil, let range = prefixRange(prefix), range.count > 1 else { return nil }
        let words = rawVocabulary[Int(range.lowerBound)..<Int(range.upperBound)]
        guard let shortest = words.min(by: { $0.count < $1.count }),
              !words.contains(where: { $0 != shortest && $0.count == shortest.count }) else { return nil }
        return shortest
    }

    private func prefixRange(_ prefix: String) -> Range<Int32>? {
        var low = 0, high = rawVocabulary.count
        while low < high {
            let mid = (low + high) / 2
            if rawVocabulary[mid] < prefix { low = mid + 1 } else { high = mid }
        }
        let start = low
        high = rawVocabulary.count
        while low < high {
            let mid = (low + high) / 2
            if rawVocabulary[mid].hasPrefix(prefix) { low = mid + 1 } else { high = mid }
        }
        return start < low ? Int32(start)..<Int32(low) : nil
    }

    private func candidates(for terms: [Term]) -> [UInt64] {
        guard terms.contains(where: { !$0.optional }) else { return [] }
        // Candidates: foods where every required term matches some name or alias token.
        let wordCount = (names.count + 63) / 64
        var candidates: [UInt64]?
        for term in terms where !term.optional {
            var bits = [UInt64](repeating: 0, count: wordCount)
            func mark(_ postings: [Int32]) {
                for food in postings { bits[Int(food) >> 6] |= 1 << UInt64(food & 63) }
            }
            if let stem = term.stem { mark(postingsByStem[Int(stem)]) }
            for stem in term.corrections { mark(postingsByStem[Int(stem)]) }
            if let prefix = term.prefix {
                for raw in prefix { mark(postingsByRaw[Int(raw)]) }
            }
            if var current = candidates {
                for word in 0..<wordCount { current[word] &= bits[word] }
                candidates = current
            } else {
                candidates = bits
            }
        }
        return candidates ?? []
    }

    func matchCount(_ query: String) -> Int {
        candidates(for: terms(for: query)).reduce(0) { $0 + $1.nonzeroBitCount }
    }

    func search(_ query: String, history: FoodSearchHistory, limit: Int, now: Date) -> [Hit] {
        guard limit > 0 else { return [] }
        let terms = terms(for: query)
        let candidates = candidates(for: terms)
        func precedes(_ lhs: Hit, _ rhs: Hit) -> Bool {
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            if nameLengths[lhs.position] != nameLengths[rhs.position] {
                return nameLengths[lhs.position] < nameLengths[rhs.position]
            }
            return ids[lhs.position] < ids[rhs.position]
        }
        var hits: [Hit] = []
        for word in candidates.indices where candidates[word] != 0 {
            var bits = candidates[word]
            while bits != 0 {
                let position = word * 64 + bits.trailingZeroBitCount
                bits &= bits - 1
                // Once a second batch fills, retain the best limit before scoring more.
                if hits.count > limit && hits.count - limit == limit {
                    hits.sort(by: precedes)
                    hits.removeLast(limit)
                }
                hits.append(score(position, terms: terms, history: history, now: now))
            }
        }

        hits.sort(by: precedes)
        return hits.prefix(limit).map { hit in
            var hit = hit
            hit.identifiesFood = identifies(hit.position, terms: terms)
            return hit
        }
    }

    // MARK: Scoring

    private func score(_ position: Int, terms: [Term], history: FoodSearchHistory, now: Date) -> Hit {
        var best = fieldScore(names[position], terms: terms)
        var aliasIndex: Int?
        for (offset, alias) in aliases[position].enumerated() {
            let curated = offset < curatedAliasCounts[position]
            let candidate = fieldScore(alias, terms: terms) + (curated ? aliasBonus(alias, terms) : 0)
            if candidate > best {
                best = candidate
                aliasIndex = curated ? offset : nil
            }
        }
        let boost = history.boost(for: ids[position], now: now)
        let personal = boost > 0 && identifies(position, terms: terms) ? boost : 0
        let total = best + sourceBonus[position] + personal
        return Hit(position: position, score: total, aliasIndex: aliasIndex)
    }

    /// USDA headings identify the food; later segments qualify it. A class such as
    /// "Bread, banana" needs its second segment. The final typed word may be unfinished.
    private func identifies(_ position: Int, terms: [Term]) -> Bool {
        let required = terms.filter { !$0.optional }
        guard !required.isEmpty else { return false }
        func covers(_ field: Field, slots: [Int]) -> Bool {
            !slots.isEmpty && required.allSatisfy { term in field.tokens.contains(where: term.matches) }
                && slots.allSatisfy { slot in required.contains { $0.matches(field.tokens[slot]) } }
        }
        let name = names[position]
        let curated = aliases[position].prefix(curatedAliasCounts[position])
        if ownFood[position] {
            return ([name] + curated).contains { field in
                let words = field.requiredSlots.map { field.tokens[$0] }
                return required.count <= words.count && zip(required, words).allSatisfy { $0.matches($1) }
            }
        }
        let head = name.classNameSlots.isEmpty ? name.requiredSlots.filter { $0 < name.headLength } : name.classNameSlots
        return covers(name, slots: head)
            || curated.contains { covers($0, slots: $0.requiredSlots) }
    }

    /// An alias is a curated everyday name: matching all of it beats any USDA
    /// description. Matching part of it earns no bonus ("apple" should not
    /// prefer apple pie because pie has the alias "apple pie").
    private func aliasBonus(_ field: Field, _ terms: [Term]) -> Double {
        var used = [Bool](repeating: false, count: field.tokens.count)
        for term in terms where !term.optional {
            guard let slot = slot(for: term, in: field, used: used) else { return 0 }
            used[slot] = true
        }
        let leftover = zip(used, field.tokens).filter { !$0.0 }.count
        return leftover == 0 ? 14 : 0
    }

    /// First unused token matching the term, preferring a whole-word match over a prefix.
    private func slot(for term: Term, in field: Field, used: [Bool]) -> Int? {
        if let exact = field.tokens.indices.first(where: { !used[$0] && term.matchesExactly(field.tokens[$0]) }) {
            return exact
        }
        return field.tokens.indices.first { !used[$0] && term.matches(field.tokens[$0]) }
    }

    /// How well one field (a name or an alias) answers the query. Complete
    /// matches dominate; then a matched leading word and matches in the first
    /// segments; then fewer leftover words, weighted by segment.
    private func fieldScore(_ field: Field, terms: [Term]) -> Double {
        let count = field.tokens.count
        guard count > 0 else { return 0 }
        var used = [Bool](repeating: false, count: count)
        var requiredMatched = 0, required = 0
        var prefixOnly = false
        var slots: [Int] = []
        for term in terms {
            if !term.optional { required += 1 }
            guard let slot = slot(for: term, in: field, used: used) else { continue }
            used[slot] = true
            slots.append(slot)
            if !term.optional { requiredMatched += 1 }
            if !term.matchesExactly(field.tokens[slot]) { prefixOnly = true }
        }

        guard requiredMatched == required else {
            return Double(requiredMatched) * 3
        }

        // A one-word first segment is often a class word ("Fish, salmon",
        // "Nuts, almonds"): when the query matches the next segment, treat it
        // as a leading match and charge the class word lightly.
        let classWord = !used[0] && field.segments.count > 1 && field.segments[1] == 1
            && slots.contains { field.segments[$0] == 1 }

        var score = 20.0
        if used[0] || classWord || used[min(field.head, count - 1)] { score += 8 }
        // The query names the food itself, its whole first segment ("Rice, cooked" for
        // "rice"), rather than a food it modifies ("Wine, rice", "Soup, rice").
        if !prefixOnly, field.headLength > 0, used.prefix(field.headLength).allSatisfy({ $0 }),
           slots.allSatisfy({ $0 < field.headLength }) {
            score += 3
        }
        if slots.allSatisfy({ field.segments[$0] <= 1 }) { score += 4 }
        if slots == slots.sorted() { score += 1 }
        // Leftover words cost by position; each later segment is capped, so a
        // long description ("Lemonade, fruit juice drink") is not punished
        // more than a short name with a different head ("Vodka and lemonade").
        var leftover = 0.0
        var segmentCost = 0.0
        var segment: UInt8 = 0
        for slot in 0..<count {
            if field.segments[slot] != segment {
                leftover += segment == 0 ? segmentCost : min(segmentCost, 1.5)
                segment = field.segments[slot]
                segmentCost = 0
            }
            guard !used[slot] else { continue }
            segmentCost += slot == 0 && classWord ? min(0.8, field.cost[slot]) : field.cost[slot]
        }
        leftover += segment == 0 ? segmentCost : min(segmentCost, 1.5)
        if leftover == 0 && !prefixOnly { score += 10 }
        score -= leftover
        if prefixOnly { score -= 3 }
        return score
    }
}
