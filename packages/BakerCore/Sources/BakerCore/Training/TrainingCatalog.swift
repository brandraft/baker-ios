import BakerLedger
import Foundation

public enum TrainingCatalog {
    public static func filtered(_ exercises: [TrainingExercise], query: String, category: String, equipment: String) -> [TrainingExercise] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return exercises.filter { exercise in
            (category.isEmpty || exercise.category == category)
                && (equipment.isEmpty || exercise.equipment == equipment || (equipment == "Barbell" && exercise.equipment == "EZ bar"))
                && (term.isEmpty || exercise.name.localizedCaseInsensitiveContains(term)
                    || exercise.category.localizedCaseInsensitiveContains(term))
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    public static let exercises: [TrainingExercise] = [
        TrainingExercise(
            id: "barbell-bench-press", name: "Barbell bench press", category: "Chest", equipment: "Barbell",
            mode: .weighted, updatedAt: .distantPast),
        TrainingExercise(
            id: "incline-dumbbell-press", name: "Incline dumbbell press", category: "Chest", equipment: "Dumbbell",
            mode: .weighted, updatedAt: .distantPast),
        TrainingExercise(
            id: "machine-chest-press", name: "Machine chest press", category: "Chest", equipment: "Machine",
            mode: .weighted, updatedAt: .distantPast),
        TrainingExercise(
            id: "cable-chest-fly", name: "Cable chest fly", category: "Chest", equipment: "Cable", mode: .weighted,
            updatedAt: .distantPast),
        TrainingExercise(
            id: "push-up", name: "Push-up", category: "Chest", equipment: "Bodyweight", mode: .bodyweight,
            updatedAt: .distantPast),
        TrainingExercise(
            id: "dip", name: "Dip", category: "Chest", equipment: "Bodyweight", mode: .bodyweight,
            updatedAt: .distantPast),
        TrainingExercise(
            id: "dumbbell-shoulder-press", name: "Dumbbell shoulder press", category: "Shoulders",
            equipment: "Dumbbell", mode: .weighted, updatedAt: .distantPast),
        TrainingExercise(
            id: "lat-pulldown", name: "Lat pulldown", category: "Back", equipment: "Cable", mode: .weighted,
            updatedAt: .distantPast),
        TrainingExercise(
            id: "seated-cable-row", name: "Seated cable row", category: "Back", equipment: "Cable", mode: .weighted,
            updatedAt: .distantPast),
        TrainingExercise(
            id: "one-arm-dumbbell-row", name: "One-arm dumbbell row", category: "Back", equipment: "Dumbbell",
            mode: .weighted, updatedAt: .distantPast),
        TrainingExercise(
            id: "chest-supported-dumbbell-row", name: "Chest-supported dumbbell row", category: "Back",
            equipment: "Dumbbell", mode: .weighted, updatedAt: .distantPast),
        TrainingExercise(
            id: "pull-up", name: "Pull-up", category: "Back", equipment: "Bodyweight", mode: .bodyweight,
            updatedAt: .distantPast),
        TrainingExercise(
            id: "cable-face-pull", name: "Cable face pull", category: "Back", equipment: "Cable", mode: .weighted,
            updatedAt: .distantPast),
        TrainingExercise(
            id: "barbell-back-squat", name: "Barbell back squat", category: "Legs", equipment: "Barbell",
            mode: .weighted, updatedAt: .distantPast),
        TrainingExercise(
            id: "goblet-squat", name: "Goblet squat", category: "Legs", equipment: "Dumbbell", mode: .weighted,
            updatedAt: .distantPast),
        TrainingExercise(
            id: "leg-press", name: "Leg press", category: "Legs", equipment: "Machine", mode: .weighted,
            updatedAt: .distantPast),
        TrainingExercise(
            id: "conventional-deadlift", name: "Conventional deadlift", category: "Legs", equipment: "Barbell",
            mode: .weighted, updatedAt: .distantPast),
        TrainingExercise(
            id: "romanian-deadlift", name: "Romanian deadlift", category: "Legs", equipment: "Barbell", mode: .weighted,
            updatedAt: .distantPast),
        TrainingExercise(
            id: "barbell-hip-thrust", name: "Barbell hip thrust", category: "Legs", equipment: "Barbell",
            mode: .weighted, updatedAt: .distantPast),
        TrainingExercise(
            id: "bulgarian-split-squat", name: "Bulgarian split squat", category: "Legs", equipment: "Dumbbell",
            mode: .weighted, updatedAt: .distantPast),
        TrainingExercise(
            id: "walking-dumbbell-lunge", name: "Walking dumbbell lunge", category: "Legs", equipment: "Dumbbell",
            mode: .weighted, updatedAt: .distantPast),
        TrainingExercise(
            id: "leg-extension", name: "Leg extension", category: "Legs", equipment: "Machine", mode: .weighted,
            updatedAt: .distantPast),
        TrainingExercise(
            id: "seated-leg-curl", name: "Seated leg curl", category: "Legs", equipment: "Machine", mode: .weighted,
            updatedAt: .distantPast),
        TrainingExercise(
            id: "standing-calf-raise", name: "Standing calf raise", category: "Legs", equipment: "Machine",
            mode: .weighted, updatedAt: .distantPast),
        TrainingExercise(
            id: "dumbbell-lateral-raise", name: "Dumbbell lateral raise", category: "Shoulders", equipment: "Dumbbell",
            mode: .weighted, updatedAt: .distantPast),
        TrainingExercise(
            id: "dumbbell-reverse-fly", name: "Dumbbell reverse fly", category: "Shoulders", equipment: "Dumbbell",
            mode: .weighted, updatedAt: .distantPast),
        TrainingExercise(
            id: "barbell-curl", name: "Barbell curl", category: "Arms", equipment: "Barbell", mode: .weighted,
            updatedAt: .distantPast),
        TrainingExercise(
            id: "dumbbell-curl", name: "Dumbbell curl", category: "Arms", equipment: "Dumbbell", mode: .weighted,
            updatedAt: .distantPast),
        TrainingExercise(
            id: "hammer-curl", name: "Hammer curl", category: "Arms", equipment: "Dumbbell", mode: .weighted,
            updatedAt: .distantPast),
        TrainingExercise(
            id: "cable-triceps-pushdown", name: "Cable triceps pushdown", category: "Arms", equipment: "Cable",
            mode: .weighted, updatedAt: .distantPast),
        TrainingExercise(
            id: "overhead-cable-triceps-extension", name: "Overhead cable triceps extension", category: "Arms",
            equipment: "Cable", mode: .weighted, updatedAt: .distantPast),
        TrainingExercise(
            id: "plank", name: "Plank", category: "Core", equipment: "Timed / bodyweight", mode: .timed,
            updatedAt: .distantPast),
        TrainingExercise(
            id: "side-plank", name: "Side plank", category: "Core", equipment: "Timed / bodyweight", mode: .timed,
            updatedAt: .distantPast),
        TrainingExercise(
            id: "hanging-knee-raise", name: "Hanging knee raise", category: "Core", equipment: "Bodyweight",
            mode: .bodyweight, updatedAt: .distantPast),
        TrainingExercise(
            id: "cable-crunch", name: "Cable crunch", category: "Core", equipment: "Cable", mode: .weighted,
            updatedAt: .distantPast),
        TrainingExercise(
            id: "dead-bug", name: "Dead bug", category: "Core", equipment: "Bodyweight", mode: .bodyweight,
            updatedAt: .distantPast),
        TrainingExercise(
            id: "machine-shoulder-press", name: "Machine shoulder press", category: "Shoulders", equipment: "Machine",
            mode: .weighted, updatedAt: .distantPast),
        TrainingExercise(
            id: "assisted-pull-up", name: "Assisted pull-up", category: "Back", equipment: "Machine", mode: .assisted,
            updatedAt: .distantPast),
        TrainingExercise(
            id: "hack-squat", name: "Hack squat", category: "Legs", equipment: "Machine", mode: .weighted,
            updatedAt: .distantPast),
        TrainingExercise(
            id: "smith-machine-squat", name: "Smith machine squat", category: "Legs", equipment: "Machine",
            mode: .weighted, updatedAt: .distantPast),
        TrainingExercise(
            id: "incline-machine-chest-press", name: "Incline machine chest press", category: "Chest",
            equipment: "Machine",
            mode: .weighted, updatedAt: .distantPast),
        TrainingExercise(
            id: "decline-machine-chest-press", name: "Decline machine chest press", category: "Chest",
            equipment: "Machine",
            mode: .weighted, updatedAt: .distantPast),
        TrainingExercise(
            id: "pec-deck-fly", name: "Pec deck fly", category: "Chest", equipment: "Machine",
            mode: .weighted, updatedAt: .distantPast),
        TrainingExercise(
            id: "smith-machine-bench-press", name: "Smith machine bench press", category: "Chest", equipment: "Machine",
            mode: .weighted, updatedAt: .distantPast),
        TrainingExercise(
            id: "smith-machine-incline-press", name: "Smith machine incline press", category: "Chest",
            equipment: "Machine",
            mode: .weighted, updatedAt: .distantPast),
        TrainingExercise(
            id: "upper-back-machine-row", name: "Upper-back machine row", category: "Back", equipment: "Machine",
            mode: .weighted, updatedAt: .distantPast),
        TrainingExercise(
            id: "seated-machine-row", name: "Seated machine row", category: "Back", equipment: "Machine",
            mode: .weighted, updatedAt: .distantPast),
        TrainingExercise(
            id: "plate-loaded-high-row", name: "Plate-loaded high row", category: "Back", equipment: "Machine",
            mode: .weighted, updatedAt: .distantPast),
        TrainingExercise(
            id: "plate-loaded-low-row", name: "Plate-loaded low row", category: "Back", equipment: "Machine",
            mode: .weighted, updatedAt: .distantPast),
        TrainingExercise(
            id: "machine-lat-pulldown", name: "Machine lat pulldown", category: "Back", equipment: "Machine",
            mode: .weighted, updatedAt: .distantPast),
        TrainingExercise(
            id: "machine-pullover", name: "Machine pullover", category: "Back", equipment: "Machine",
            mode: .weighted, updatedAt: .distantPast),
        TrainingExercise(
            id: "back-extension-machine", name: "Back extension machine", category: "Back", equipment: "Machine",
            mode: .weighted, updatedAt: .distantPast),
        TrainingExercise(
            id: "reverse-pec-deck", name: "Reverse pec deck", category: "Shoulders", equipment: "Machine",
            mode: .weighted, updatedAt: .distantPast),
        TrainingExercise(
            id: "machine-lateral-raise", name: "Machine lateral raise", category: "Shoulders", equipment: "Machine",
            mode: .weighted, updatedAt: .distantPast),
        TrainingExercise(
            id: "smith-machine-shoulder-press", name: "Smith machine shoulder press", category: "Shoulders",
            equipment: "Machine",
            mode: .weighted, updatedAt: .distantPast),
        TrainingExercise(
            id: "machine-preacher-curl", name: "Machine preacher curl", category: "Arms", equipment: "Machine",
            mode: .weighted, updatedAt: .distantPast),
        TrainingExercise(
            id: "machine-triceps-extension", name: "Machine triceps extension", category: "Arms", equipment: "Machine",
            mode: .weighted, updatedAt: .distantPast),
        TrainingExercise(
            id: "seated-dip-machine", name: "Seated dip machine", category: "Arms", equipment: "Machine",
            mode: .weighted, updatedAt: .distantPast),
        TrainingExercise(
            id: "assisted-dip", name: "Assisted dip", category: "Arms", equipment: "Machine",
            mode: .assisted, updatedAt: .distantPast),
        TrainingExercise(
            id: "lying-leg-curl", name: "Lying leg curl", category: "Legs", equipment: "Machine",
            mode: .weighted, updatedAt: .distantPast),
        TrainingExercise(
            id: "kneeling-leg-curl", name: "Kneeling leg curl", category: "Legs", equipment: "Machine",
            mode: .weighted, updatedAt: .distantPast),
        TrainingExercise(
            id: "hip-abduction-machine", name: "Hip abduction machine", category: "Legs", equipment: "Machine",
            mode: .weighted, updatedAt: .distantPast),
        TrainingExercise(
            id: "hip-adduction-machine", name: "Hip adduction machine", category: "Legs", equipment: "Machine",
            mode: .weighted, updatedAt: .distantPast),
        TrainingExercise(
            id: "seated-calf-raise", name: "Seated calf raise", category: "Legs", equipment: "Machine",
            mode: .weighted, updatedAt: .distantPast),
        TrainingExercise(
            id: "glute-drive-machine", name: "Glute drive machine", category: "Legs", equipment: "Machine",
            mode: .weighted, updatedAt: .distantPast),
        TrainingExercise(
            id: "glute-kickback-machine", name: "Glute kickback machine", category: "Legs", equipment: "Machine",
            mode: .weighted, updatedAt: .distantPast),
        TrainingExercise(
            id: "belt-squat", name: "Belt squat", category: "Legs", equipment: "Machine",
            mode: .weighted, updatedAt: .distantPast),
        TrainingExercise(
            id: "horizontal-leg-press", name: "Horizontal leg press", category: "Legs", equipment: "Machine",
            mode: .weighted, updatedAt: .distantPast),
        TrainingExercise(
            id: "abdominal-crunch-machine", name: "Abdominal crunch machine", category: "Core", equipment: "Machine",
            mode: .weighted, updatedAt: .distantPast),
        TrainingExercise(
            id: "rotary-torso-machine", name: "Rotary torso machine", category: "Core", equipment: "Machine",
            mode: .weighted, updatedAt: .distantPast),
        TrainingExercise(
            id: "cable-lateral-raise", name: "Cable lateral raise", category: "Shoulders", equipment: "Cable",
            mode: .weighted, updatedAt: .distantPast),
        TrainingExercise(
            id: "cable-biceps-curl", name: "Cable biceps curl", category: "Arms", equipment: "Cable",
            mode: .weighted, updatedAt: .distantPast),
        TrainingExercise(
            id: "straight-arm-cable-pulldown", name: "Straight-arm cable pulldown", category: "Back",
            equipment: "Cable",
            mode: .weighted, updatedAt: .distantPast),
        TrainingExercise(
            id: "single-arm-cable-row", name: "Single-arm cable row", category: "Back", equipment: "Cable",
            mode: .weighted, updatedAt: .distantPast),
        TrainingExercise(
            id: "cable-glute-kickback", name: "Cable glute kickback", category: "Legs", equipment: "Cable",
            mode: .weighted, updatedAt: .distantPast),
        TrainingExercise(
            id: "barbell-bent-over-row", name: "Barbell bent-over row", category: "Back", equipment: "Barbell",
            mode: .weighted, updatedAt: .distantPast),
        TrainingExercise(
            id: "incline-dumbbell-curl", name: "Incline dumbbell curl", category: "Arms", equipment: "Dumbbell",
            mode: .weighted, updatedAt: .distantPast),
        TrainingExercise(
            id: "ez-bar-preacher-curl", name: "EZ-bar preacher curl", category: "Arms", equipment: "EZ bar",
            mode: .weighted, updatedAt: .distantPast),
        TrainingExercise(
            id: "dumbbell-romanian-deadlift", name: "Dumbbell Romanian deadlift", category: "Legs",
            equipment: "Dumbbell",
            mode: .weighted, updatedAt: .distantPast),
        TrainingExercise(
            id: "ab-wheel-rollout", name: "Ab wheel rollout", category: "Core", equipment: "Bodyweight",
            mode: .bodyweight, updatedAt: .distantPast),
    ]
    public static func exercise(_ id: String) -> TrainingExercise? { exercises.first { $0.id == id } }
}
