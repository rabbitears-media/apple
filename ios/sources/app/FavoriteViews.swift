import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// A detail screen's star: filled and amber while the title is a favorite.
struct FavoriteButton: View {
    @Environment(AppModel.self) private var app
    let id: UID
    /// The square a plain-styled star takes taps in.
    var side: CGFloat?

    var body: some View {
        let on = app.favorites.contains(id)
        Button {
            Task { await app.setFavorite(!on, id) }
        } label: {
            // Off, the star keeps the color of where it sits: tinted in a toolbar, plain on a button.
            Group {
                if on {
                    LucideGlyph(.starFilled, size: 17).foregroundStyle(Theme.amber)
                } else {
                    LucideGlyph(.star, size: 17)
                }
            }
            .frame(width: side, height: side).contentShape(.rect)
        }
        .accessibilityLabel("Favorite")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
