import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

private enum RequestsTab: CaseIterable {
    case browse, mine

    var title: String { self == .browse ? RequestsText.browse : RequestsText.mine }
}

/// Requests, pushed onto the tab's stack: Browse, with a search, and the profile's own requests.
struct RequestsScreen: View {
    @State private var tab = RequestsTab.browse
    @State private var query = ""
    @State private var browse: RequestsBrowseModel
    @State private var mine: MyRequestsModel

    init(app: AppModel) {
        _browse = State(wrappedValue: RequestsBrowseModel(app: app))
        _mine = State(wrappedValue: MyRequestsModel(app: app))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ViewTabs(options: RequestsTab.allCases, title: \.title, selection: $tab)
                .padding(.horizontal, 20).padding(.top, 4)
            switch tab {
            case .browse: RequestsBrowseView(model: browse, query: $query)
            case .mine: MyRequestsView(model: mine)
            }
        }
        .background(Theme.ground)
        .navigationTitle(RequestsText.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { BrowseToolbar(search: false) }
    }
}

private struct RequestsBrowseView: View {
    let model: RequestsBrowseModel
    @Binding var query: String

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                RequestsSearchField(text: $query)
                content
            }
            .needsServer(.requests)
            .padding(EdgeInsets(top: 4, leading: 20, bottom: 20, trailing: 20))
        }
        .scrollDismissesKeyboard(.interactively)
        // Rows are read by the page's own load, so only a typed query, or the emptied one, asks again.
        .task(id: query) { if !query.isEmpty || !model.query.isEmpty { await model.typed(query) } }
        .requestsPage { await model.load() }
    }

    @ViewBuilder
    private var content: some View {
        switch model.content {
        case .loading:
            ProgressView().frame(maxWidth: .infinity).padding(40).accessibilityLabel(RequestsText.loading)
        case .failed(let said):
            ErrorNote(text: said) { Task { await model.load() } }
        case .rows(let rows):
            ForEach(rows) { shelf($0) }
        case .found(let found):
            if let nothing = found.nothing {
                EmptyNote(text: nothing)
            } else {
                group(RequestsText.movies, found.movies)
                group(RequestsText.tv, found.shows)
            }
        }
    }

    private func shelf(_ row: RequestsBrowseModel.Row) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(row.label).font(.system(size: 20, weight: .bold)).accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(row.titles) { RequestCard(title: $0).rowTile(110, .homeRow) }
                }
            }
            .contentMargins(.horizontal, 20, for: .scrollContent)
            .padding(.horizontal, -20)
        }
    }

    @ViewBuilder
    private func group(_ label: String, _ titles: [RequestTitle]) -> some View {
        if !titles.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text(label).font(.system(size: 20, weight: .bold)).accessibilityAddTraits(.isHeader)
                ColumnGrid(.posters) { ForEach(titles) { RequestCard(title: $0) } }
            }
        }
    }
}

private struct RequestsSearchField: View {
    @Binding var text: String

    var body: some View {
        HStack(spacing: 8) {
            LucideGlyph(.search, size: 17).foregroundStyle(Theme.secondary).accessibilityHidden(true)
            TextField(RequestsText.searchPrompt, text: $text)
                .textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.search)
                .accessibilityLabel(RequestsText.searchLabel)
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    LucideGlyph(.x, size: 15).frame(width: 44, height: 44).contentShape(.rect)
                }
                .buttonStyle(.plain).accessibilityLabel("Clear")
            }
        }
        .padding(.leading, 12).frame(minHeight: 44)
        .background(Theme.raised, in: .rect(cornerRadius: 10))
    }
}

/// A title's poster with what the library or the requests say of it, and its name and kind under it.
private struct RequestCard: View {
    @Environment(CatalogModel.self) private var catalog
    @Environment(Browser.self) private var browser
    let title: RequestTitle

