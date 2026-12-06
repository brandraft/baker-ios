import Foundation

/// Reads the optional saved profile at startup; there is no app account.
public protocol StoredProfileLoading: Sendable {
    func storedProfile() async throws -> Profile?
    /// Whether Ready's Start recorded a skipped setup (D1).
    func onboardingSkipped() async throws -> Bool
}

public extension StoredProfileLoading {
    func onboardingSkipped() async throws -> Bool { false }
}

public struct EmptyProfileLoader: StoredProfileLoading {
    public init() {}
    public func storedProfile() async throws -> Profile? { nil }
}

public protocol ProfileService: Sendable {
    func fetchProfile() async throws -> Profile
    func saveProfile(_ profile: Profile) async throws -> Profile
    /// Records a skipped setup without saving a profile (D1).
    func markOnboardingSkipped() async throws
}

public extension ProfileService {
    func markOnboardingSkipped() async throws { throw OnboardingCompletionError.missingProfileService }
}

public protocol DailyLogService: Sendable {
    func fetchToday() async throws -> DailyLog
    func fetchDay(date: String) async throws -> DailyLog
    func fetchRecentLogs(days: Int) async throws -> [DailyLog]
}

public extension DailyLogService {
    func fetchDay(date: String) async throws -> DailyLog {
        let log = try await fetchToday()
        guard log.date == date else { throw URLError(.unsupportedURL) }
        return log
    }
}

public protocol MealService: Sendable {
    func fetchMeals(dailyLogId: String) async throws -> [Meal]
    func addMeal(_ meal: NewMeal) async throws -> Meal
    func updateMeal(_ meal: Meal) async throws -> Meal
    func deleteMeal(id: String) async throws
}
