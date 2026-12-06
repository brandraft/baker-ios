import Foundation

/// VoiceOver lines for the Log screens, built from the same numbers they draw.
public enum LogSpeech {
    /// The portion sheet: "Banana, raw, 126 g, 1 banana · 122 kcal. Protein 0.9 g, carbs 29 g, fat 0.4 g".
    /// The macros use `macroAmount`, the unit-less grams the sheet shows, so "g" is said once.
    public static func portion(name: String, grams: Double, detail: String, protein: Double, carbs: Double, fat: Double,
                               l10n: BakerLocalization, formatter: NutritionFormatter) -> String {
        l10n.text("log.portionLabel", values: [
            "name": name, "grams": formatter.number(grams), "detail": detail,
            "protein": formatter.macroAmount(protein), "carbs": formatter.macroAmount(carbs), "fat": formatter.macroAmount(fat),
        ])
    }
}
