import Foundation
import BakerLedger

/// Offline identities only selected through the existing DEBUG route gate.
public enum YouDevFixtures {
    public static let names: Set<String> = ["ProfileWeight", "CalendarGaps", "GoalClamp", "ProfileSuggested", "ProfileNoWeight", "ProfileSuggestedNoWeight", "ProfileMaths", "ProfileTrend", "ProfileDiary", "ProfileMathsWorking", "ProfileNoWeightTrend", "ProfilePace", "ProfilePaceEdit", "GoalPace"]
    /// The stored pace the `ProfilePace` and `GoalPace` fixtures carry: losing 0.75 kg a week.
    public static let storedPaceKg = -0.75

    public static func profileAnchor(_ screen: String?) -> String? {
        switch screen {
        case "ProfileTrend", "ProfileNoWeightTrend": return "profile-weight-start"
        case "ProfileDiary": return "profile-diary-start"
        case "ProfileMathsWorking": return "profile-maths-working"
        default: return nil
        }
    }
    public static func weights() -> [LedgerWeightEntry] {
        let values: [(Int, Double)] = [(0,82.4),(1,82.1),(2,81.9),(3,81.6),(5,81.2),(6,80.9),(7,80.9),(8,80.5),(10,80.2),(11,80)]
        return values.map { week, kg in
            let day = YouDates.adding((week - 11) * 7, to: "2026-10-14")!
            return LedgerWeightEntry(day: day, kg: kg, updatedAt: YouDates.date(day)!)
        }
    }
    public static func history(seed: DevRouteSeed, gaps: Bool) -> YouHistory {
        if gaps { return october }
        let all = seed.weekMealsByLogId.values.flatMap { $0 } + seed.todayMeals
        let unique = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest }).values
        // The prototype's sample day carries its own workouts, matching the calendar's dumbbells.
        #if DEBUG
        if seed.todayLog.date == SwiftUIDevFixtures.todaySampleDay {
            let training = TrainingLogic.todayFixture(at: SwiftUIDevFixtures.todaySampleDate)
            return YouHistory(meals: unique.map(ledgerMeal), workouts: training.workouts, active: training.active)
        }
        #endif
        return YouHistory(meals: unique.map(ledgerMeal))
    }
    public static func ledgerMeal(_ meal: Meal) -> LedgerMeal {
        let day = String(meal.createdAt.prefix(10))
        let date = BakerTimestamp.date(from: meal.createdAt) ?? YouDates.date(day)!
        return LedgerMeal(id: meal.id, day: day, createdAt: date, updatedAt: date, mealType: meal.mealType.rawValue, source: meal.source.rawValue, name: meal.name,
                          totals: .init(calories: meal.totals.calories, protein: meal.totals.protein, carbs: meal.totals.carbs, fat: meal.totals.fat), provenance: .init(calculator: .device))
    }
    public static var october: YouHistory {
        let meals: [Int: [Double]] = [1:[520,640,610],2:[380,720,830],5:[410,690,560,140],6:[450,600,720],7:[300,820,700],8:[410,640,520],9:[520,700,880,210],11:[410,710,690],12:[380,650,760],13:[410,600,720,120],14:[410,710]]
        let rows = meals.sorted { $0.key < $1.key }.flatMap { day, values in
            values.enumerated().map { index, kcal in
                let key = String(format: "2026-10-%02d", day); let date = YouDates.date(key)!.addingTimeInterval(Double(index + 8) * 3600)
                return LedgerMeal(id: "you-\(day)-\(index)", day: key, createdAt: date, updatedAt: date, mealType: "snack", source: "manual", name: ["Breakfast", "Lunch", "Dinner", "Snack"][index], totals: .init(calories: kcal, protein: 0, carbs: 0, fat: 0), provenance: .init(calculator: .device))
            }
        }
        let sessions: [(Int, String, Int)] = [(5,"Upper A",48),(7,"Lower A",52),(9,"Upper A",46),(12,"Lower A",50)]
        let workouts = sessions.map { day, name, minutes in
            let date = YouDates.date(String(format: "2026-10-%02d", day))!.addingTimeInterval(12 * 3600)
            return TrainingWorkout(id: "you-session-\(day)", name: name, startedAt: date, endedAt: date.addingTimeInterval(Double(minutes) * 60), updatedAt: date)
        }
        let date = YouDates.date("2026-10-14")!.addingTimeInterval(12 * 3600)
        return YouHistory(meals: rows, workouts: workouts, active: TrainingWorkout(id: "you-active", name: "Upper A", startedAt: date, updatedAt: date))
    }
}
