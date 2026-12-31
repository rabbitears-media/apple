import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// Settings' Credits: the services the server uses, which open on their sites, and the open-source
/// packages this app bundles, each with its license in full.
struct CreditsPage: View {
    @Environment(\.openURL) private var openURL
    let app: AppModel
    @State private var credits: CreditsModel?

    var body: some View {
        List {
            if let credits {
                if !credits.sources.isEmpty {
                    Section("Data and services") {
                        ForEach(credits.sources, id: \.self) { source in
                            Button {
                                if let url = URL(string: source.url) { openURL(url) }
                            } label: {
                                SettingRow(title: source.name, detail: source.notice, trailingIcon: .externalLink)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .preferencesRows()
                }
                if !credits.packages.isEmpty {
                    Section("Open-source software") {
                        ForEach(credits.packages) { package in
                            Button {
                                credits.open(package)
                            } label: {
                                SettingRow(title: package.name, detail: package.license, trailingIcon: .chevronRight)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .preferencesRows()
                }
                if let error = credits.error {
                    Text(error).font(.system(size: 13)).foregroundStyle(Theme.red).preferencesRows()
                }
            }
        }
        .preferencesPage(PreferencesSection.credits.title)
        .navigationDestination(
            item: Binding(get: { credits?.opened }, set: { if $0 == nil { credits?.back() } })
        ) { LicensePage(package: $0) }
        // A license page pushes over this one, whose task runs again on the way back.
        .task {
            let next = credits ?? CreditsModel(app: app)
            credits = next
            if next.sources.isEmpty { await next.load() }
        }
    }
}

private struct LicensePage: View {
    let package: OpenSourcePackage

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Version \(package.version) \u{00B7} \(package.license)")
                    .font(.system(size: 13)).foregroundStyle(Theme.secondary)
                Text(package.text).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
            }
            .padding(EdgeInsets(top: 16, leading: 20, bottom: 24, trailing: 20))
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Theme.ground)
        .navigationTitle(package.name)
        .navigationBarTitleDisplayMode(.inline)
        .foregroundStyle(Theme.primary)
    }
}
