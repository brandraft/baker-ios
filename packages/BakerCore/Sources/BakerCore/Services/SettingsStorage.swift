import Foundation

public protocol StringKeyValueStore: Sendable {
    func string(forKey key: String) async throws -> String?
    func set(_ value: String?, forKey key: String) async throws
    func removeValue(forKey key: String) async throws
}

public actor InMemoryStringKeyValueStore: StringKeyValueStore {
    private var values: [String: String]

    public init(values: [String: String] = [:]) {
        self.values = values
    }

    public func string(forKey key: String) async throws -> String? {
        values[key]
    }

    public func set(_ value: String?, forKey key: String) async throws {
        if let value {
            values[key] = value
        } else {
            values.removeValue(forKey: key)
        }
    }

    public func removeValue(forKey key: String) async throws {
        values.removeValue(forKey: key)
    }

    public func snapshot() -> [String: String] {
        values
    }
}
