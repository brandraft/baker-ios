import Foundation

struct LedgerMealEncoding {
    private struct Entry {
        var meal: LedgerMeal
        var bytes: Data
    }

    private var entries = [String: Entry]()
    private var previousByteCount = 0

    var cachedMealCount: Int { entries.count }

    mutating func warm(_ meals: ArraySlice<LedgerMeal>) {
        let encoder = LedgerCoding.encoder()
        for meal in meals where entries[meal.id] == nil {
            // Cache fill is optional. A real save reports any encoding failure to its caller.
            if let bytes = try? encoder.encode(meal) {
                entries[meal.id] = Entry(meal: meal, bytes: bytes)
            }
        }
    }

    mutating func encode(_ document: LedgerDocument, replacingMealID: String? = nil) throws -> Data {
        let encoder = LedgerCoding.encoder()
        var envelope = document
        envelope.meals = []
        return try splice(encoder.encode(envelope), document: document, replacingMealID: replacingMealID)
    }

    mutating func splice(_ fields: Data, document: LedgerDocument, replacingMealID: String? = nil) throws -> Data {
        let encoder = LedgerCoding.encoder()
        // With .sortedKeys, customFoods and the tombstone keys precede meals, so the
        // top-level empty meals array always has this leading comma. Nested matches are ambiguous.
        let marker = Data(#","meals":[]"#.utf8)
        guard let match = fields.range(of: marker),
              fields.range(of: marker, in: match.upperBound..<fields.endIndex) == nil else {
            let canonical = try encoder.encode(document)
            entries.removeAll()
            previousByteCount = canonical.count
            return canonical
        }
        let insertion = match.upperBound - 1
        var data = Data(capacity: max(previousByteCount, fields.count))
        data.append(fields[..<insertion])
        var current = [String: Entry](minimumCapacity: document.meals.count)
        for (index, meal) in document.meals.enumerated() {
            let entry: Entry
            // Older files can contain duplicate IDs. Only the first occurrence owns the cache entry.
            let firstWithID = current[meal.id] == nil
            if firstWithID, meal.id != replacingMealID, let cached = entries[meal.id], cached.meal == meal {
                entry = cached
            } else {
                entry = Entry(meal: meal, bytes: try encoder.encode(meal))
            }
            if index > 0 { data.append(0x2C) }
            data.append(entry.bytes)
            if firstWithID { current[meal.id] = entry }
        }
        data.append(fields[insertion...])
        entries = current
        previousByteCount = data.count
        return data
    }
}
