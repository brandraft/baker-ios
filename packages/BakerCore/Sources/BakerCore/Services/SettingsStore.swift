import Foundation

/// Older installs may also hold `baker_language`, `baker_language_user_chosen` and
/// `baker_numeral_style` from the bilingual releases, and `baker_review_estimates_before_save`
/// from before every analysis was reviewed. They are never read.
public enum SettingsStorageKey {
    public static let trainingPlates = "baker_training_plates"
    public static let textSizePreference = "baker_text_size_preference"
    public static let fontPreference = "baker_font_preference"
    public static let theme = "baker_theme"
    public static let photoAnalysisProvider = "baker_photo_analysis_provider"
    public static let iCloudSnapshots = "baker_icloud_snapshots"
}

public protocol AppSettingsStore: Sendable {
    func load() async throws -> AppSettings
    func save(_ settings: AppSettings) async throws
}

public actor PersistentAppSettingsStore: AppSettingsStore {
    private let storage: any StringKeyValueStore

    public init(storage: any StringKeyValueStore) {
        self.storage = storage
    }

    public func load() async throws -> AppSettings {
        let textSizePreference = try await storage.string(forKey: SettingsStorageKey.textSizePreference)
        let fontPreference = try await storage.string(forKey: SettingsStorageKey.fontPreference)
        let themeRaw = try await storage.string(forKey: SettingsStorageKey.theme)
        let providerRaw = try await storage.string(forKey: SettingsStorageKey.photoAnalysisProvider)
        let iCloudRaw = try await storage.string(forKey: SettingsStorageKey.iCloudSnapshots)
        let plateRaw = try await storage.string(forKey: SettingsStorageKey.trainingPlates)
        let plates = plateRaw.flatMap { try? JSONDecoder().decode(TrainingPlateSettings.self, from: Data($0.utf8)) }
        return AppSettings(
            theme: themeRaw.flatMap(ThemePreference.init(rawValue:)) ?? .system,
            fontPreference: fontPreference.flatMap(FontPreference.init(rawValue:)) ?? .editorial,
            textSizePreference: textSizePreference.flatMap(TextSizePreference.init(rawValue:)) ?? .system,
            photoAnalysisProvider: providerRaw.flatMap(PhotoAnalysisProvider.fromStored),
            trainingPlates: plates?.valid == true ? plates! : .init(),
            iCloudSnapshots: iCloudRaw == "true"
        )
    }

    public func save(_ settings: AppSettings) async throws {
        guard settings.trainingPlates.valid else { throw TrainingError.invalidSet }
        let plates = String(decoding: try JSONEncoder().encode(settings.trainingPlates), as: UTF8.self)
        try await storage.set(plates, forKey: SettingsStorageKey.trainingPlates)
        try await storage.set(settings.textSizePreference.rawValue, forKey: SettingsStorageKey.textSizePreference)
        try await storage.set(settings.fontPreference.rawValue, forKey: SettingsStorageKey.fontPreference)
        try await storage.set(settings.theme.rawValue, forKey: SettingsStorageKey.theme)
        try await storage.set(settings.photoAnalysisProvider?.rawValue, forKey: SettingsStorageKey.photoAnalysisProvider)
        try await storage.set(settings.iCloudSnapshots ? "true" : "false", forKey: SettingsStorageKey.iCloudSnapshots)
    }
}
