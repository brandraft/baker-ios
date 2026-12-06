import Foundation
import BakerLedger
import BakerNutrition

/// A deterministic draft. No service, transport or model participates in reading it.
public struct LocalMealLine: Equatable, Identifiable, Sendable {
    public var id: String
    public var text: String
    public var selection: FoodSelection?
    public var isVague: Bool
    public var needsEstimate: Bool { isVague || selection == nil }
}

public struct LocalMealDraft: Equatable, Sendable {
    public var lines: [LocalMealLine]
    public var gap: LocalMealLine? { lines.first { $0.needsEstimate } }
    /// If nothing matched, all the text is the gap: the free-form describe flow remains intact.
    public func estimatePart(originalText: String) -> LocalMealLine? {
        if selections.isEmpty && !lines.isEmpty { return LocalMealLine(id: "unmatched-draft", text: originalText, selection: nil, isVague: false) }
        return gap
    }
    public var selections: [FoodSelection] { lines.compactMap(\.selection) }
    public var canAdd: Bool { !lines.isEmpty && lines.allSatisfy { $0.selection?.isValid == true } }
    public var totals: NutritionValues { LedgerMeal.totals(of: selections.map { $0.ledgerItem(id: $0.id) }) }
}

public enum LocalMealReader {
    private static let counts: [String: Double] = [
        "a": 1, "an": 1, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6,
        "seven": 7, "eight": 8, "nine": 9, "ten": 10, "eleven": 11, "twelve": 12,
        "half": 0.5, "quarter": 0.25
    ]
    private static let sizes: Set<String> = ["miniature", "small", "medium", "regular", "large"]
    private static let vague: Set<String> = ["bowl", "plate", "some", "handful", "pinch", "splash", "drizzle", "spoonful"]
    private static let namedUnits: Set<String> = [
        "cup", "tablespoon", "teaspoon", "slice", "piece", "pat", "serving", "scoop",
        "item", "glass", "bottle", "can", "shot", "stick", "bag", "patty", "fillet", "gram", "ounce", "milliliter"
    ]
    // US nutrition-label volume units. The food's household portion supplies its density.
    private static let milliliters = ["cup": 240.0, "tablespoon": 15, "teaspoon": 5, "fluidounce": 30, "milliliter": 1]
    private static func unitName(_ word: String) -> String {
        switch word {
        case "g", "grams": return "gram"
        case "ml", "milliliters", "millilitre", "millilitres": return "milliliter"
        case "oz", "ounces": return "ounce"
        case "tsp", "teaspoons": return "teaspoon"
        case "tbsp", "tablespoons": return "tablespoon"
        case "patties": return "patty"
        case "mini": return "miniature"
        default: return FoodSearchText.stem(word)
        }
    }

    private static func number(_ text: String) -> Double? {
        if let count = counts[text] { return count }
        let fields = text.components(separatedBy: "/")
        guard let top = Double(fields[0]), top.isFinite, top > 0 else { return nil }
        if fields.count == 1 { return top }
        guard fields.count == 2, let bottom = Double(fields[1]), bottom.isFinite, bottom > 0 else { return nil }
        return top / bottom
    }

    private struct Phrase {
        var count = 1.0
        var counted = false
        var explicitQuantity = false
        var unit: String?
        var size: String?
        var uncertain = false
        var query: String

