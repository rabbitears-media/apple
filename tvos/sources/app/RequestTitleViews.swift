import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// A title's page in Requests, where a title the library lacks opens.
struct RequestTitleView: View {
    @Environment(CatalogModel.self) private var catalog
    let key: RequestKey

    var body: some View {
        Made(
            make: { RequestTitleModel(app: $0, key: key, inLibrary: { catalog.catalog.item($0) != nil }) },
            content: { RequestTitleContent(model: $0, key: key) })
    }
}

private struct RequestTitleContent: View {
    @Environment(Browser.self) private var browser
    let model: RequestTitleModel
    let key: RequestKey
    @FocusState private var leadFocused: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 50) {
                if let page = model.page {
                    HStack(alignment: .top, spacing: 56) {
                        ArtBlock(
                            id: key.tint, aspect: 2 / 3, radius: 16, url: page.posterUrl, placeholder: key.placeholder
                        )
                        .frame(width: 400)
                        VStack(alignment: .leading, spacing: 0) { header(page) }
                    }
                    .headerFocusSection()
                    if let name = model.collectionName { parts(name) }
                    if !model.movie { seasons }
                } else if let error = model.error {
                    Text(error).font(.system(size: 34)).foregroundStyle(Theme.secondary)
                        .frame(maxWidth: .infinity).padding(80)
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(80)
                }
            }
            .padding(Theme.safeArea)
        }
        .scrollClipDisabled()
        .revealsHeaderOnFocus()
        // Opens on the lead, not on the rows below it, which the focus engine would otherwise reach first.
        .defaultFocus($leadFocused, true)
        .background(Theme.ground)
        .ignoresSafeArea()
        .toolbar(.hidden, for: .navigationBar)
        .modifier(RequestsScreen(load: model.load))
    }

    // MARK: Header

    @ViewBuilder
    private func header(_ page: RequestTitleModel.Page) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text(page.title).font(.system(size: 80, weight: .bold)).lineLimit(2).minimumScaleFactor(0.6)
            if let year = model.year { Text(year).font(.system(size: 44)).foregroundStyle(Theme.secondary) }
        }
        if !model.meta.isEmpty {
            Text(model.meta).font(.system(size: 30)).foregroundStyle(Theme.secondary).padding(.top, 12)
        }
        if model.lead != nil { lead.padding(.top, 32).focusSection() }
        if model.movie { failure(model.requestError) }
        if let reason = page.reason {
            Text("\(Text(RequestsText.reason).bold()) \(reason)").font(.system(size: 28))
                .foregroundStyle(Theme.synopsis).padding(.top, 24)
        }
        if let overview = page.overview, !overview.isEmpty {
            Text(overview).font(.system(size: 28)).foregroundStyle(Theme.synopsis).lineLimit(4).padding(.top, 30)
        }
    }

    @ViewBuilder
    private var lead: some View {
        switch model.lead {
        case .available(let open):
            if let open {
                Button {
                    browser.open(.item(open))
                } label: {
                    Label(RequestsText.available, lucide: .check)
                }
                .buttonStyle(TVButtonStyle())
                .focused($leadFocused)
            } else {
                RequestStatusTag(.available, style: .tag, size: 30)
            }
        case .status(let status):
            RequestStatusTag(status, style: .tag, size: 30)
        case .request:
            requestButton(enabled: model.canRequest) { await model.request() }.focused($leadFocused)
        case nil:
            EmptyView()
        }
    }

    // MARK: Lists

    private var seasons: some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack(spacing: 32) {
                Text(RequestsText.seasons).font(.system(size: 34, weight: .bold))
                if model.seasonsOpen {
                    SelectAllNone(
                        canAll: model.canSelectAllSeasons, canNone: model.canSelectNoSeasons,
                        select: model.selectSeasons(all:))
                }
            }
            VStack(spacing: 12) {
                ForEach(model.seasonRows) { row in
                    ChecklistRow(
                        title: row.title, detail: row.detail, status: row.status, locked: row.locked,
                        checked: row.checked
                    ) { model.toggle(season: row.id) }
                }
            }
            if model.seasonsOpen {
                HStack(spacing: 24) {
                    requestButton(enabled: model.canRequest) { await model.request() }
                    Text(model.seasonsSummary).font(.system(size: 28)).foregroundStyle(Theme.secondary)
                }
            }
            failure(model.requestError)
        }
        .focusSection()
    }

    private func parts(_ name: String) -> some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack(spacing: 32) {
                Text(name).font(.system(size: 34, weight: .bold))
                SelectAllNone(
                    canAll: model.canSelectAllParts, canNone: model.canSelectNoParts, select: model.selectParts(all:))
            }
            VStack(spacing: 12) {
                ForEach(model.partRows) { row in
                    ChecklistRow(
                        title: row.title, mark: row.thisMovie ? RequestsText.thisMovie : nil, detail: row.year,
                        status: row.status, locked: row.locked, checked: row.checked
                    ) { model.toggle(part: row.id) }
                }
            }
            HStack(spacing: 24) {
                requestButton(enabled: model.canRequestParts) { await model.requestParts() }
                Text(model.partsSummary).font(.system(size: 28)).foregroundStyle(Theme.secondary)
            }
            failure(model.partsError)
        }
        .focusSection()
    }

    private func requestButton(enabled: Bool, _ send: @escaping () async -> Void) -> some View {
        Button {
            Task { await send() }
        } label: {
            Label(RequestsText.request, lucide: .plus)
        }
        .buttonStyle(TVButtonStyle(primary: true))
        .enabled(enabled)
    }

    @ViewBuilder
    private func failure(_ text: String?) -> some View {
        if let text { Text(text).font(.system(size: 28)).foregroundStyle(Theme.amber).padding(.top, 24) }
    }
}

