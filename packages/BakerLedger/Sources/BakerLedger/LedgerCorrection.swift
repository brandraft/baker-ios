import Foundation
import BakerNutrition

/// Diary rounding: scale stored per-100 g values at a reviewed or corrected weight.
enum LedgerRounding {
    /// JavaScript `Math.round`: halves round toward positive infinity.
    static func jsRound(_ value: Double) -> Double {
        (value + 0.5).rounded(.down)
    }

    /// `roundTo` in `ledger.mjs`: `Math.round((value + Number.EPSILON) * factor) / factor`.
    static func roundTo(_ value: Double, digits: Int) -> Double {
        let factor = pow(10, Double(digits))
        return jsRound((value + Double.ulpOfOne) * factor) / factor
    }

    /// SQLite `round(x, n)`: halves round away from zero.
    static func sqliteRound(_ value: Double, digits: Int) -> Double {
        let factor = pow(10, Double(digits))
        return (value * factor).rounded(.toNearestOrAwayFromZero) / factor
    }
}