    var body: some View {
        Button {
            browser.open(request: title.target(inLibrary: catalog.holds))
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                RequestPoster(title: title, radius: 8)
                    .overlay(alignment: .topLeading) {
                        if let state = title.state { RequestStatusTag(state, style: .badge, size: 11).padding(6) }
                    }
                VStack(alignment: .leading, spacing: 1) {
                    Text(title.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Text(title.caption).font(.system(size: 12)).foregroundStyle(Theme.secondary).lineLimit(1)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title.spoken)
        .accessibilityAddTraits(.isButton)
    }
}

struct RequestPoster: View {
    let title: RequestTitle
    var radius: CGFloat = 8

    var body: some View {
        Color.clear.aspectRatio(2.0 / 3.0, contentMode: .fit)
            .overlay { ArtImage(id: title.tint, url: title.posterUrl, placeholder: title.placeholder) }
            .clipShape(.rect(cornerRadius: radius))
            .accessibilityHidden(true)
    }
}

private struct MyRequestsView: View {
    @Environment(\.shellLayout) private var layout
    let model: MyRequestsModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let error = model.error {
                    Text(error).font(.system(size: 13)).foregroundStyle(Theme.red)
                }
                if let rows = model.rows {
                    if rows.isEmpty { EmptyNote(text: RequestsText.none) }
                    ForEach(rows) { MyRequestRow(row: $0, model: model) }
                } else if model.error == nil {
                    ProgressView().frame(maxWidth: .infinity).padding(40).accessibilityLabel(RequestsText.loading)
                }
            }
            .needsServer(.requests)
            .frame(maxWidth: layout.wide ? 760 : .infinity, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(EdgeInsets(top: 4, leading: 20, bottom: 20, trailing: 20))
        }
        .requestsPage { await model.load() }
    }
}

private struct MyRequestRow: View {
    @Environment(CatalogModel.self) private var catalog
    @Environment(Browser.self) private var browser
    let row: MyRequestsModel.Row
    let model: MyRequestsModel

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Button {
                browser.open(request: row.target(inLibrary: catalog.holds))
            } label: {
                HStack(alignment: .top, spacing: 12) {
                    RequestPoster(title: row.title, radius: 6).frame(width: 56)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Text(row.title.title).font(.system(size: 15, weight: .semibold)).lineLimit(2)
                            RequestStatusTag(row.status, style: .tag)
                        }
                        detail(row.title.caption)
                        if let seasons = row.seasons { detail(seasons) }
                        if let reason = row.reason {
                            HStack(alignment: .top, spacing: 4) {
                                Text(RequestsText.reason).bold()
                                Text(reason)
                            }
                            .font(.system(size: 12)).foregroundStyle(Theme.synopsis)
                        }
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            Button(RequestsText.withdraw) { Task { await model.withdraw(row) } }
                .buttonStyle(SecondaryButtonStyle(height: 36, inset: 14))
                .disabled(model.withdrawing.contains(row.id))
                .accessibilityLabel("\(RequestsText.withdraw) \(row.title.title)")
        }
    }

    private func detail(_ text: String) -> some View {
        Text(text).font(.system(size: 12)).foregroundStyle(Theme.secondary)
    }
}

extension CatalogModel {
    /// Whether the replica holds a library item yet.
    func holds(_ id: UID) -> Bool { catalog.item(id) != nil }
}

extension Route {
    /// A page of Requests, which goes when requests do.
    var inRequests: Bool {
        switch self {
        case .requests, .request: true
        default: false
        }
    }
}

/// The pages of Requests.
struct RequestsDestination: View {
    @Environment(AppModel.self) private var app
    @Environment(CatalogModel.self) private var catalog
    let route: Route

    var body: some View {
        switch route {
        case .requests: RequestsScreen(app: app)
        case .request(let key): RequestTitleView(app: app, key: key, catalog: catalog).id(key)
        default: EmptyView()
        }
    }
}

extension Browser {
    /// Pops every tab back to where its Requests pages were entered.
    func leaveRequests() {
        for (tab, path) in paths {
            if let entry = path.firstIndex(where: \.inRequests) { paths[tab] = Array(path[..<entry]) }
        }
    }

    /// Opens the page a title of Requests leads to.
    func open(request target: RequestTarget?) {
        switch target {
        case .library(let id): open(.item(id))
        case .page(let key): open(.request(key))
        case nil: break
        }
    }
}

extension View {
    /// What every Requests screen does: reads what it shows as it appears, follows the server's changes while it
    /// is shown, and leaves Requests when they are turned off.
    func requestsPage(reread: @escaping @MainActor () async -> Void) -> some View {
        modifier(RequestsPage(reread: reread))
    }
}

private struct RequestsPage: ViewModifier {
    @Environment(AppModel.self) private var app
    @Environment(Browser.self) private var browser
    let reread: @MainActor () async -> Void

    func body(content: Content) -> some View {
        content
            .task { await reread() }
            .task { await app.followRequests(reread: reread) }
            .onChange(of: app.requestsOffered, initial: true) { _, offered in
                if !offered { browser.leaveRequests() }
            }
    }
}
