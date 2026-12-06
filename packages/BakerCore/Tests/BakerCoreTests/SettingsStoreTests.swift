import XCTest
@testable import BakerCore

final class SettingsStoreTests: XCTestCase {
    func testLoadsDefaultsWhenStorageIsEmpty() async throws {
        let store = makeStore(storage: InMemoryStringKeyValueStore())

        let settings = try await store.load()

        XCTAssertEqual(settings.theme, .system)
        XCTAssertEqual(settings.fontPreference, .editorial)
        XCTAssertEqual(settings.textSizePreference, .system)
    }

    func testLoadsPersistedSettingsUsingSettingsKeys() async throws {
        let storage = InMemoryStringKeyValueStore(values: [
            SettingsStorageKey.theme: "dark",
            SettingsStorageKey.iCloudSnapshots: "true",
        ])
        let store = makeStore(storage: storage)

        let settings = try await store.load()

        XCTAssertEqual(settings.theme, .dark)
        XCTAssertTrue(settings.iCloudSnapshots)
    }

    func testInvalidPersistedValuesFallBackSafely() async throws {
        let storage = InMemoryStringKeyValueStore(values: [
            SettingsStorageKey.theme: "sepia",
            SettingsStorageKey.fontPreference: "invalid",
            SettingsStorageKey.textSizePreference: "invalid",
            SettingsStorageKey.iCloudSnapshots: "maybe",
        ])
        let store = makeStore(storage: storage)

        let settings = try await store.load()

        XCTAssertEqual(settings, AppSettings(theme: .system))
    }

    func testSavesAndReloadsSettingsIncludingICloudSnapshots() async throws {
        let storage = InMemoryStringKeyValueStore()
        let store = makeStore(storage: storage)

        let expected = AppSettings(theme: .light, fontPreference: .rounded, textSizePreference: .large, photoAnalysisProvider: .cloud, iCloudSnapshots: true)
        XCTAssertEqual(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(expected)), expected)
        try await store.save(expected)

        let reloaded = try await makeStore(storage: storage).load()
        XCTAssertEqual(reloaded, expected)
    }

    func testLegacyChatGPTProviderMigratesToCloudInSettingsStore() async throws {
        let storage = InMemoryStringKeyValueStore(values: [
            SettingsStorageKey.photoAnalysisProvider: "chatgpt",
        ])
        let settings = try await makeStore(storage: storage).load()
        XCTAssertEqual(settings.photoAnalysisProvider, .cloud)
    }

    @MainActor
    func testEnvironmentLoadsPersistedSettings() async throws {
        let store = makeStore(storage: InMemoryStringKeyValueStore(values: [
            SettingsStorageKey.theme: "dark",
            SettingsStorageKey.iCloudSnapshots: "true",
        ]))
        let environment = BakerAppEnvironment()

        try await environment.loadPersistedSettings(from: store)

        XCTAssertEqual(environment.settings, AppSettings(
            theme: .dark,
            iCloudSnapshots: true
        ))
    }

    /// Bilingual releases stored a language and numeral style. They are ignored on load
    /// and never written again.
    func testStaleLanguageAndNumeralKeysAreIgnored() async throws {
        let storage = InMemoryStringKeyValueStore(values: [
            "baker_language": "ar",
            "baker_language_user_chosen": "1",
            "baker_numeral_style": "arabic-hindi",
            SettingsStorageKey.theme: "dark",
        ])
        let store = makeStore(storage: storage)

        let settings = try await store.load()
        XCTAssertEqual(settings, AppSettings(theme: .dark))

        try await store.save(settings)
        let snapshot = await storage.snapshot()
        XCTAssertEqual(snapshot["baker_language"], "ar", "stale values are left alone, not rewritten")
        XCTAssertEqual(
            Set(snapshot.keys).subtracting(["baker_language", "baker_language_user_chosen", "baker_numeral_style"]),
            [SettingsStorageKey.theme, SettingsStorageKey.fontPreference, SettingsStorageKey.textSizePreference, SettingsStorageKey.trainingPlates, SettingsStorageKey.iCloudSnapshots]
        )
    }

    /// Backups carry settings as JSON; older ones also hold `language` and `numeralStyle`.
    func testBackupSettingsJSONIgnoresAndNoLongerWritesLanguageKeys() throws {
        let old = Data(#"{"language":"ar","theme":"dark","numeralStyle":"arabic-hindi","plainTheme":true,"textureEnabled":true}"#.utf8)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: old)
        XCTAssertEqual(decoded.fontPreference, .editorial)
        XCTAssertEqual(decoded.textSizePreference, .system)
        XCTAssertEqual(decoded, AppSettings(theme: .dark))
        let encoded = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(decoded)) as? [String: Any])
        XCTAssertNil(encoded["language"])
        XCTAssertNil(encoded["numeralStyle"])
    }

    private func makeStore(storage: InMemoryStringKeyValueStore) -> PersistentAppSettingsStore {
        PersistentAppSettingsStore(storage: storage)
    }
}