/// "Select All · None", each dimmed while it would change nothing.
private struct SelectAllNone: View {
    let canAll: Bool
    let canNone: Bool
    let select: (Bool) -> Void

    var body: some View {
        HStack(spacing: 16) {
            Text(RequestsText.select).foregroundStyle(Theme.secondary)
            Button(RequestsText.all) { select(true) }
                .enabled(canAll).accessibilityLabel("\(RequestsText.select) \(RequestsText.all)")
            Text("·").foregroundStyle(Theme.secondary).accessibilityHidden(true)
            Button(RequestsText.noneSelected) { select(false) }
                .enabled(canNone).accessibilityLabel("\(RequestsText.select) \(RequestsText.noneSelected)")
        }
        .font(.system(size: 30))
        .buttonStyle(ChipStyle())
    }
}

/// A checklist row, which is a button that toggles; a locked row shows its state and takes no focus.
private struct ChecklistRow: View {
    let title: String
    var mark: String?
    let detail: String?
    let status: RequestStatus?
    let locked: Bool
    let checked: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 24) {
                LucideGlyph(checked ? .squareCheckFilled : .square, size: 34)
                    .foregroundStyle(checked ? Theme.amber : Theme.secondary)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 16) {
                        Text(title).font(.system(size: 30, weight: .semibold)).lineLimit(1)
                        if let mark { Tag(text: mark) }
                    }
                    if let detail, !detail.isEmpty {
                        Text(detail).font(.system(size: 26)).foregroundStyle(Theme.secondary)
                    }
                }
                Spacer(minLength: 0)
                if let status { RequestStatusTag(status, style: .tag, size: 24) }
            }
            .requestRow()
            .opacity(locked ? 0.75 : 1)
        }
        .buttonStyle(CardButtonStyle(scale: 1.02))
        .disabled(locked)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            [title, mark, detail, status?.label].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
        )
        .accessibilityValue(checked ? "Checked" : "Unchecked")
        .accessibilityAddTraits(.isToggle)
    }
}
