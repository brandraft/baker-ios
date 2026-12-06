import Foundation

/// JSON coding shared by the on-disk ledger and exports. Dates are ISO-8601 with milliseconds;
/// the store truncates timestamps to milliseconds so they round-trip exactly.
enum LedgerCoding {
    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        // One formatter per coding operation, rather than one per timestamp
        // in the entire diary. Keep it local so concurrent operations do not
        // share mutable Foundation formatters.
        let formatter = timestampFormatter()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(formatter.string(from: date))
        }
        return encoder
    }

    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        let formatter = timestampFormatter()
        let fallback = ISO8601DateFormatter()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let raw = try container.decode(String.self)
            if let date = formatter.date(from: raw) ?? fallback.date(from: raw) { return date }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid timestamp \(raw)")
        }
        return decoder
    }

    static func truncatedToMilliseconds(_ date: Date) -> Date {
        Date(timeIntervalSince1970: (date.timeIntervalSince1970 * 1000).rounded(.down) / 1000)
    }

    private static func timestampFormatter() -> ISO8601DateFormatter {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }
}

/// Reads only the schema version, so a newer document is recognized before decoding fails on it.
struct SchemaProbe: Decodable {
    struct Document: Decodable {
        var schemaVersion: Int?
    }

    var schemaVersion: Int?
    var formatVersion: Int?
    var format: String?
    /// An export's nested diary, checked before the full decode.
    var document: Document?
}
