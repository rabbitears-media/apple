import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// A title's page in Requests, for one the library does not hold.
struct RequestTitlePage: View {
    @Environment(AppModel.self) private var app
    @Environment(CatalogModel.self) private var catalog
    let key: RequestKey
    @State private var model: RequestTitleModel?

    var body: some View {
        Group {
            if let model {
                RequestTitleContent(model: model)
            } else {
                Spacer()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .needsServer(.requests)
        .task {
            if model == nil {
                model = RequestTitleModel(
                    app: app, key: key, inLibrary: { [catalog] in catalog.catalog.item($0) != nil })
            }
        }
    }
}

private struct RequestTitleContent: View {
    @Environment(AppModel.self) private var app
    @Environment(Browser.self) private var browser
    let model: RequestTitleModel

    var body: some View {
        ScrollView {
            if let page = model.page {
                VStack(alignment: .leading, spacing: 22) {
                    header(page)
                    if model.seasonsOpen && !model.seasonRows.isEmpty { seasons }
                    if let name = model.collectionName, !model.partRows.isEmpty { parts(name) }
                }
                .padding(EdgeInsets(top: 18, leading: 22, bottom: 24, trailing: 22))
                .frame(maxWidth: .infinity, alignment: .leading)
            } else if let error = model.error {
                Text(error).foregroundStyle(Theme.secondary).padding(40)
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(40)
            }
        }
        .pageTitle(model.page?.title ?? RequestsText.title)
        .task { await model.load() }
        .task { await app.followRequests { await model.load() } }
    }

    private func header(_ page: RequestTitleModel.Page) -> some View {
        HStack(alignment: .top, spacing: 24) {
            Art(
                id: model.key.tint, aspect: 2.0 / 3.0, radius: 10, url: page.posterUrl,
                placeholder: model.key.placeholder, badged: false
            )
            .frame(width: 170)
            VStack(alignment: .leading, spacing: 12) {
                Text(model.year.map { "\(page.title) (\($0))" } ?? page.title)
                    .font(.system(size: 24, weight: .bold)).textSelection(.enabled)
                if !model.meta.isEmpty { Text(model.meta).font(.system(size: 13)).foregroundStyle(Theme.secondary) }
                lead
                if let error = model.requestError { Text(error).font(.system(size: 13)).foregroundStyle(Theme.red) }
                if let reason = page.reason, !reason.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(RequestsText.reason).font(.system(size: 12, weight: .semibold))
                        Text(reason).font(.system(size: 13)).foregroundStyle(Theme.synopsis)
                    }
                }
                if let overview = page.overview, !overview.isEmpty {
                    Text(overview).font(.system(size: 13)).foregroundStyle(Theme.synopsis).frame(
                        maxWidth: 640, alignment: .leading)
                }
            }
        }
    }

    @ViewBuilder private var lead: some View {
        switch model.lead {
        case .available(let open):
            Button {
                if let open { browser.open(.library(open)) }
            } label: {
                Label(RequestsText.available, lucide: .check, size: 13)
            }
            .buttonStyle(SecondaryButtonStyle())
            .disabled(open == nil)
        case .status(let status): RequestStatusTag(status, style: .tag, size: 13)
        case .request:
            Button(RequestsText.request) { Task { await model.request() } }
                .buttonStyle(PrimaryButtonStyle()).disabled(!model.canRequest)
        case nil: EmptyView()
        }
    }

    private var seasons: some View {
        VStack(alignment: .leading, spacing: 10) {
            Heading(text: RequestsText.seasons)
            picks(
                all: { model.selectSeasons(all: $0) }, canAll: model.canSelectAllSeasons,
                canNone: model.canSelectNoSeasons)
            ForEach(model.seasonRows) { row in
                check(
                    status: row.status, locked: row.locked, checked: row.checked,
                    toggle: { model.toggle(season: row.id) },
                    label: { label(row.title, row.detail) }
                )
            }
            HStack(spacing: 12) {
                Button(RequestsText.request) { Task { await model.request() } }
                    .buttonStyle(PrimaryButtonStyle()).disabled(!model.canRequest)
                Text(model.seasonsSummary).font(.system(size: 12)).foregroundStyle(Theme.secondary)
            }
        }
    }

    private func parts(_ name: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Heading(text: name)
            picks(all: { model.selectParts(all: $0) }, canAll: model.canSelectAllParts, canNone: model.canSelectNoParts)
            ForEach(model.partRows) { row in
                check(
                    status: row.status, locked: row.locked, checked: row.checked,
                    toggle: { model.toggle(part: row.id) },
                    label: {
                        label(row.title, Format.joined([row.year, row.thisMovie ? RequestsText.thisMovie : nil]))
                    }
                )
            }
            HStack(spacing: 12) {
                Button(RequestsText.request) { Task { await model.requestParts() } }
                    .buttonStyle(PrimaryButtonStyle()).disabled(!model.canRequestParts)
                Text(model.partsSummary).font(.system(size: 12)).foregroundStyle(Theme.secondary)
            }
            if let error = model.partsError { Text(error).font(.system(size: 13)).foregroundStyle(Theme.red) }
        }
    }

    private func picks(all: @escaping (Bool) -> Void, canAll: Bool, canNone: Bool) -> some View {
        HStack(spacing: 8) {
            Text(RequestsText.select).font(.system(size: 12)).foregroundStyle(Theme.secondary)
            Button(RequestsText.all) { all(true) }.disabled(!canAll)
            Button(RequestsText.noneSelected) { all(false) }.disabled(!canNone)
        }
        .buttonStyle(LinkButtonStyle())
    }

    private func label(_ title: String, _ detail: String) -> some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: 13))
            if !detail.isEmpty { Text(detail).font(.system(size: 12)).foregroundStyle(Theme.secondary) }
        }
    }

    private func check(
        status: RequestStatus?, locked: Bool, checked: Bool, toggle: @escaping () -> Void,
        @ViewBuilder label: () -> some View
    ) -> some View {
        HStack(spacing: 10) {
            Toggle(isOn: Binding(get: { checked }, set: { _ in toggle() }), label: label)
                .toggleStyle(.checkbox).disabled(locked)
            if let status { RequestStatusTag(status, style: .tag) }
        }
    }
}
