import Foundation
import BakerNutrition

/// Persists an optional camera-measured `SceneScale` sidecar next to a captured meal photo
/// in the temporary captures cache so it travels cleanly into analysis without changing routes.
enum CapturedPhotoScaleStore {
    static func sidecarURL(for imageURL: URL) -> URL {
        imageURL.deletingPathExtension().appendingPathExtension("scale.json")
    }

    static func save(_ scale: SceneScale, for imageURL: URL) {
        guard scale.isValid, let data = try? JSONEncoder().encode(scale) else { return }
        try? data.write(to: sidecarURL(for: imageURL), options: .atomic)
    }

    static func load(for imageURL: URL) -> SceneScale? {
        guard let data = try? Data(contentsOf: sidecarURL(for: imageURL)),
              let scale = try? JSONDecoder().decode(SceneScale.self, from: data),
              scale.isValid else {
            return nil
        }
        return scale
    }
}
