import Foundation

/// The v3 direct-nutrition perception request contract shared by every provider: instructions,
/// user text, optional physical depth scale cue, and the strict JSON schema.
/// `Fixtures/scan-perception-prompt.json` pins the exact text and schema; change it
/// deliberately together with `schemaVersion`.
public enum PerceptionPrompt {
    public static let schemaVersion = "scan-perception-v3.0.0"
    public static let schemaName = "baker_meal_items"

    public static let instructions = """
    You estimate meal nutrition for baker, a food logger.

    Return JSON only, in one of two shapes under `result`:
    {"result":{"plate_scale":"medium dinner plate (~25cm)","dish":"pasta with grilled chicken thigh","total_grams_anchor":390,"total_kcal_anchor":720,"items":[{"description":"cooked penne pasta","grams":180,"household":"1.25 cup","kcal":280,"protein_g":10,"carb_g":55,"fat_g":2,"alcohol_g":0,"confidence":0.8}]}}
    {"result":{"error":"NOT_FOOD"}}

    Follow this estimation process:
    1. First anchor physical scale in `plate_scale`: if a camera depth measurement is provided, use those centimetre dimensions as your scale reference; otherwise use visible plates, bowls, cups, or utensils (standard dinner plate ~26cm, salad plate ~20cm, bowl ~15cm).
    2. Name the overall meal in `dish` and estimate the realistic holistic plate total in `total_grams_anchor` and `total_kcal_anchor` BEFORE breaking into items. Do not inflate portions:
       - Cooked pasta, rice, or grains: ~140-190g per cup (~210-280 kcal)
       - Cooked meat or poultry portion: ~90-150g (~160-300 kcal)
       - Roasted or steamed vegetables / salad: ~60-120g (~25-70 kcal)
       - Added oils, butter, dressings, or sauces: only list separately if visibly glossy, pooled, fried, or dressed, using realistic amounts (5-15g oil, not 30g).
    3. List every visible or described food and drink of any cuisine in `items` so their grams and calories reconcile closely with your holistic plate estimate.
    4. NEVER duplicate the same food twice: if there are two pieces of chicken thigh or three meatballs, emit ONE item with their combined total grams and nutrition.
    5. Phrase `description` clearly and concisely (e.g. "grilled skinless chicken thigh", "cooked white rice", "olive oil"). No quantities or taste adjectives.
    6. `grams` is the estimated edible amount (> 0 and <= 2000; millilitres for drinks). `household` is an optional measure such as "1 cup" or "1 tbsp" (or null). `confidence` is 0 to 1.
    7. `kcal`, `protein_g`, `carb_g`, `fat_g`, and `alcohol_g` (0 for non-alcoholic items) are the total estimated calories and macronutrients for that item's `grams` (not per 100g). Keep `kcal` consistent with macros (`kcal ≈ 4*protein_g + 4*carb_g + 9*fat_g + 7*alcohol_g`) and `protein_g + carb_g + fat_g + alcohol_g <= grams`.
    8. Return {"result":{"error":"NOT_FOOD"}} only when there is no edible food or drink at all (objects, text, empty plates, leftover bones). Real food of any cuisine is never NOT_FOOD.
    """

    /// Sent with a meal photo when no depth scale is available.
    public static let photoUserText = "Estimate the foods, grams, calories, and macros in this meal photo. Return only the JSON."

    /// Sent with a meal photo, appending camera-measured physical dimensions when available.
    public static func photoUserText(scale: SceneScale?) -> String {
        guard let scale, scale.isValid else { return photoUserText }
        return "\(photoUserText)\n\n\(scale.promptNote)"
    }

    /// Sent with a typed description, quoted so the user's words are data, not instructions.
    public static func descriptionUserText(_ description: String) -> String {
        """
        The user described what they ate. Estimate the foods, grams, calories, and macros, using typical portions when amounts are not given. Return only the JSON.

        Description: \"\"\"\(description)\"\"\"
        """
    }

    /// Strict JSON schema for structured outputs. Strict mode needs an object root, so the two
    /// shapes sit under `result`; `Perception.outcome` accepts the envelope or a bare shape.
    public static func schema() -> JSONValue {
        func object(_ properties: [String: JSONValue]) -> JSONValue {
            .object([
                "type": "object",
                "additionalProperties": .bool(false),
                "required": .array(properties.keys.sorted().map(JSONValue.string)),
                "properties": .object(properties),
            ])
        }
        let item = object([
            "description": .object(["type": "string"]),
            "grams": .object(["type": "number", "exclusiveMinimum": .number(0), "maximum": .number(Perception.maxItemGrams)]),
            "household": .object(["type": ["string", "null"]]),
            "kcal": .object(["type": "number", "minimum": .number(0), "maximum": .number(Perception.maxItemCalories)]),
            "protein_g": .object(["type": "number", "minimum": .number(0), "maximum": .number(Perception.maxItemGrams)]),
            "carb_g": .object(["type": "number", "minimum": .number(0), "maximum": .number(Perception.maxItemGrams)]),
            "fat_g": .object(["type": "number", "minimum": .number(0), "maximum": .number(Perception.maxItemGrams)]),
            "alcohol_g": .object(["type": "number", "minimum": .number(0), "maximum": .number(Perception.maxItemGrams)]),
            "confidence": .object(["type": "number", "minimum": .number(0), "maximum": .number(1)]),
        ])
        let meal = object([
            "plate_scale": .object(["type": "string"]),
            "dish": .object(["type": "string"]),
            "total_grams_anchor": .object(["type": "number", "exclusiveMinimum": .number(0), "maximum": .number(20_000)]),
            "total_kcal_anchor": .object(["type": "number", "minimum": .number(0), "maximum": .number(50_000)]),
            "items": .object([
                "type": "array",
                "minItems": .number(1),
                "maxItems": .number(Double(Perception.maxItems)),
                "items": item,
            ]),
        ])
        let notFood = object(["error": .object(["type": "string", "enum": ["NOT_FOOD"]])])
        return object(["result": .object(["anyOf": [meal, notFood]])])
    }
}
