import Foundation
import BakerNutrition

/// Upgrades stored diaries to `LedgerDocument.currentSchemaVersion` before they are decoded.
/// The on-disk ledger and imported archives both pass through here, so an older diary reads
/// the same way whichever path it arrives by. Each step rewrites the JSON object.
///
/// - v1 → v2: meals and items carried `nameAr` and `nameEn`; v2 keeps one `name`: the English
///   text when it has any non-whitespace content, otherwise the Arabic text, so no meal loses
///   its label.
/// - v2 → v3: adds empty training (routines, custom exercises, history and active session).
/// - v3 → v4: items' `ingredientId` becomes `foodId` with the value kept as-is (`seed:` IDs from
///   the retired catalog stay readable), and the document gains an empty `customFoods` list.
///   Serving and nutrient-profile fields are optional and stay absent on older items.
/// - v4 → v5: items gain an optional `perceived` record (the model's description and grams for
///   analysed meals). Nothing is rewritten; older items simply have none.
///
/// - v5 → v6: adds custom-food deletion records, initially empty.
/// - v6 → v7: infers target provenance and seeds one dated weight, using creation time when known.
/// - v7 → v8: profiles gain an optional `weeklyWeightChangeKg`, the pace chosen in onboarding or
///   Edit. Nothing is rewritten; an older profile has none, which means the goal's default pace.
///   Its calorie target and every other value stay as they were.
/// - v8 → v9: adds empty recipe and recipe-deletion collections.
///
/// Every step only fills in what is missing, so it is safe to run on a document that already
/// has the field (e.g. a pre-release food-bank diary that reached v4 without `training`).
enum LedgerMigration {
    /// Returns `data` (a ledger document) rewritten from `version` to the current schema.
    static func upgradingDocument(_ data: Data, from version: Int) throws -> Data {
        guard version < LedgerDocument.currentSchemaVersion else { return data }
        return try JSONSerialization.data(withJSONObject: upgrade(jsonObject(data), from: version))
    }

    /// Returns `data` (an export manifest) with its nested `document` rewritten from `version`.
    static func upgradingManifest(_ data: Data, from version: Int) throws -> Data {
        guard version < LedgerDocument.currentSchemaVersion else { return data }
        var manifest = try jsonObject(data)
        guard let document = manifest["document"] as? [String: Any] else { throw LedgerMigrationError.notAnObject }
        manifest["document"] = upgrade(document, from: version)
        return try JSONSerialization.data(withJSONObject: manifest)
    }

    static func upgrade(_ document: [String: Any], from version: Int) -> [String: Any] {
        var document = document
        if version < 2 { document = v1ToV2(document) }
        if document["training"] == nil {
            document["training"] = ["exercises": [], "routines": [], "workouts": [], "deletedIDs": [:]] as [String: Any]
        }
        if version < 4 { document = v3ToV4(document) }
        // v4 → v5 only adds optional fields.
        if version < 6 && document["deletedCustomFoods"] == nil { document["deletedCustomFoods"] = [String: Any]() }
        if version < 7 { document = v6ToV7(document) }
        // v7 → v8 only adds an optional profile field.
        if version < 9 {
            if document["recipes"] == nil { document["recipes"] = [Any]() }
            if document["deletedRecipes"] == nil { document["deletedRecipes"] = [String: Any]() }
        }
        document["schemaVersion"] = LedgerDocument.currentSchemaVersion
        return document
    }

    private static func v6ToV7(_ original: [String: Any]) -> [String: Any] {
        var document = original
        guard var profile = document["profile"] as? [String: Any] else { return document }
        let now = Date()
        let year = Calendar(identifier: .gregorian).component(.year, from: now)
        let terms = EnergyGoalTerms.storedProfile(
            gender: profile["gender"] as? String ?? "", birthYear: profile["birthYear"] as? Int ?? year,
            heightCm: profile["heightCm"] as? Double ?? 0, weightKg: profile["weightKg"] as? Double ?? 0,
            activity: profile["activityLevel"] as? String ?? "", goal: profile["goal"] as? String ?? "", year: year)
        if profile["calorieTargetCustomised"] == nil {
            profile["calorieTargetCustomised"] = (profile["calorieGoal"] as? Int) != terms?.target
        }
        if profile["suggestedCalorieGoal"] == nil { profile["suggestedCalorieGoal"] = terms?.target ?? profile["calorieGoal"] }
        if profile["weightEntries"] == nil {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            let created = (profile["createdAt"] as? String).flatMap { formatter.date(from: $0) ?? ISO8601DateFormatter().date(from: $0) }
            let date = created ?? now
            var calendar = Calendar(identifier: .gregorian); calendar.timeZone = .current
            let day = DateFormatter(); day.calendar = calendar; day.locale = Locale(identifier: "en_US_POSIX"); day.timeZone = calendar.timeZone; day.dateFormat = "yyyy-MM-dd"
            // An old backup's inferred current-day seed must not outrank a real,
            // newer logged weight on that day. Its observation is no newer than
            // the profile it came from, even when its original day is unknown.
            let updated = created.map(formatter.string(from:)) ?? (profile["updatedAt"] as? String) ?? formatter.string(from: now)
            profile["weightEntries"] = [["day": day.string(from: date), "kg": profile["weightKg"] ?? 0, "updatedAt": updated]]
        }
        document["profile"] = profile
        return document
    }

    private static func v1ToV2(_ document: [String: Any]) -> [String: Any] {
        func singleName(_ record: [String: Any]) -> [String: Any] {
            var record = record
            let english = record.removeValue(forKey: "nameEn") as? String ?? ""
            let arabic = record.removeValue(forKey: "nameAr") as? String ?? ""
            record["name"] = english.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? arabic : english
            return record
        }
        var document = document
        if let meals = document["meals"] as? [[String: Any]] {
            document["meals"] = meals.map { meal in
                var meal = singleName(meal)
                if let items = meal["items"] as? [[String: Any]] { meal["items"] = items.map(singleName) }
                return meal
            }
        }
        return document
    }

    private static func v3ToV4(_ document: [String: Any]) -> [String: Any] {
        var document = document
        if let meals = document["meals"] as? [[String: Any]] {
            document["meals"] = meals.map { meal in
                var meal = meal
                if let items = meal["items"] as? [[String: Any]] {
                    meal["items"] = items.map { item in
                        var item = item
                        if let ingredientId = item.removeValue(forKey: "ingredientId") { item["foodId"] = ingredientId }
                        return item
                    }
                }
                return meal
            }
        }
        if document["customFoods"] == nil { document["customFoods"] = [Any]() }
        return document
    }

    private static func jsonObject(_ data: Data) throws -> [String: Any] {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw LedgerMigrationError.notAnObject
        }
        return object
    }
}

enum LedgerMigrationError: Error {
    case notAnObject
}

extension LedgerDocument {
    /// Decodes a stored document of any supported schema version into the current shape.
    /// Callers reject newer versions first; this never sees one.
    static func migrated(from data: Data, version: Int) throws -> LedgerDocument {
        try LedgerCoding.decoder().decode(LedgerDocument.self, from: LedgerMigration.upgradingDocument(data, from: version))
    }
}
