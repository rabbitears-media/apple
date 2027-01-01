import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// A title's page in Requests: what it is, its state, and Request, with a checklist of the seasons of a show
/// or of the movies of a movie's collection.
struct RequestTitleView: View {
    @Environment(\.shellLayout) private var layout
    @State private var model: RequestTitleModel

    init(app: AppModel, key: RequestKey, catalog: CatalogModel) {
        _model = State(wrappedValue: RequestTitleModel(app: app, key: key, inLibrary: catalog.holds))
    }

    var body: some View {
        ScrollView {
            Group {
                if let page = model.page {
                    DetailColumns {
                        poster(page)
                        header(page)
                        if let name = model.collectionName { collection(name) }
                        if !model.movie { seasons }
                    }
                } else if let error = model.error {
                    ErrorNote(text: error) { Task { await model.load() } }
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(40).accessibilityLabel(RequestsText.loading)
                }
            }
            .needsServer(.requests)
            .padding(EdgeInsets(top: 4, leading: 16, bottom: 20, trailing: 16))
        }
        .background(Theme.ground)
        .navigationTitle(model.page?.title ?? RequestsText.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { BrowseToolbar(search: false) }
        .requestsPage { await model.load() }
    }

    @ViewBuilder
    private func poster(_ page: RequestTitleModel.Page) -> some View {
        let art = RequestPosterArt(url: page.posterUrl, key: model.key)
        if layout.wide { art } else { art.frame(width: 120).frame(maxWidth: .infinity) }
    }

    private func header(_ page: RequestTitleModel.Page) -> some View {
        let align: HorizontalAlignment = layout.wide ? .leading : .center
        return VStack(alignment: align, spacing: 12) {
            VStack(alignment: align, spacing: 4) {
                Text(page.title).font(.system(size: layout.wide ? 34 : 24, weight: .bold))
                    .accessibilityAddTraits(.isHeader)
                if let year = model.year {
                    Text(year).font(.system(size: 15)).foregroundStyle(Theme.secondary)
                }
                if !model.meta.isEmpty {
                    Text(model.meta).font(.system(size: 13)).foregroundStyle(Theme.secondary)
                }
            }
            .multilineTextAlignment(layout.wide ? .leading : .center)
            if let lead = model.lead { self.lead(lead) }
            if model.movie, let error = model.requestError { errorLine(error) }
            if let reason = page.reason {
                HStack(alignment: .top, spacing: 4) {
                    Text(RequestsText.reason).bold()
                    Text(reason)
                }
                .font(.system(size: 14)).foregroundStyle(Theme.synopsis)
                .accessibilityElement(children: .combine)
            }
            if let overview = page.overview, !overview.isEmpty {
                Text(overview).font(.system(size: layout.wide ? 15 : 14)).foregroundStyle(Theme.synopsis)
                    .frame(maxWidth: 560, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: layout.wide ? .leading : .center)
    }

    @ViewBuilder
    private func lead(_ lead: RequestTitleModel.Lead) -> some View {
        switch lead {
        case .available(let open):
            if let open {
                Button {
                    browser.open(.item(open))
                } label: {
                    HStack(spacing: 6) {
                        LucideGlyph(.check, size: 16).foregroundStyle(Theme.green)
                        Text(RequestsText.available)
                        LucideGlyph(.chevronRight, size: 16)
                    }
                }
                .buttonStyle(SecondaryButtonStyle())
            } else {
                RequestStatusTag(.available, style: .tag, size: 15)
            }
        case .status(let status):
            RequestStatusTag(status, style: .tag, size: 15)
        case .request:
            requestButton(enabled: model.canRequest) { await model.request() }
        }
    }

    @Environment(Browser.self) private var browser

    private func requestButton(enabled: Bool, _ send: @escaping @MainActor () async -> Void) -> some View {
        Button {
            Task { await send() }
        } label: {
            Label(RequestsText.request, lucide: .plus)
        }
        .buttonStyle(PrimaryButtonStyle())
        .disabled(!enabled)
    }

    private func errorLine(_ text: String) -> some View {
        Text(text).font(.system(size: 13)).foregroundStyle(Theme.red).multilineTextAlignment(.center)
    }

    // MARK: Collection and seasons

    private func collection(_ name: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHead(name, all: model.canSelectAllParts, none: model.canSelectNoParts) {
                model.selectParts(all: $0)
            }
            ForEach(model.partRows) { row in
                ChecklistRow(
                    title: row.title, detail: row.year, mark: row.thisMovie ? RequestsText.thisMovie : nil,
                    status: row.status, checked: row.checked, locked: row.locked
                ) { model.toggle(part: row.id) }
            }
            HStack(spacing: 12) {
                requestButton(enabled: model.canRequestParts) { await model.requestParts() }
                Text(model.partsSummary).font(.system(size: 13)).foregroundStyle(Theme.secondary)
            }
            if let error = model.partsError { errorLine(error) }
        }
    }

    private var seasons: some View {
        VStack(alignment: .leading, spacing: 10) {
            if model.seasonsOpen {
                sectionHead(RequestsText.seasons, all: model.canSelectAllSeasons, none: model.canSelectNoSeasons) {
                    model.selectSeasons(all: $0)
                }
            } else {
                Text(RequestsText.seasons).font(.system(size: 20, weight: .bold)).accessibilityAddTraits(.isHeader)
            }
            ForEach(model.seasonRows) { row in
                ChecklistRow(
                    title: row.title, detail: row.detail, mark: nil, status: row.status, checked: row.checked,
                    locked: row.locked
                ) { model.toggle(season: row.id) }
            }
            if model.seasonsOpen {
                HStack(spacing: 12) {
                    requestButton(enabled: model.canRequest) { await model.request() }
                    Text(model.seasonsSummary).font(.system(size: 13)).foregroundStyle(Theme.secondary)
                }
            }
            if let error = model.requestError { errorLine(error) }
        }
    }

    private func sectionHead(
        _ title: String, all: Bool, none: Bool, select: @escaping (Bool) -> Void
    ) -> some View {
        HStack {
            Text(title).font(.system(size: 20, weight: .bold)).accessibilityAddTraits(.isHeader)
            Spacer()
            Text(RequestsText.select).font(.system(size: 13)).foregroundStyle(Theme.secondary)
            selectButton(RequestsText.all, enabled: all) { select(true) }
            selectButton(RequestsText.noneSelected, enabled: none) { select(false) }
        }
    }

    private func selectButton(_ label: String, enabled: Bool, _ action: @escaping () -> Void) -> some View {
        Button(label, action: action)
            .buttonStyle(.plain)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(enabled ? Theme.amber : Theme.unselected)
            .frame(minWidth: 44, minHeight: 44)
            .disabled(!enabled)
            .accessibilityLabel("\(RequestsText.select) \(label)")
    }
}

/// The poster of a title page, whose request has none of the title's own.
private struct RequestPosterArt: View {
    let url: String?
    let key: RequestKey

    var body: some View {
        Color.clear.aspectRatio(2.0 / 3.0, contentMode: .fit)
            .overlay {
                ArtImage(id: key.tint, url: url, placeholder: key.placeholder)
            }
            .clipShape(.rect(cornerRadius: 10))
            .accessibilityHidden(true)
    }
}

/// One season or movie of a checklist: checked rows that are locked are in the library or requested already.
private struct ChecklistRow: View {
    let title: String
    let detail: String?
    let mark: String?
    let status: RequestStatus?
    let checked: Bool
    let locked: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 12) {
                LucideGlyph(checked ? .squareCheckFilled : .square, size: 20)
                    .foregroundStyle(checked && !locked ? Theme.amber : Theme.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(title).font(.system(size: 15, weight: .semibold))
                        if let mark {
                            Text(mark).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.amber)
                        }
                    }
                    if let detail, !detail.isEmpty {
                        Text(detail).font(.system(size: 12)).foregroundStyle(Theme.secondary)
                    }
                }
                Spacer(minLength: 0)
                if let status { RequestStatusTag(status, style: .tag) }
            }
            .padding(.horizontal, 12).frame(minHeight: 52)
            .background(Theme.raised, in: .rect(cornerRadius: 8))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(locked)
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(checked ? "Checked" : "Unchecked")
    }
}
