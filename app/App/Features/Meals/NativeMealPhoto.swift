import SwiftUI

/// Resolve local captures and bundled fixtures without a network request.
func localMealPhotoImage(for url: URL?) -> UIImage? {
    guard let url else { return nil }
    if url.isFileURL { return UIImage(contentsOfFile: url.path) }
    if url.scheme == "asset", let name = url.host { return UIImage(named: name) }
    return nil
}

extension View {
    @ViewBuilder
    func mealZoomSource(id: String, namespace: Namespace.ID) -> some View {
        if #available(iOS 18, *) { matchedTransitionSource(id: id, in: namespace) } else { self }
    }

    @ViewBuilder
    func mealZoomDestination(id: String, namespace: Namespace.ID) -> some View {
        modifier(MealPhotoZoom(id: id, namespace: namespace))
    }
}

private struct MealPhotoZoom: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let id: String
    let namespace: Namespace.ID

    func body(content: Content) -> some View {
        if #available(iOS 18, *), !reduceMotion {
            content.navigationTransition(.zoom(sourceID: id, in: namespace))
        } else { content }
    }
}

extension View {
    @ViewBuilder
    func mealPhotoStatusBar(overPhoto: Bool) -> some View {
        if #available(iOS 27, *) {
            toolbarColorScheme(overPhoto ? .dark : nil, for: .statusBar)
        } else {
            self
        }
    }
}

struct MealPhotoStatusPreference: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) {
        value = value || nextValue()
    }
}
