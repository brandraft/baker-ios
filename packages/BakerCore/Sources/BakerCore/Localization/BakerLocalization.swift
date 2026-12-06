import Foundation

public enum BakerL10nKey: String, CaseIterable, Sendable {
    case commonSave = "common.save"
    case commonCancel = "common.cancel"
    case commonLoading = "common.loading"
    case commonRetry = "common.retry"
    case commonGram = "common.gram"
    case appName = "app.name"
    case onboardingSetupEyebrow = "onboarding.setupEyebrow"
    case onboardingNext = "onboarding.next"
    case dashboardCalories = "dashboard.calories"
    case dashboardProtein = "dashboard.protein"
    case dashboardCarbs = "dashboard.carbs"
    case dashboardFat = "dashboard.fat"
    case dashboardEmptyTitle = "dashboard.emptyTitle"
    case dashboardEmptyCopy = "dashboard.emptyCopy"
    case dashboardCaloriesRemaining = "dashboard.caloriesRemaining"
    case dashboardConsumedToday = "dashboard.consumedToday"
    case mealsDishName = "meals.dishName"
    case mealsManualEntry = "meals.manualEntry"
    case mealsSaveFailed = "meals.saveFailed"
    case scanCameraPermission = "scan.cameraPermission"
    case scanCameraSubtitle = "scan.cameraSubtitle"
    case scanEnterManually = "scan.enterManually"
    case historyTitle = "history.title"
    case profileSettings = "profile.settings"
    case settingsSubtitle = "settings.subtitle"
    case settingsDarkMode = "settings.darkMode"
    case settingsDisplayMode = "settings.displayMode"
    case settingsLight = "settings.light"
    case settingsDark = "settings.dark"
    case settingsSystem = "settings.system"
    case onboardingMaintain = "onboarding.maintain"
    case onboardingMaintainDesc = "onboarding.maintainDesc"
    case calendarSat = "calendar.sat"
    case calendarSun = "calendar.sun"
}

/// Looks up copy in the keyed English string table (`BakerStrings.swift`) and fills
/// `{{placeholder}}` values.
public struct BakerLocalization: Sendable {
    public static let shared = BakerLocalization()
    public init() {}

    public func text(_ key: BakerL10nKey, values: [String: CustomStringConvertible] = [:]) -> String {
        text(key.rawValue, values: values)
    }

    public func text(_ rawKey: String, values: [String: CustomStringConvertible] = [:]) -> String {
        let template = Self.strings[rawKey] ?? rawKey
        return values.reduce(template) { current, item in
            current.replacingOccurrences(of: "{{\(item.key)}}", with: String(describing: item.value))
        }
    }
}
