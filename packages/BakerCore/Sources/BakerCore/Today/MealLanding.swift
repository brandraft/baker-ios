import CoreGraphics
import Foundation

/// Whether the search field takes focus again after a sheet it handed off to closes (P7).
/// A finished hand-off (a food joined the meal, a meal was weighed or saved) leaves the keyboard
/// down so the results and the meal's bar stay in view; a cancelled one gives the field back to
/// a user who was typing. The field never takes focus that it didn't have.
public enum LogFocusPolicy {
    public enum HandOff: Sendable { case finished, cancelled }

    public static func refocusSearch(after handOff: HandOff, wasTyping: Bool) -> Bool {
        handOff == .cancelled && wasTyping
    }
}

/// What a meal shows where Today and the Log hub draw its picture: its photo, its plate, or the
/// typed mark for a Quick add (the prototype's "Typed" source, `camera.js` SRC.typed). Keyed on
/// where the meal came from, so a food-bank meal with no macros (water, black coffee) keeps its plate.
public enum MealThumbnailKind: Equatable, Sendable {
    case photo, plate, typed

    /// The portion line a Quick add saves: the only manual meal with no food behind it.
    public static let quickAddPortion = "Manually logged portion"

    public static func of(hasPhoto: Bool, source: MealSource, portionDescription: String) -> MealThumbnailKind {
        if hasPhoto { return .photo }
        return source == .manual && portionDescription == quickAddPortion ? .typed : .plate
    }

    public static func of(_ meal: Meal) -> MealThumbnailKind {
        of(hasPhoto: meal.photoURL != nil, source: meal.source, portionDescription: meal.portionDescription)
    }
}
