import RabbitEarsKit
import SwiftUI

struct ProfileMenu: View {
    @Environment(AppModel.self) private var model
    @Environment(\.displayScale) private var scale
    @State private var picture: UIImage?

    var body: some View {
        let profile = model.activeProfile
        Menu {
            ProfileActions()
        } label: {
            // A title keeps the item named if the bar folds it into overflow.
            Label {
                Text(profile?.name ?? "")
            } icon: {
                // The bar draws only an image here, and as it comes, so the shared avatar is rendered to one.
                if let picture { Image(uiImage: picture) }
            }
            .labelStyle(.titleAndIcon)
        }
        .task(id: "\(profile?.id.description ?? "")/\(profile?.avatarUrl ?? "")") {
            guard let profile else {
                picture = nil
                return
            }
            let bitmap = await model.artwork?.avatarImage(profile, maxPixel: ArtImage.pixels(32, scale))
            let art = AvatarArt(face: PersonFace(profile), size: 32, image: bitmap.map(UIImage.init(cgImage:)))
            let renderer = ImageRenderer(content: art)
            renderer.scale = scale
            picture = renderer.uiImage?.withRenderingMode(.alwaysOriginal)
        }
        .accessibilityLabel("Profile: \(profile?.name ?? "")")
    }
}
