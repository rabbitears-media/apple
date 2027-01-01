import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

extension Route {
    init(_ target: RequestTarget) {
        switch target {
        case .library(let id): self = .item(id)
        case .page(let key): self = .requestTitle(key)
        }
    }
}

extension View {
    /// Dimmed and out of focus's reach while `on` is false.
    func enabled(_ on: Bool) -> some View { disabled(!on).opacity(on ? 1 : 0.4) }
}

/// Makes a screen's model once the app is at hand, and keeps it while the screen is shown.
struct Made<Model: AnyObject, Content: View>: View {
    @Environment(AppModel.self) private var app
    let make: (AppModel) -> Model
    @ViewBuilder let content: (Model) -> Content
    @State private var model: Model?

    var body: some View {
        if let model { content(model) } else { Color.clear.onAppear { model = make(app) } }
    }
}

/// What every Requests screen shares: it needs the server, reads on appearing and again as requests change,
/// and goes, with the screens over it, when requests are no longer offered.
struct RequestsScreen: ViewModifier {
    @Environment(AppModel.self) private var app
    @Environment(Browser.self) private var browser
    let load: @MainActor () async -> Void

    func body(content: Content) -> some View {
        content
            .needsServer(.requests)
            .task { await load() }
            .task { await app.followRequests(reread: load) }
            .onChange(of: app.requestsOffered) { _, offered in
                if !offered, let entry = browser.path.firstIndex(of: .requests) {
                    browser.path.removeSubrange(entry...)
                }
            }
    }
}

/// A row of a Requests list: raised, with a light edge under focus.
private struct RowFrame: ViewModifier {
    @Environment(\.isFocused) private var focused

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 24).padding(.vertical, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.raised, in: .rect(cornerRadius: 20))
            .overlay(RoundedRectangle(cornerRadius: 20).stroke(Theme.light, lineWidth: focused ? 4 : 0))
    }
}

extension View {
    func requestRow() -> some View { modifier(RowFrame()) }
}

private enum RequestsTab: CaseIterable {
    case browse, mine

    var title: String { self == .browse ? RequestsText.browse : RequestsText.mine }
}

/// Requests: Browse and My requests, pushed from the profile menu.
struct RequestsView: View {
    @State private var view = RequestsTab.browse

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 44) {
                Text(RequestsText.title).font(.system(size: 64, weight: .bold))
                ViewTabs(options: RequestsTab.allCases, label: { $0.title }, selection: $view)
                switch view {
                case .browse: Made(make: RequestsBrowseModel.init(app:)) { BrowseContent(model: $0) }
                case .mine: Made(make: MyRequestsModel.init(app:)) { MyRequestsContent(model: $0) }
                }
            }
            .padding(Theme.safeArea)
        }
        .scrollClipDisabled()
        .background(Theme.ground)
        .ignoresSafeArea()
        .toolbar(.hidden, for: .navigationBar)
    }
}

// MARK: Browse

private struct BrowseContent: View {
    let model: RequestsBrowseModel
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 50) {
            // Full width, so Down from a view tab on the left reaches the centered field.
            TextField(RequestsText.searchLabel, text: $text, prompt: Text(RequestsText.searchPrompt))
                .autocorrectionDisabled().font(.system(size: 34)).frame(width: 1000).frame(maxWidth: .infinity)
                .focusSection()
                .accessibilityIdentifier("requests-search")
            switch model.content {
            case .loading: ProgressView().frame(maxWidth: .infinity).padding(60)
            case .failed(let text): Text(text).font(.system(size: 30)).foregroundStyle(Theme.secondary)
            case .rows(let rows): ForEach(rows) { RequestShelf(label: $0.label, titles: $0.titles) }
            case .found(let found):
                if let nothing = found.nothing {
                    Text(nothing).font(.system(size: 30)).foregroundStyle(Theme.secondary)
                        .frame(maxWidth: .infinity).padding(60)
                }
                RequestGrid(label: RequestsText.movies, titles: found.movies)
                RequestGrid(label: RequestsText.tv, titles: found.shows)
            }
        }
        .modifier(RequestsScreen(load: model.load))
        // The rows are read by the screen's own load; a query waits out the pause first.
        .task(id: text) {
            if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !model.query.isEmpty {
                await model.typed(text)
            }
        }
    }
}

