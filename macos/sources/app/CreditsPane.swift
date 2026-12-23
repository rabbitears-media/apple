import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// Settings → Credits: the services the server uses and the open-source packages this app bundles; a package
/// opens to its license in place of the list.
struct CreditsPane: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @State private var credits: CreditsModel?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let credits {
                    if let package = credits.opened { page(package, credits) } else { list(credits) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .task {
            let next = credits ?? CreditsModel(app: model)
            credits = next
            await next.load()
        }
    }

    @ViewBuilder
    private func list(_ credits: CreditsModel) -> some View {
        Text("Credits").font(.system(size: 20, weight: .bold))
        if !credits.sources.isEmpty {
            heading("Data and services")
            card(credits.sources) { source in
                Button {
                    if let url = URL(string: source.url) { openURL(url) }
                } label: {
                    row(source.name, detail: source.notice) { LucideGlyph(.externalLink, size: 14) }
                }
            }
        }
        if !credits.packages.isEmpty {
            heading("Open-source software")
            card(credits.packages) { package in
                Button {
                    credits.open(package)
                } label: {
                    row(package.name, detail: "") {
                        HStack(spacing: 8) {
                            Text(package.license).font(.system(size: 12))
                            LucideGlyph(.chevronRight, size: 14)
                        }
                    }
                }
            }
        }
        if let error = credits.error { Text(error).font(.system(size: 12)).foregroundStyle(Theme.red) }
    }

    @ViewBuilder
    private func page(_ package: OpenSourcePackage, _ credits: CreditsModel) -> some View {
        Button {
            credits.back()
        } label: {
            Label("Credits", lucide: .chevronLeft, size: 14)
        }
        .buttonStyle(.plain)
        .foregroundStyle(Theme.secondary)
        Text(package.name).font(.system(size: 20, weight: .bold))
        Text("Version \(package.version) · \(package.license)").foregroundStyle(Theme.secondary)
        Text(package.text).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: .rect(cornerRadius: 12))
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.secondary).textCase(.uppercase)
    }

    private func card<Item: Hashable>(_ items: [Item], @ViewBuilder row: @escaping (Item) -> some View) -> some View {
        LazyVStack(spacing: 0) {
            ForEach(items, id: \.self) { item in
                row(item).buttonStyle(.plain)
                if item != items.last { Divider() }
            }
        }
        .background(Theme.card, in: .rect(cornerRadius: 12))
    }

    private func row(_ title: String, detail: String, @ViewBuilder trailing: () -> some View) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold))
                if !detail.isEmpty { Text(detail).font(.system(size: 12)).foregroundStyle(Theme.secondary) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing().foregroundStyle(Theme.secondary)
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
