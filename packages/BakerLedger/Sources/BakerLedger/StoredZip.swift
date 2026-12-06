import Foundation
import BakerNutrition

public enum StoredZipError: Error, Equatable, Sendable {
    case notAZip
    case unsupportedEntry(String)
    case corruptEntry(String)
    case tooLarge
}

/// Uncompressed ("stored") ZIP: exports open in any unzip tool without a compression dependency.
/// Photos are already JPEG/PNG, so compression would save little.
enum StoredZip {
    struct Entry {
        var name: String
        var data: Data
    }

    /// Streams entries to `url` so large photo libraries are not held in memory together.
    static func write(to url: URL, entries: some Sequence<() throws -> Entry>) throws {
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }

        var central = Data()
        var offset: UInt64 = 0
        var count = 0
        for makeEntry in entries {
            let entry = try makeEntry()
            let name = Data(entry.name.utf8)
            guard entry.data.count < 0xFFFF_FFFF, offset < 0xFFFF_FFFF, name.count <= 0xFFFF, count < 0xFFFF else {
                throw StoredZipError.tooLarge
            }
            let crc = BakerDigest.crc32(entry.data)
            var local = Data()
            local.append(le32: 0x0403_4b50)
            local.append(le16: 20)
            local.append(le16: 0x0800) // UTF-8 names
            local.append(le16: 0) // stored
            local.append(le16: 0)
            local.append(le16: 0x21) // 1980-01-01: timestamps live in the JSON, not the container
            local.append(le32: crc)
            local.append(le32: UInt32(entry.data.count))
            local.append(le32: UInt32(entry.data.count))
            local.append(le16: UInt16(name.count))
            local.append(le16: 0)
            local.append(name)
            try handle.write(contentsOf: local)
            try handle.write(contentsOf: entry.data)

            central.append(le32: 0x0201_4b50)
            central.append(le16: 20)
            central.append(le16: 20)
            central.append(le16: 0x0800)
            central.append(le16: 0)
            central.append(le16: 0)
            central.append(le16: 0x21)
            central.append(le32: crc)
            central.append(le32: UInt32(entry.data.count))
            central.append(le32: UInt32(entry.data.count))
            central.append(le16: UInt16(name.count))
            central.append(Data(count: 8)) // extra, comment, disk, internal attributes
            central.append(le32: 0)
            central.append(le32: UInt32(offset))
            central.append(name)

            offset += UInt64(local.count + entry.data.count)
            count += 1
        }
        guard offset + UInt64(central.count) < 0xFFFF_FFFF else { throw StoredZipError.tooLarge }
        var end = Data()
        end.append(le32: 0x0605_4b50)
        end.append(Data(count: 4))
        end.append(le16: UInt16(count))
        end.append(le16: UInt16(count))
        end.append(le32: UInt32(central.count))
        end.append(le32: UInt32(offset))
        end.append(le16: 0)
        try handle.write(contentsOf: central)
        try handle.write(contentsOf: end)
    }

    /// Lists stored entries by name with lazily read, CRC-checked contents.
    static func read(_ input: Data) throws -> [String: () throws -> Data] {
        let archive = input.startIndex == 0 ? input : Data(input)
        guard archive.count >= 22 else { throw StoredZipError.notAZip }
        let searchStart = max(0, archive.count - 22 - 0xFFFF)
        guard let endOffset = stride(from: archive.count - 22, through: searchStart, by: -1)
            .first(where: { archive.le32(at: $0) == 0x0605_4b50 }) else { throw StoredZipError.notAZip }

        let count = Int(archive.le16(at: endOffset + 10))
        let centralSize = Int(archive.le32(at: endOffset + 12))
        var cursor = Int(archive.le32(at: endOffset + 16))
        guard cursor + centralSize <= endOffset else { throw StoredZipError.notAZip }

        var entries: [String: () throws -> Data] = [:]
        for _ in 0..<count {
            guard cursor + 46 <= endOffset, archive.le32(at: cursor) == 0x0201_4b50 else { throw StoredZipError.notAZip }
            let flags = archive.le16(at: cursor + 8)
            let method = archive.le16(at: cursor + 10)
            let crc = archive.le32(at: cursor + 16)
            let compressedSize = Int(archive.le32(at: cursor + 20))
            let size = Int(archive.le32(at: cursor + 24))
            let nameLength = Int(archive.le16(at: cursor + 28))
            let extraLength = Int(archive.le16(at: cursor + 30))
            let commentLength = Int(archive.le16(at: cursor + 32))
            let localOffset = Int(archive.le32(at: cursor + 42))
            guard cursor + 46 + nameLength <= endOffset,
                  let name = String(data: archive.subdata(in: cursor + 46..<cursor + 46 + nameLength), encoding: .utf8) else {
                throw StoredZipError.notAZip
            }
            cursor += 46 + nameLength + extraLength + commentLength
            if name.hasSuffix("/") { continue }
            guard method == 0, flags & 0x1 == 0, compressedSize == size else { throw StoredZipError.unsupportedEntry(name) }
            guard entries[name] == nil else { throw StoredZipError.corruptEntry(name) }

            entries[name] = {
                guard localOffset + 30 <= archive.count, archive.le32(at: localOffset) == 0x0403_4b50 else {
                    throw StoredZipError.corruptEntry(name)
                }
                let start = localOffset + 30 + Int(archive.le16(at: localOffset + 26)) + Int(archive.le16(at: localOffset + 28))
                guard start + size <= archive.count else { throw StoredZipError.corruptEntry(name) }
                let data = archive.subdata(in: start..<start + size)
                guard BakerDigest.crc32(data) == crc else { throw StoredZipError.corruptEntry(name) }
                return data
            }
        }
        return entries
    }
}

/// Offsets are absolute; callers pass zero-based `Data`.
private extension Data {
    mutating func append(le16 value: UInt16) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }

    mutating func append(le32 value: UInt32) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }

    func le16(at offset: Int) -> UInt16 {
        UInt16(self[offset]) | UInt16(self[offset + 1]) << 8
    }

    func le32(at offset: Int) -> UInt32 {
        UInt32(self[offset]) | UInt32(self[offset + 1]) << 8 | UInt32(self[offset + 2]) << 16 | UInt32(self[offset + 3]) << 24
    }
}
