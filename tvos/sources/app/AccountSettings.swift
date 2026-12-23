import RabbitEarsKit
import SwiftUI

/// Settings' Account: the avatar card alone, with Use Gravatar where the server offers it and the
/// Monogram color picker where no Gravatar picture stands in for the monogram.
struct AccountSettings: View {
    @Environment(AppModel.self) private var model
    @State private var error: String?

    var body: some View {
        if let settings = model.avatarSettings {
            SettingsCard {
                if settings.offersGravatar {
                    Button {
                        save { try await model.setUseGravatar(!settings.usesGravatar) }
                    } label: {
                        SettingsRow {
                            Text("Use Gravatar")
                            Spacer()
                            Text(settings.usesGravatar ? "On" : "Off").foregroundStyle(Theme.secondary)
                        }
                    }
                    .buttonStyle(RowButtonStyle(radius: 22))
                    .accessibilityValue(settings.usesGravatar ? "On" : "Off")
                }
                if settings.showsColors { colors }
            }
            if let error { Text(error).font(.system(size: 28)).foregroundStyle(Theme.amber) }
        }
    }

    private var colors: some View {
        VStack(alignment: .leading, spacing: 22) {
            Text("Monogram color").font(.system(size: 30, weight: .medium))
            HStack(spacing: 26) {
                ForEach(Array(ProfilePalette.colors.enumerated()), id: \.element) { index, hex in
                    let selected = model.activeProfile?.color?.uppercased() == hex
                    Button {
                        save { try await model.setMonogramColor(hex) }
                    } label: {
                        Circle().fill(Color(hex: ProfilePalette.rgb(hex) ?? 0)).frame(width: 72, height: 72)
                            .overlay { if selected { Circle().strokeBorder(Theme.amber, lineWidth: 5) } }
                    }
                    .buttonStyle(AvatarButtonStyle())
                    .accessibilityLabel("Color \(index + 1)")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
        .padding(30)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func save(_ change: @escaping () async throws -> Void) {
        Task {
            do {
                try await change()
                error = nil
            } catch {
                self.error = AppError.from(error).localizedDescription
            }
        }
    }
}
