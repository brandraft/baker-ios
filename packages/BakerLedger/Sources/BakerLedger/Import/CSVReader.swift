import Foundation

/// Physical line and UTF-8 byte column, both one-based. A leading BOM is excluded.
public struct CSVReadError: LocalizedError, Equatable, Sendable {
    public let line: Int
    public let column: Int
    public let reason: String

    public var errorDescription: String? { "Line \(line), column \(column): \(reason)" }
}

struct CSVRecord {
    let line: Int
    let fields: [String]
}

/// RFC 4180 with UTF-8 text and either LF or CRLF record endings.
struct CSVReader {
    private let bytes: [UInt8]
    private var offset: Int
    private var lineStart: Int
    private var line = 1

    init(_ data: Data) throws {
        bytes = Array(data)
        offset = bytes.starts(with: [0xEF, 0xBB, 0xBF]) ? 3 : 0
        lineStart = offset
        guard String(bytes: bytes, encoding: .utf8) != nil else {
            throw Self.invalidUTF8(in: bytes.dropFirst(offset))
        }
    }

    private static func invalidUTF8(in bytes: ArraySlice<UInt8>) -> CSVReadError {
        var decoder = UTF8()
        var iterator = bytes.makeIterator()
        var line = 1
        var column = 1
        while case .scalarValue(let scalar) = decoder.decode(&iterator) {
            if scalar == "\n" {
                line += 1
                column = 1
            } else {
                column += scalar.utf8.count
            }
        }
        return CSVReadError(line: line, column: column, reason: "Invalid UTF-8.")
    }

    mutating func nextRecord() throws -> CSVRecord? {
        guard offset < bytes.count else { return nil }
        let start = line
        var fields: [String] = []
        while true {
            fields.append(try field())
            guard offset < bytes.count else { break }
            switch bytes[offset] {
            case 44: // comma
                offset += 1
            case 13, 10:
                if bytes[offset] == 13 {
                    guard offset + 1 < bytes.count, bytes[offset + 1] == 10 else {
                        throw error("Expected LF after CR.")
                    }
                    offset += 1
                }
                offset += 1
                line += 1
                lineStart = offset
                return CSVRecord(line: start, fields: fields)
            default:
                throw error("Expected a comma or record ending after the closing quote.")
            }
        }
        return CSVRecord(line: start, fields: fields)
    }

    private mutating func field() throws -> String {
        if offset < bytes.count, bytes[offset] == 34 { return try quotedField() }
        let start = offset
        while offset < bytes.count {
            let byte = bytes[offset]
            if byte == 44 || byte == 10 || byte == 13 { break }
            if byte == 34 { throw error("Unexpected quote in an unquoted field.") }
            if (byte < 32 && byte != 9) || byte == 127 { throw error("Unexpected control character.") }
            offset += 1
        }
        return start == offset ? "" : String(decoding: bytes[start..<offset], as: UTF8.self)
    }

    private mutating func quotedField() throws -> String {
        offset += 1 // opening quote
        var start = offset
        var unescaped: [UInt8] = []
        while offset < bytes.count {
            let byte = bytes[offset]
            if byte == 34 {
                let segment = bytes[start..<offset]
                offset += 1
                if offset == bytes.count || bytes[offset] != 34 {
                    if unescaped.isEmpty { return String(decoding: segment, as: UTF8.self) }
                    unescaped.append(contentsOf: segment)
                    return String(decoding: unescaped, as: UTF8.self)
                }
                unescaped.append(contentsOf: segment)
                unescaped.append(34)
                offset += 1
                start = offset
            } else {
                if byte == 10 {
                    line += 1
                    lineStart = offset + 1
                } else if (byte < 32 && byte != 13 && byte != 9) || byte == 127 {
                    throw error("Unexpected control character.")
                }
                offset += 1
            }
        }
        throw error("Unterminated quoted field.")
    }

    private func error(_ reason: String) -> CSVReadError {
        CSVReadError(line: line, column: offset - lineStart + 1, reason: reason)
    }
}