private struct RequestShelf: View {
    let label: String
    let titles: [RequestTitle]

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            Text(label).font(.system(size: 34, weight: .bold))
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 40) {
                    ForEach(titles) { RequestCard(title: $0).frame(width: 220) }
                }
                .padding(.vertical, 20)
            }
            .scrollClipDisabled()
        }
        .focusSection()
    }
}

private struct RequestGrid: View {
    let label: String
    let titles: [RequestTitle]

    var body: some View {
        if !titles.isEmpty {
            VStack(alignment: .leading, spacing: 24) {
                Text(label).font(.system(size: 34, weight: .bold))
                LazyVGrid(columns: GridView.columns, alignment: .leading, spacing: 50) {
                    ForEach(titles) { RequestCard(title: $0) }
                }
            }
            .focusSection()
        }
    }
}

/// A poster with its title, kind and year, and its state over the poster.
private struct RequestCard: View {
    @Environment(CatalogModel.self) private var catalog
    @Environment(Browser.self) private var browser
    let title: RequestTitle

    var body: some View {
        Button {
            if let target = title.target(inLibrary: { catalog.catalog.item($0) != nil }) {
                browser.open(Route(target))
            }
        } label: {
            VStack(alignment: .leading, spacing: 14) {
                ArtBlock(id: title.tint, aspect: 2 / 3, url: title.posterUrl, placeholder: title.placeholder)
                    .overlay(alignment: .topLeading) {
                        if let state = title.state { RequestStatusTag(state, style: .badge, size: 22).padding(12) }
                    }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title.title).font(.system(size: 28, weight: .semibold)).lineLimit(1)
                    Text(title.caption).font(.system(size: 26)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
        .buttonStyle(CardButtonStyle())
        .accessibilityLabel(title.spoken)
    }
}

// MARK: My requests

private struct MyRequestsContent: View {
    let model: MyRequestsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            if let error = model.error { Text(error).font(.system(size: 28)).foregroundStyle(Theme.amber) }
            if let rows = model.rows {
                if rows.isEmpty {
                    Text(RequestsText.none).font(.system(size: 30)).foregroundStyle(Theme.secondary)
                } else {
                    VStack(spacing: 16) { ForEach(rows) { MyRequestRow(model: model, row: $0) } }.focusSection()
                }
            } else if model.error == nil {
                ProgressView().frame(maxWidth: .infinity).padding(60)
            }
        }
        .modifier(RequestsScreen(load: model.load))
    }
}

/// A request: its title opens, and Withdraw takes it back; Right moves from one to the other.
private struct MyRequestRow: View {
    @Environment(CatalogModel.self) private var catalog
    @Environment(Browser.self) private var browser
    let model: MyRequestsModel
    let row: MyRequestsModel.Row

    var body: some View {
        HStack(spacing: 24) {
            Button {
                if let target = row.target(inLibrary: { catalog.catalog.item($0) != nil }) {
                    browser.open(Route(target))
                }
            } label: {
                HStack(alignment: .top, spacing: 28) {
                    ArtBlock(
                        id: row.title.tint, aspect: 2 / 3, radius: 8, url: row.title.posterUrl,
                        placeholder: row.title.placeholder
                    )
                    .frame(width: 100)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 16) {
                            Text(row.title.title).font(.system(size: 34, weight: .bold)).lineLimit(1)
                            RequestStatusTag(row.status, style: .tag, size: 24)
                        }
                        Text(row.title.caption).font(.system(size: 28)).foregroundStyle(Theme.secondary)
                        if let seasons = row.seasons {
                            Text(seasons).font(.system(size: 28)).foregroundStyle(Theme.secondary)
                        }
                        if let reason = row.reason {
                            Text("\(Text(RequestsText.reason).bold()) \(reason)").font(.system(size: 28))
                                .foregroundStyle(Theme.synopsis).lineLimit(2)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .requestRow()
            }
            .buttonStyle(CardButtonStyle(scale: 1.02))
            .accessibilityLabel(spoken)
            Button(RequestsText.withdraw) { Task { await model.withdraw(row) } }
                .buttonStyle(TVButtonStyle())
                .enabled(!model.withdrawing.contains(row.id))
                .accessibilityLabel("\(RequestsText.withdraw) \(row.title.title)")
        }
    }

    private var spoken: String {
        [row.title.spoken, row.seasons, row.reason.map { "\(RequestsText.reason): \($0)" }].compactMap { $0 }
            .joined(separator: ", ")
    }
}
