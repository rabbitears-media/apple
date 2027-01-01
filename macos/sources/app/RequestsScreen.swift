import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

private enum RequestsTab: CaseIterable {
    case browse, mine
    var title: String { self == .browse ? RequestsText.browse : RequestsText.mine }
}

/// Requests, a page of the main window: what to ask for, and what this profile has asked for.
struct RequestsScreen: View {
    @Environment(AppModel.self) private var app
    @State private var tab = RequestsTab.browse
    @State private var browse: RequestsBrowseModel?
    @State private var mine: MyRequestsModel?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ViewTabs(options: RequestsTab.allCases, label: { $0.title }, selection: $tab)
            if let browse, let mine {
                switch tab {
                case .browse: RequestsBrowseView(model: browse)
                case .mine: MyRequestsView(model: mine)
                }
            } else {
                Spacer()
            }
        }
        .padding(EdgeInsets(top: 10, leading: 22, bottom: 0, trailing: 22))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .needsServer(.requests)
        .pageTitle(RequestsText.title)
        .task {
            if browse == nil { (browse, mine) = (RequestsBrowseModel(app: app), MyRequestsModel(app: app)) }
        }
    }
}

private struct RequestsBrowseView: View {
    @Environment(AppModel.self) private var app
    let model: RequestsBrowseModel
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            TextField(RequestsText.searchPrompt, text: $text)
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel(RequestsText.searchLabel)
                .frame(maxWidth: 420)
            ScrollView {
                content.padding(.bottom, 24).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .task { await model.load() }
        // Nothing to do at first for no query, which `load` reads; later, a cleared query shows the rows.
        .task(id: text) {
            guard !text.isEmpty || !model.query.isEmpty else { return }
            await model.typed(text)
        }
        .task { await app.followRequests { await model.load() } }
    }

    @ViewBuilder private var content: some View {
        switch model.content {
        case .loading: ProgressView().frame(maxWidth: .infinity).padding(40)
        case .failed(let said): Text(said).foregroundStyle(Theme.secondary).padding(.vertical, 20)
        case .rows(let rows):
            VStack(alignment: .leading, spacing: 22) {
                ForEach(rows) { row in
                    VStack(alignment: .leading, spacing: 10) {
                        Heading(text: row.label)
                        ScrollView(.horizontal, showsIndicators: false) {
                            LazyHStack(alignment: .top, spacing: 14) {
                                ForEach(row.titles) { RequestCard(title: $0).frame(width: 120) }
                            }
                        }
                    }
                }
            }
        case .found(let found):
            VStack(alignment: .leading, spacing: 22) {
                if let nothing = found.nothing { Text(nothing).foregroundStyle(Theme.secondary) }
                grid(RequestsText.movies, found.movies)
                grid(RequestsText.tv, found.shows)
            }
        }
    }

    @ViewBuilder private func grid(_ label: String, _ titles: [RequestTitle]) -> some View {
        if !titles.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Heading(text: label)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 14, alignment: .top)], spacing: 16) {
                    ForEach(titles) { RequestCard(title: $0) }
                }
            }
        }
    }
}

/// A title's poster, name and caption, with its state over the poster; it opens the title.
private struct RequestCard: View {
    @Environment(CatalogModel.self) private var catalog
    @Environment(Browser.self) private var browser
    let title: RequestTitle

    var body: some View {
        Button {
            browser.open(title.target(inLibrary: { catalog.catalog.item($0) != nil }))
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Art(
                    id: title.tint, aspect: 2.0 / 3.0, url: title.posterUrl, placeholder: title.placeholder,
                    badged: false
                )
                .overlay(alignment: .topLeading) {
                    if let state = title.state { RequestStatusTag(state, style: .badge, size: 11).padding(6) }
                }
                Text(title.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                Text(title.caption).font(.system(size: 11)).foregroundStyle(Theme.secondary).lineLimit(1)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title.spoken)
    }
}

private struct MyRequestsView: View {
    @Environment(AppModel.self) private var app
    @Environment(CatalogModel.self) private var catalog
    @Environment(Browser.self) private var browser
    let model: MyRequestsModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let error = model.error { Text(error).foregroundStyle(Theme.red).padding(.bottom, 10) }
                if let rows = model.rows {
                    if rows.isEmpty { Text(RequestsText.none).foregroundStyle(Theme.secondary) }
                    ForEach(rows) { row in
                        self.row(row)
                        Divider().overlay(Theme.hairline)
                    }
                } else if model.error == nil {
                    ProgressView().frame(maxWidth: .infinity).padding(40)
                }
            }
            .padding(.bottom, 24).frame(maxWidth: .infinity, alignment: .leading)
        }
        .task { await model.load() }
        .task { await app.followRequests { await model.load() } }
    }

    private func row(_ row: MyRequestsModel.Row) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Button {
                browser.open(row.target(inLibrary: { catalog.catalog.item($0) != nil }))
            } label: {
                HStack(alignment: .top, spacing: 14) {
                    Art(
                        id: row.title.tint, aspect: 2.0 / 3.0, url: row.title.posterUrl,
                        placeholder: row.title.placeholder, badged: false
                    )
                    .frame(width: 60)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Text(row.title.title).font(.system(size: 14, weight: .semibold)).lineLimit(2)
                            RequestStatusTag(row.status, style: .tag)
                        }
                        Text(row.title.caption).font(.system(size: 12)).foregroundStyle(Theme.secondary)
                        if let seasons = row.seasons {
                            Text(seasons).font(.system(size: 12)).foregroundStyle(Theme.secondary)
                        }
                        if let reason = row.reason, !reason.isEmpty {
                            Text("\(RequestsText.reason): \(reason)").font(.system(size: 12))
                                .foregroundStyle(Theme.synopsis).multilineTextAlignment(.leading)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(row.title.spoken)
            Button(RequestsText.withdraw) { Task { await model.withdraw(row) } }
                .buttonStyle(SecondaryButtonStyle(height: 28))
                .disabled(model.withdrawing.contains(row.id))
                .accessibilityLabel("\(RequestsText.withdraw) \(row.title.title)")
        }
        .padding(.vertical, 12)
    }
}
