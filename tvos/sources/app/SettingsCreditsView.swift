import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// Settings' Credits: the services the server uses and the open-source packages this app bundles, each
/// package opening to its license.
struct SettingsCreditsView: View {
    @Environment(AppModel.self) private var model
    @State private var credits: CreditsModel?
    @FocusState private var focus: OpenSourcePackage.ID?
    /// The package last opened, which takes focus again on return from its license.
    @State private var last: OpenSourcePackage.ID?

    var body: some View {
        Group {
            if let credits {
                if let package = credits.opened {
                    license(package, credits)
                } else {
                    list(credits)
                }
            } else {
                Theme.ground
            }
        }
        .task {
            let credits = credits ?? CreditsModel(app: model)
            self.credits = credits
            await credits.load()
        }
        .onExitCommand(perform: credits?.opened == nil ? nil : { credits?.back() })
    }

    private func list(_ credits: CreditsModel) -> some View {
        SettingsScreen(title: PreferencesSection.credits.title) {
            ScrollView {
                SettingsPanel {
                    if !credits.sources.isEmpty {
                        SettingsCaption(text: "Data and services")
                        ForEach(credits.sources, id: \.name) { source in
                            SettingsRow(label: source.name, detail: source.notice) {
                                EmptyView()
                            } trailing: {
                                Text(source.host).font(.system(size: 24)).foregroundStyle(Theme.secondary)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                    if !credits.sources.isEmpty, !credits.packages.isEmpty { SettingsRule() }
                    if !credits.packages.isEmpty {
                        SettingsCaption(text: "Open-source software")
                        ForEach(credits.packages) { package in
                            Button {
                                last = package.id
                                credits.open(package)
                            } label: {
                                SettingsRow(label: package.name) {
                                    EmptyView()
                                } trailing: {
                                    Text(package.license).font(.system(size: 26)).foregroundStyle(Theme.secondary)
                                    LucideGlyph(.chevronRight, size: 26).foregroundStyle(Theme.secondary)
                                }
                            }
                            .buttonStyle(RowButtonStyle(radius: 16))
                            .focused($focus, equals: package.id)
                        }
                    }
                    if let error = credits.error {
                        Text(error).font(.system(size: 28)).foregroundStyle(Theme.amber).padding(22)
                    }
                }
                .padding(.vertical, 12)
            }
            .scrollClipDisabled()
        }
        .defaultFocus($focus, last)
    }

    private func license(_ package: OpenSourcePackage, _ credits: CreditsModel) -> some View {
        SettingsScreen(title: package.name, detail: "Version \(package.version) \u{00B7} \(package.license)") {
            LicenseText(text: package.text)
        }
    }

    /// Takes the remote's focus, so a swipe scrolls the license.
    private struct LicenseText: View {
        let text: String
        @FocusState private var focused: Bool

        var body: some View {
            ScrollView {
                Text(text).font(.system(size: 26, design: .monospaced)).foregroundStyle(Theme.synopsis)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(34)
            }
            .background(focused ? Theme.control : Theme.raised, in: .rect(cornerRadius: 14))
            .animation(.easeOut(duration: 0.15), value: focused)
            .focusable()
            .focused($focused)
            .focusEffectDisabled()
        }
    }
}