        init(_ text: String) {
            var normalized = text.lowercased().replacingOccurrences(of: #"\bhalf\s+and\s+half\b"#, with: "half-and-half", options: .regularExpression)
            for (glyph, fraction) in [("½", " 1/2"), ("¼", " 1/4"), ("¾", " 3/4")] {
                normalized = normalized.replacingOccurrences(of: glyph, with: fraction)
            }
            normalized = normalized.replacingOccurrences(of: #"(?<=\d)(?=ml\b|g\b|oz\b)"#, with: " ", options: .regularExpression)
                .replacingOccurrences(of: #"\b(?:fl\.?\s*oz|fluid ounces?)\b"#, with: "fluidounce", options: .regularExpression)
            var words = normalized.split(whereSeparator: \.isWhitespace).map(String.init)[...]
            if let first = words.first, let value = number(first) {
                count = value
                counted = true
                words = words.dropFirst()
                if words.starts(with: ["and", "a"]), let fraction = words.dropFirst(2).first.flatMap(number), fraction < 1 {
                    count += fraction
                    words = words.dropFirst(3)
                } else if let next = words.first, let fraction = number(next), fraction < 1 {
                    count = ["a", "an", "one"].contains(first) && ["half", "quarter"].contains(next) ? fraction : value + fraction
                    words = words.dropFirst()
                }
                explicitQuantity = count != 1 || !["a", "an"].contains(first)
                if words.first == "a" || words.first == "an" { words = words.dropFirst() }
            }
            if let first = words.first, sizes.contains(unitName(first)), words.count > 1 {
                size = unitName(first)
                words = words.dropFirst()
            }
            if let first = words.first, vague.contains(unitName(first)) {
                uncertain = true
                unit = unitName(first)
                words = words.dropFirst()
            } else if let first = words.first, (namedUnits.contains(unitName(first)) || first == "fluidounce"), words.count > 1 {
                unit = unitName(first)
                words = words.dropFirst()
            }
            if words.first == "of" { words = words.dropFirst() }
            query = words.joined(separator: " ").replacingOccurrences(of: "half-and-half", with: "half and half")
        }
    }

    public static func readsLikeMeal(_ text: String) -> Bool {
        let phrase = Phrase(text)
        return phrase.counted || phrase.uncertain || text.contains(",") || text.contains("&")
            || text.lowercased().split(whereSeparator: \.isWhitespace).contains { ["and", "with", "on"].contains($0) }
    }

    // Retain the original substrings for review highlights. Try adjacent clauses as one dish
    // only for an exact name or alias. "Chicken with butter" must still produce two rows.
    private static let separator = try! NSRegularExpression(pattern: #"\s+(?:and|with|on)\s+|\s*&\s*"#, options: .caseInsensitive)
    private static func parts(_ text: String, library: FoodLibrary, now: Date?) -> [String] {
        text.components(separatedBy: CharacterSet(charactersIn: ",\n")).flatMap { fragment -> [String] in
            let text = fragment.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return [] }
            let range = NSRange(text.startIndex..., in: text)
            let breaks = separator.matches(in: text, range: range).compactMap { Range($0.range, in: text) }
            let separators = breaks.enumerated().compactMap { offset, split -> Range<String.Index>? in
                let connector = text[split].trimmingCharacters(in: .whitespaces).lowercased()
                if connector == "on" {
                    let end = offset + 1 < breaks.count ? breaks[offset + 1].lowerBound : text.endIndex
                    let right = Phrase(String(text[split.upperBound..<end])).query
                    guard breadQuery(right) != nil || (!namedUnits.contains(unitName(right)) && library.search(right + " ", limit: 1, now: now).first?.identifiesFood == true) else { return nil }
                }
                // The "and" of a mixed number is part of its quantity ("one and a half").
                let before = text[..<split.lowerBound].split(whereSeparator: \.isWhitespace).last
                let after = text[split.upperBound...].lowercased().split(whereSeparator: \.isWhitespace)
                if before?.lowercased() == "half", after.first == "half",
                   text[split].trimmingCharacters(in: .whitespaces).lowercased() == "and" { return nil }
                return (before.flatMap { number($0.lowercased()) } != nil
                    && text[split].trimmingCharacters(in: .whitespaces).lowercased() == "and"
                    && (after.starts(with: ["a", "half"]) || after.starts(with: ["a", "quarter"]))) ? nil : split
            }
            var pieces: [String] = []
            var start = text.startIndex, index = 0
            while index < separators.count {
                var end = index
                for last in stride(from: min(index + 3, separators.count), through: index + 1, by: -1) {
                    let upper = last < separators.count ? separators[last].lowerBound : text.endIndex
                    let phrase = Phrase(String(text[start..<upper]))
                    let query = phrase.query
                    // A quantity before a filling belongs to that food. A count of
                    // sandwiches belongs to the whole dish.
                    if (phrase.explicitQuantity || phrase.unit != nil), let on = query.range(of: " on "),
                       breadQuery(String(query[on.upperBound...])) != nil {
                        let filling = String(query[..<on.lowerBound])
                        let words = FoodSearchText.tokens(filling).map(FoodSearchText.stem)
                        let countsJoinedFillings = phrase.unit == nil && (words.contains("and") || filling.contains("&"))
                        if !words.contains("sandwich"), !countsJoinedFillings {
                            guard let named = library.search(filling + " ", limit: 1, now: now).first?.food,
                                  FoodSearchText.tokens(named.name).contains("sandwich") else { continue }
                            let name = FoodSearchText.tokens(named.name).map(FoodSearchText.stem)
                            guard name.filter({ $0 != "sandwich" }) == words ||
                                  named.aliases.contains(where: { FoodSearchText.tokens($0).map(FoodSearchText.stem) == words })
                            else { continue }
                        }
                    }
                    if query.contains(" on "), dishOnSide(query, library: library, now: now) != nil {
                        end = last
                        break
                    }
                    let tokens = FoodSearchText.tokens(query).map(FoodSearchText.stem)
                    if let food = library.search(query + " ", limit: 1, now: now).first?.food,
                       ([food.name] + food.aliases + food.name.components(separatedBy: ",")).contains(where: {
                           FoodSearchText.tokens($0).map(FoodSearchText.stem) == tokens
                       }) {
                        end = last
                        break
                    }
                }
                if end == separators.count { break }
                let piece = String(text[start..<separators[end].lowerBound])
                if !piece.isEmpty { pieces.append(piece) }
                start = separators[end].upperBound
                index = end + 1
            }
            if start < text.endIndex { pieces.append(String(text[start...])) }
            return pieces
        }
    }

    /// In the position after "on", a bread variety is a bread, even when its
    /// standalone bank entry names the grain. Keep the original text for review.
    private static func breadQuery(_ side: String) -> String? {
        if side == "bread" || side.hasSuffix(" bread") { return side }
        let varieties = ["wheat", "whole wheat", "whole grain", "white", "rye", "sourdough", "multigrain",
                         "pumpernickel", "wholemeal", "brown", "gluten free"]
        return varieties.contains(side) ? side + " bread" : nil
    }

    /// A retained "on" clause describes one dish. Its food must come before the
    /// connector and its accompaniment after it ("on a bun" cannot mean "no bun").
    private static func dishOnSide(_ query: String, library: FoodLibrary, now: Date?) -> FoodSearchResult? {
        guard let on = query.range(of: " on ") else { return nil }
        func words(_ text: Substring) -> Set<String> {
            Set(FoodSearchText.tokens(String(text)).map(FoodSearchText.stem)).subtracting(["a", "an", "the", "and", "with"])
        }
        let left = query[..<on.lowerBound], right = query[on.upperBound...]
        let side = words(right)
        func matches(_ name: Substring) -> [FoodSearchResult] {
            let food = words(name)
            return library.search(String(name) + " on " + right + " ", now: now).filter { result in
                ([result.food.name] + result.food.aliases).contains { field in
                    let field = field.lowercased()
                    guard let connector = field.range(of: " on ") else { return false }
                    let filling = field[..<connector.lowerBound]
                    let accompaniment = field[connector.upperBound...]
                    let segments = accompaniment.split(separator: ",")
                    guard let bread = segments.first, side.isSubset(of: words(bread)) else { return false }
                    if breadQuery(String(right)) != nil {
                        let head = filling.split(separator: ",").first ?? filling
                        guard words(head).subtracting(["sandwich"]).isSubset(of: food) else { return false }
                    }
                    // USDA can put the extra filling after the bread: "on wheat, with cheese".
                    let extras = segments.dropFirst().filter { $0.trimmingCharacters(in: .whitespaces).hasPrefix("with ") }
                    let namedFilling = extras.reduce(words(filling)) { $0.union(words($1)) }
                    return food.isSubset(of: namedFilling) && extras.allSatisfy { words($0).isSubset(of: food) }
                }
            }
        }
        if let match = matches(left).first { return match }
        // A curated name can describe the filling on a different bread (e.g. BLT).
        guard let base = library.search(String(left), limit: 1, now: now).first?.food,
              base.aliases.contains(where: { words($0[...]) == words(left) }) else { return nil }
        let expanded = base.name.lowercased().components(separatedBy: " on ")[0]
        let specified = words(expanded[...]).union(side).union(["on", "regular", "plain"])
        // An alias for the standard dish should not introduce reduced fat or sugar
        // when switching bread. Preserve search order for equally specific names.
        return matches(expanded[...]).min {
            words($0.food.name[...]).subtracting(specified).count < words($1.food.name[...]).subtracting(specified).count
        }
    }

    private static let preparationWords = Set(["plain", "raw", "fresh", "cooked", "unsweetened", "whole", "nonfat", "lowfat",
        "skim", "reduced", "fat", "low", "0", "1", "2", "brown", "free", "poached", "scrambled", "fried", "rotisserie", "stewed",
        "rolled", "steel", "cut", "salted",
        "grilled", "roasted", "baked", "boiled", "steamed", "broiled"].map(FoodSearchText.stem))

    private static func ingredient(_ query: String, library: FoodLibrary, now: Date?) -> FoodSearchResult? {
        if query.contains(" on ") { return dishOnSide(query, library: library, now: now) }
        var completed = (["guac": "guacamole", "mayo": "mayonnaise", "pb": "peanut butter", "spag": "spaghetti"][query] ?? query) + " "
        var result = library.search(completed, limit: 1, now: now).first
        if result == nil, query.hasSuffix(" mash") {
            completed = "mashed " + query.dropLast(5) + " "
            result = library.search(completed, limit: 1, now: now).first
        }
        if result?.identifiesFood != true, let last = FoodSearchText.tokens(query).last,
           last.count >= 3, last.allSatisfy(\.isLetter) {
            let prefix = completed.trimmingCharacters(in: .whitespaces)
            let stem = FoodSearchText.stem(last)
            let fields = result.map { [$0.food.name] + $0.food.aliases } ?? []
            let matchedWord = fields.contains { FoodSearchText.tokens($0).contains { FoodSearchText.stem($0) == stem } }
            if !matchedWord, let abbreviated = library.search(prefix, limit: 1, now: now).first, abbreviated.identifiesFood {
                completed = prefix
                result = abbreviated
                // Only correct a missing final letter inside the winning compound:
                // "chees" can be cheese or cheesecake, while "coco" can be cocoa or coconut.
                if prefix == last, last.count >= 4, let word = library.bank.shortestCompletion(of: last),
                   word.count == last.count + 1,
                   FoodSearchText.tokens(abbreviated.food.name).contains(where: { $0 != word && $0.hasPrefix(word) }),
                   let whole = library.search(word + " ", limit: 1, now: now).first, whole.identifiesFood {
                    completed = word + " "
                    result = whole
                }
            }
        }
        guard let hit = result else { return nil }
        guard library.history[hit.food.id] != nil,
              let plain = library.search(completed, limit: 1, now: now, history: .empty).first,
              plain.food.id != hit.food.id else { return hit }

        func words(_ text: String) -> Set<String> { Set(FoodSearchText.tokens(text).map(FoodSearchText.stem)) }
        let requested = words(query)
        if ([hit.food.name] + hit.food.aliases).contains(where: { words($0) == requested }) { return hit }
        // USDA headings or a specific FNDDS group establish the food family. Only
        // unrequested words describing the same ingredient may change the automatic pick.
        let bothFNDDS = hit.food.source == "usda_fdc_fndds" && plain.food.source == hit.food.source
        let sameGroup = bothFNDDS && hit.food.category == plain.food.category
        let joiningWords = ["and", "or", "with"]
        if bothFNDDS && !sameGroup {
            if hit.food.category == "Fried vegetables", plain.food.category == "Olives, pickles, pickled vegetables",
               !requested.contains("fried") { return plain }
            let extra = words(hit.food.category).subtracting(words(plain.food.category)).subtracting(joiningWords)
            guard extra.isSubset(of: preparationWords) else { return plain }
        }
        let heading = { (food: Food) in words(food.name.components(separatedBy: ",")[0]) }
        guard sameGroup || heading(hit.food) == heading(plain.food) else { return plain }
        // Single-ingredient raw produce can name a cultivar or stage of ripeness.
        if heading(hit.food) == heading(plain.food), words(hit.food.name).contains("raw"),
           words(plain.food.name).contains("raw"),
           ["Fruits and Fruit Juices", "Vegetables and Vegetable Products"].contains(hit.food.category) { return hit }
        let variant = hit.food.name.lowercased()
            .replacingOccurrences(of: "without sauce", with: "")
            .replacingOccurrences(of: "whole grain", with: "whole")
            .replacingOccurrences(of: "old fashioned", with: "")
        let added = words(variant).subtracting(requested.union(words(plain.food.name))).subtracting(joiningWords)
        return added.isSubset(of: preparationWords) ? hit : plain
    }

    public static func read(_ text: String, library: FoodLibrary, now: Date? = nil) -> LocalMealDraft {
        var cursor = text.startIndex
        var previousLiquid: Food?
        let lines = parts(text, library: library, now: now).enumerated().map { index, part in
            var phrase = Phrase(part)
            let range = text.range(of: part, range: cursor..<text.endIndex)
            let connector = range.map { text[cursor..<$0.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            if let range { cursor = range.upperBound }
            let bread = connector == "on" ? breadQuery(phrase.query) : nil
            if let bread {
                phrase.query = bread
                phrase.uncertain = !phrase.counted
            }
            let hit = ingredient(phrase.query, library: library, now: now)
            var food = hit?.food
            // The SR sourdough lists a 139 g slice. The FNDDS bread has regular and large slices.
            if ["sourdough", "sourdough bread", "sourdough toast"].contains(phrase.query),
               food == nil || food?.id == "fdc:172675",
               let bread = library.bank.food(id: "fdc:2707610") {
                food = bread
                if phrase.unit == nil || phrase.unit == "slice" {
                    phrase.unit = "slice"
                    phrase.size = phrase.size ?? "regular"
                }
            }
            // In "three falafel patties" the final noun can name the measure. Only strip it
            // when a candidate food actually has that measure.
            let words = phrase.query.split(separator: " ")
            if phrase.counted, phrase.unit == nil, words.count > 1, let last = words.last {
                let unit = unitName(String(last))
                if ["patty", "fillet"].contains(unit),
                   let candidate = library.search(words.dropLast().joined(separator: " "), limit: 1, now: now).first?.food,
                   measure(of: candidate, unit: unit, size: phrase.size) != nil {
                    food = candidate
                    phrase.unit = unit
                }
            }
            let liquid = food.map { isLiquid($0) || isMilkOrCream($0) } == true
            if connector == "with", let previousLiquid, let addition = food, liquid,
               !phrase.counted, phrase.unit == nil, phrase.size == nil {
                let base = previousLiquid.name.lowercased().components(separatedBy: ", ").prefix(2)
                let coffeeOrTea = ["Coffee", "Tea"].contains(previousLiquid.category)
                    || (previousLiquid.category == "Beverages" && base.contains { ["coffee", "tea"].contains($0) })
                phrase.unit = "fluidounce"
                phrase.uncertain = !(coffeeOrTea && isMilkOrCream(addition))
                // For a generic request, an unspecified-type record can supply the
                // source measure missing from the highest-ranked specific variety.
                if !phrase.uncertain, !isLiquid(addition), library.history[addition.id] == nil {
                    food = library.search(phrase.query, now: now).first(where: {
                        let name = $0.food.name.lowercased().components(separatedBy: ", ")
                        return name.first == phrase.query && name.dropFirst().contains { $0.hasPrefix("unspecified") }
                            && measure(of: $0.food, unit: "fluidounce", size: nil) != nil
                    })?.food ?? addition
                }
            }
            previousLiquid = liquid ? food : nil
            let id = "local-\(index)"
            // A bare word needs a named food,
            // not just a matching modifier. Leave it searchable for correction.
            let bareIngredient = !phrase.counted && phrase.unit == nil && phrase.size == nil
            if words.count == 1, let hit, !hit.identifiesFood, bareIngredient {
                return LocalMealLine(id: id, text: part, selection: nil, isVague: true)
            }
            let result = food.map { selection(of: $0, phrase: phrase, id: id, breadSide: bread != nil) }
            let selection = result?.selection
            return LocalMealLine(id: id, text: part, selection: selection?.isValid == true ? selection : nil,
                                 isVague: phrase.uncertain || result?.estimated == true)
        }
        return LocalMealDraft(lines: lines)
    }

    private static func suggestedBreadPortion(of food: Food) -> FoodPortion {
        let standard = FoodSelection.defaultPortion(of: food)
        let hasServing = food.portions.contains { $0.label == FoodSelection.standardServingLabel }
        let slices = food.portions.filter { portion in
            let label = portion.label.lowercased()
            // Without a standard serving, an unqualified slice can be baguette-sized.
            // Use the source's default measure unless it also identifies a regular slice.
            return label.contains("regular slice") || (label == "1 slice" && (hasServing || portion.grams == standard.grams))
        }
        return slices.min { abs($0.grams - standard.grams) < abs($1.grams - standard.grams) } ?? standard
    }

    private static func isMilkOrCream(_ food: Food) -> Bool {
        let head = food.name.lowercased().components(separatedBy: ",")[0]
        let words = FoodSearchText.tokens(food.name)
        return (["milk", "cream", "coffee creamer", "half and half"].contains(head) || food.category == "Plant-based milk")
            && !words.contains("dry") && !words.contains("whipped")
    }

    private static func isLiquid(_ food: Food) -> Bool {
        if measure(of: food, unit: "fluidounce", size: nil) != nil { return true }
        let drinks: Set<String> = ["milk", "juice", "beverage", "drink", "tea", "coffee", "beer", "wine", "water"]
        return !drinks.isDisjoint(with: FoodSearchText.tokens(food.category).map(FoodSearchText.stem))
            && measure(of: food, unit: "cup", size: nil) != nil
    }

    private static func selection(of food: Food, phrase: Phrase, id: String, breadSide: Bool) -> (selection: FoodSelection, estimated: Bool) {
        func selected(_ portion: FoodPortion, factor: Double = 1, estimated: Bool = false) -> (FoodSelection, Bool) {
            (FoodSelection(id: id, food: food, portion: portion, quantity: phrase.count * factor), estimated)
        }
        if breadSide, phrase.uncertain, phrase.unit == nil {
            return selected(suggestedBreadPortion(of: food), estimated: true)
        }
        if phrase.unit == "gram" { return selected(.hundredGrams, factor: 0.01) }
        var requestedUnit = phrase.unit
        if requestedUnit == "ounce" {
            if isLiquid(food) {
                requestedUnit = "fluidounce"
            } else {
                return selected(.hundredGrams, factor: 28.349523125 / 100)
            }
        }
        if let unit = requestedUnit, let volume = milliliters[unit] {
            // Prefer the source's own requested measure, then another measure of the same food.
            let candidates = [unit] + ["milliliter", "tablespoon", "teaspoon", "cup", "fluidounce"].filter { $0 != unit }
            for candidate in candidates {
                if let portion = measure(of: food, unit: candidate, size: nil), let base = milliliters[candidate] {
                    return selected(portion, factor: volume / (base * householdAmount(portion.label)))
                }
            }
        }
        if let portion = measure(of: food, unit: phrase.unit, size: phrase.size) {
            let glassEstimatedFromCup = phrase.unit == "glass" && !FoodSearchText.tokens(portion.label).contains("glass")
            return selected(portion, factor: 1 / householdAmount(portion.label), estimated: glassEstimatedFromCup)
        }
        if phrase.uncertain, let portion = estimate(of: food, measure: phrase.unit) {
            return selected(portion)
        }
        if let unit = phrase.unit, !["item", "slice", "piece"].contains(unit) {
            // The quantity belongs to the missing measure. Multiplying an unrelated
            // serving by it (e.g. 200 ml × one bar) would manufacture a weight.
            return (FoodSelection(id: id, food: food, portion: FoodSelection.defaultPortion(of: food), quantity: 1), true)
        }
        let portion = portion(of: food, unit: nil, counted: phrase.counted, preferSmallSpread: !phrase.counted)
        let divisor = phrase.counted && isWholePortion(portion, of: food) ? householdAmount(portion.label) : 1
        return selected(portion, factor: 1 / divisor, estimated: phrase.size != nil && !isWholePortion(portion, of: food))
    }

    private static func measure(of food: Food, unit: String?, size: String?) -> FoodPortion? {
        guard unit != nil || size != nil else { return nil }
        let household = food.portions.filter { $0 != .hundredGrams }
        // A label such as "1 cup, pieces" measures a cup. A "1 cup (8 fl oz)" is
        // also a cup. Neither is a single piece or a single fluid ounce.
        func words(_ p: FoodPortion) -> [String] {
            let main = p.label.lowercased().prefix { $0 != "(" && $0 != "," }
                .replacingOccurrences(of: "fl oz", with: "fluidounce")
            return FoodSearchText.tokens(String(main)).drop(while: { $0.allSatisfy(\.isNumber) }).map(unitName)
        }
        func matchesSize(_ portion: FoodPortion) -> Bool {
            size.map { FoodSearchText.tokens(portion.label).contains($0) } ?? true
        }
        let candidates = household.filter { p in
            let terms = words(p)
            if let unit, milliliters[unit] != nil, p.label.lowercased().contains("yield") { return false }
            guard matchesSize(p) else { return false }
            guard let unit else { return true }
            if milliliters[unit] != nil { return terms.first == unit }
            return terms.contains(unit)
        }
        if ["bottle", "can", "bag"].contains(unit),
           let standard = household.first(where: { $0.label == "1 serving" }),
           let matching = candidates.first(where: { $0.grams == standard.grams }) { return matching }
        if let unit, let exact = candidates.first(where: { $0.label.lowercased() == "1 " + unit }) { return exact }
        if let first = candidates.first { return first }
        if unit == "glass" { return measure(of: food, unit: "cup", size: size) }
        if unit == "slice" || unit == "piece" {
            let equivalent = unit == "slice" ? "piece" : "slice"
            let alternatives = household.filter { words($0).contains(equivalent) && matchesSize($0) }
            let standard = FoodSelection.defaultPortion(of: food)
            return alternatives.first { $0.grams == standard.grams } ?? alternatives.first
        }
        return nil
    }

    private static func estimate(of food: Food, measure unit: String?) -> FoodPortion? {
        switch unit {
        case "bowl", "glass": return measure(of: food, unit: "cup", size: nil)
        case "some": return portion(of: food, unit: nil)
        case "handful", "plate": return FoodSelection.defaultPortion(of: food)
        case "spoonful", "drizzle": return measure(of: food, unit: "tablespoon", size: nil)
        case "splash": return measure(of: food, unit: "fluidounce", size: nil)
        default: return nil
        }
    }

    public static func portion(of food: Food, unit: String?, counted: Bool = false, preferSmallSpread: Bool = false) -> FoodPortion {
        let household = food.portions.filter { $0 != .hundredGrams }
        if let unit, let matched = measure(of: food, unit: unit, size: nil) { return matched }
        if preferSmallSpread {
            let name = food.name.lowercased().components(separatedBy: ",")[0]
            let spread = name.range(of: #"^(butter|honey|jam|jelly|oil|olive oil|peanut butter|mayonnaise)\b"#, options: .regularExpression) != nil
            if spread, let smallest = household.filter({ $0.label.lowercased().range(of: #"\b(pat|teaspoon|tsp|tablespoon|tbsp)\b"#, options: .regularExpression) != nil }).min(by: { $0.grams < $1.grams }) { return smallest }
        }
        if counted {
            if let whole = household.first(where: { isWholePortion($0, of: food) }) { return whole }
            if let piece = household.first(where: { $0.label.lowercased() == "1 piece" }) { return piece }
            let standard = FoodSelection.defaultPortion(of: food)
            if standard.label != "1 serving" { return standard }
            let name = Set(FoodSearchText.tokens(food.name).map(FoodSearchText.stem))
            if let regular = household.first(where: {
                let words = FoodSearchText.tokens($0.label).map(FoodSearchText.stem)
                return words.count >= 2 && words[0] == "1" && ["medium", "regular"].contains(words[1])
                    && words.dropFirst(2).allSatisfy(name.contains) && $0.grams <= standard.grams
            }) { return regular }
            return standard
        }
        if let first = household.first(where: { portion in
            portion.label.lowercased().range(of: #"^1 (large|slice|pat|banana|egg|fruit|cup, cooked|small|tablespoon|tbsp|container)"#, options: .regularExpression) != nil
        }) { return first }
        return FoodSelection.defaultPortion(of: food)
    }

    private static func isWholePortion(_ portion: FoodPortion, of food: Food) -> Bool {
        let label = portion.label.lowercased().prefix { $0 != "(" && $0 != "," }
        let words = label.split(whereSeparator: \.isWhitespace)
        guard words.count == 2, let last = words.last else { return false }
        let head = FoodSearchText.stem(String(last))
        let name = Set(FoodSearchText.tokens(food.name).map(FoodSearchText.stem))
        if ["fruit", "whole", "nut", "item"].contains(head) { return true }
        return name.contains(head) && !["cup", "slice", "tablespoon", "ounce", "gram", "raw", "cooked"].contains(head)
    }

    private static func householdAmount(_ label: String) -> Double {
        let words = label.split(whereSeparator: \.isWhitespace)
        guard let first = words.first else { return 1 }
        if let value = number(String(first)) {
            if let next = words.dropFirst().first, next.contains("/"), let fraction = number(String(next)), fraction < 1 {
                return value + fraction
            }
            return value
        }
        return ["½": 0.5, "¼": 0.25, "¾": 0.75][String(first)] ?? 1
    }
}

// MARK: - S5 Describe

/// The constitution's privacy signs, as the log screens choose them.
public enum LogPrivacySign: Equatable, Sendable {
    /// Read on this phone, where an upload might be expected.
    case phone
    /// The request leaves the phone for the named place.
    case outbound(LogDestination)

    /// Describe and its estimates: Apple Intelligence stays on the phone; Cloud Scan leaves it.
    public static func describe(_ provider: PhotoAnalysisProvider) -> Self {
        provider == .cloud ? .outbound(.cloud) : .phone
    }

    /// Label reading never leaves the phone.
    public static let label: Self = .phone
}

public enum LogDestination: String, Equatable, Sendable {
    case cloud, openFoodFacts
    /// The provider's display name in `BakerStrings`.
    public var nameKey: String { self == .cloud ? "settings.cloud" : "s5.off" }
}

/// The describe screen's reading of a local draft: matched rows, vague rows that hold Add
/// until their portion is estimated or checked, and unmatched rows that need a food.
public struct DescribeDraftView: Equatable, Sendable {
    public enum Kind: Equatable, Sendable { case matched, vague, unmatched }

    public struct Row: Equatable, Identifiable, Sendable {
        public let line: LocalMealLine
        public let kind: Kind
        public var id: String { line.id }
    }

    /// What the one primary button does (Article 4: a button that can't act names what it needs).
    public enum Action: Equatable, Sendable {
        case empty
        case find(count: Int)
        case estimate(count: Int)
        case add(calories: Double)
    }

    public let rows: [Row]

    public init(draft: LocalMealDraft?) {
        rows = (draft?.lines ?? []).map { line in
            Row(line: line, kind: line.selection == nil ? .unmatched : (line.isVague ? .vague : .matched))
        }
    }

    public var matched: [Row] { rows.filter { $0.kind == .matched } }
    public var vague: [Row] { rows.filter { $0.kind == .vague } }
    public var unmatched: [Row] { rows.filter { $0.kind == .unmatched } }

    /// Foods are found first, then portions estimated, as the button reads.
    public var action: Action {
        if rows.isEmpty { return .empty }
        if !unmatched.isEmpty { return .find(count: unmatched.count) }
        if !vague.isEmpty { return .estimate(count: vague.count) }
        return .add(calories: calories)
    }

    public var isBlocked: Bool {
        switch action {
        case .add: false
        default: true
        }
    }

    /// The row a blocked button scrolls to and makes breathe.
    public var blockingRowID: String? {
        switch action {
        case .find: unmatched.first?.id
        case .estimate: vague.first?.id
        default: nil
        }
    }

    /// The meal so far: matched rows only, because a guessed portion counts once it is checked.
    public var calories: Double {
        LedgerMeal.totals(of: matched.compactMap { row in row.line.selection.map { $0.ledgerItem(id: $0.id) } }).calories
    }

    /// Where each row's words sit in what the user typed, in order, for the underlines.
    public func highlights(in text: String) -> [(range: Range<String.Index>, kind: Kind)] {
        var cursor = text.startIndex
        var out: [(range: Range<String.Index>, kind: Kind)] = []
        for row in rows {
            guard let range = text.range(of: row.line.text, options: .caseInsensitive, range: cursor..<text.endIndex) else { continue }
            out.append((range, row.kind))
            cursor = range.upperBound
        }
        return out
    }
}
