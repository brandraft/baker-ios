import Foundation

final class UserDefaultsKeyValueStore: @unchecked Sendable, StringKeyValueStore {
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func string(forKey key: String) async throws -> String? {
        defaults.string(forKey: key)
    }

    func set(_ value: String?, forKey key: String) async throws {
        if let value {
            defaults.set(value, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }

    func removeValue(forKey key: String) async throws {
        defaults.removeObject(forKey: key)
    }
}
