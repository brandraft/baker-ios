import SwiftUI

/// Only a diary photo occupies the thumbnail position on Today.
struct NativeMealThumbnail: View {
    let meal: Meal

    var body: some View {
        Group {
            if let image = localMealPhotoImage(for: meal.photoURL) {
                Image(uiImage: image).resizable().scaledToFill()
            }
        }
        .frame(width: 36, height: 36)
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .accessibilityHidden(true)
    }
}
