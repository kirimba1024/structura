import AppKit
import Assets
import Concurrency
import DataUI
import Document
import Editing
import Observation
import PixelUI
import SwiftUI

@MainActor @Observable final class WikiSession {
    fileprivate struct Page: Equatable, Sendable {
        var id: String?
        var title: String?
        var kind: String?
        var articleID: String?
        var offset: CGFloat = 0
        var referencePage = 0
    }
    private var current = Page()
    private(set) var pageID = UUID()
    var entryID: String? { current.id }
    var entryKind: String? { current.kind }
    var selectedTitle: String? { current.title }
    var missingArticleDescription: String { "No local Wiki article is available for " + (selectedTitle ?? "this resource") + "." }
    var scrollOffset: CGFloat {
        get { current.offset }
        set { current.offset = max(0, newValue) }
    }
    private(set) var index: ResourceBrowserSession?
    private(set) var library: WikiLibrary?
    private(set) var article: WikiLibrary.Page?
    private(set) var alternatives: [WikiManifest.Record] = []
    var referencePage: ListPage { ListPage(index: current.referencePage, total: alternatives.count, size: 6) }
    var alternativeNames: [WikiSchema.Resource: String] {
        let matching = Dictionary(grouping: alternatives, by: \.name)
        return Dictionary(
            uniqueKeysWithValues: alternatives.map { record in
                let name = matching[record.name, default: []].count > 1 ? ObjectNames.display(record.resourceID) : record.name
                return (record.bookResource, name)
            })
    }
    private(set) var loading = false
    private(set) var failure = ""
    private var retired = false
    private var loadID = UUID()
    private var history: [Page] = []
    struct Navigation: Equatable {
        fileprivate let current: Page
        fileprivate let history: [Page]
    }
    var navigation: Navigation {
        func fixed(_ value: Page) -> Page {
            var value = value
            value.offset = 0
            return value
        }
        return Navigation(current: fixed(current), history: history.map(fixed))
    }
    func restoreNavigation(_ value: Navigation) {
        current = value.current
        history = value.history
        invalidate()
    }
    var canGoBack: Bool { !history.isEmpty }

    func prepareIndex(materials: MaterialLibrary?) {
        guard !retired, index == nil || index?.materials?.identity != materials?.identity else { return }
        index = ResourceBrowserSession(materials: materials, kind: nil, fallbackGuide: { try WikiLibrary.referenceGuide.get() })
    }

    func open(_ entry: ResourceGuide.Entry) {
        open(
            .resource(
                entry,
                kind: entry.kinds.contains("block") ? "block" : entry.kinds.contains("entity") ? "entity" : entry.kinds.contains("effect") ? "effect" : "item"))
    }

    func open(_ choice: CatalogChoice) {
        guard let entry = choice.resource else { return }
        navigate(to: Page(id: entry.id, title: choice.name, kind: choice.kind))
    }

    func open(title: String, guide: ResourceGuide?) {
        if let resource = WikiArticle.resource(for: title) {
            navigate(
                to: Page(
                    id: resource.resourceID, title: guide?.entry(resource.resourceID)?.name(for: resource.kind.rawValue) ?? title, kind: resource.kind.rawValue)
            )
            return
        }
        let target = title.replacingOccurrences(of: "_", with: " ").lowercased()
        let entries =
            guide?.entries.filter { entry in
                ([entry.name] + Array(entry.kindNames.values) + entry.aliases).contains { $0.lowercased() == target }
            } ?? []
        if entries.count == 1, let entry = entries.first {
            let kinds = entry.kinds(named: title).sorted()
            if kinds.count == 1, let kind = kinds.first {
                open(.resource(entry, kind: kind))
                return
            }
            if Set(kinds).isSubset(of: ["block", "item"]) {
                open(entry)
                return
            }
        }
        navigate(to: Page(title: title))
    }

    func open(articleID: String) {
        navigate(to: Page(title: library?.title(for: articleID) ?? articleID, articleID: articleID))
    }

    func open(_ record: WikiManifest.Record) {
        navigate(to: Page(id: record.resourceID, title: record.name, kind: record.bookResource.kind.rawValue))
    }

    func open(_ resource: WikiSchema.Resource) {
        navigate(
            to: Page(
                id: resource.resourceID, title: library?.manifest.record(resource)?.name ?? ObjectNames.display(resource.resourceID),
                kind: resource.kind.rawValue))
    }

    func showIndex() {
        history = []
        current = Page()
        invalidate()
    }

    @discardableResult func goBack() -> Bool {
        guard let previous = history.popLast() else { return false }
        current = previous
        invalidate()
        return true
    }

    func showReferencePage(_ index: Int) {
        current.referencePage = ListPage(index: index, total: alternatives.count, size: referencePage.size).index
    }

    private func navigate(to page: Page) {
        var comparison = current
        comparison.offset = 0
        comparison.referencePage = 0
        guard comparison != page else { return }
        history.append(current)
        if history.count > 64 { history.removeFirst(history.count - 64) }
        current = page
        invalidate()
    }

    private func invalidate() {
        pageID = UUID()
        loadID = UUID()
        article = nil
        alternatives = []
        failure = ""
        loading = selectedTitle != nil
    }

    func reset() {
        retired = false
        current = Page()
        invalidate()
        library = nil
        index = nil
        history = []
    }
    func retire() {
        reset()
        retired = true
    }

    func load(materials: MaterialLibrary?, worker: WorkPool = .inventory) async {
        guard !retired else { return }
        let ticket = pageID
        let request = UUID()
        let target = current
        loadID = request
        let version = materials?.objects?.version ?? materials?.creativeCatalog?.version ?? (materials == nil ? WikiLibrary.referenceVersion : "")
        loading = selectedTitle != nil
        failure = ""
        defer { if pageID == ticket, loadID == request { loading = false } }
        do {
            let ready = try await worker.runCancellable { check -> (WikiLibrary?, WikiLibrary.Page?, Page, [WikiManifest.Record]) in
                try check()
                guard let library = try WikiLibrary.bundled(clientVersion: version) else { return (nil, nil, target, []) }
                var resolved = target
                if resolved.title != nil, resolved.id == nil, resolved.articleID == nil {
                    let title = resolved.title!.replacingOccurrences(of: "_", with: " ").lowercased()
                    if let topic = library.manifest.header.topics.first(where: { $0.title.lowercased() == title }) {
                        resolved.articleID = topic.articleID
                    } else {
                        let records = library.manifest.bookTargets(resolved.title!)
                        if records.count > 1 { return (library, nil, resolved, records) }
                        if let record = records.first {
                            resolved.id = record.resourceID
                            resolved.title = record.name
                            resolved.kind = record.bookResource.kind.rawValue
                        }
                    }
                }
                if let articleID = resolved.articleID, resolved.id == nil,
                    !library.manifest.header.topics.contains(where: { $0.articleID == articleID }),
                    let record = library.manifest.records.first(where: { $0.articleID == articleID })
                {
                    resolved.id = record.resourceID
                    resolved.title = record.name
                    resolved.kind = record.bookResource.kind.rawValue
                }
                let page: WikiLibrary.Page?
                if let id = resolved.id, let kind = resolved.kind.flatMap(WikiSchema.Kind.init(rawValue:)) {
                    page = try library.page(resource: .init(resourceID: id, kind: kind), check: check)
                } else if let id = resolved.articleID {
                    page = try library.page(articleID: id, check: check)
                } else {
                    page = nil
                }
                return (library, page, resolved, [])
            }
            guard !Task.isCancelled, !retired, pageID == ticket, loadID == request else { return }
            library = ready.0
            article = ready.1
            current = ready.2
            alternatives = ready.3
        } catch is CancellationError {} catch {
            guard !Task.isCancelled, !retired, pageID == ticket, loadID == request else { return }
            article = nil
            alternatives = []
            failure = error.localizedDescription
        }
    }

    func webURL(in guide: ResourceGuide?) -> URL? {
        guard let selectedTitle else { return nil }
        if let entryID, !entryID.hasPrefix("minecraft:") { return nil }
        let resource: WikiSchema.Resource?
        if let entryID, let kind = entryKind.flatMap(WikiSchema.Kind.init(rawValue:)) {
            resource = .init(resourceID: entryID, kind: kind)
        } else {
            resource = nil
        }
        return WikiArticle.source(article?.name ?? selectedTitle, resource: resource)
    }

    func browse(guide: ResourceGuide?, open: (URL) -> Void) {
        if let url = webURL(in: guide) { open(url) }
    }
}

extension DocumentSession {
    var wikiUnavailable: String? {
        if commandContext == .jigsaw { return "Return to a document or the main menu to open Wiki" }
        if closing || exit.busy || application.resourcesChanging || openingStage != nil { return "Wait for the current operation to finish" }
        if sheet != nil { return "Close the current dialog first" }
        if let restriction = workshop.documentCommandRestriction { return restriction }
        if editing?.busy == true || editing?.fileBusy == true { return "Wait for the current document operation to finish" }
        return nil
    }

    func openWiki(_ identifier: String? = nil) {
        guard wikiUnavailable == nil else { return }
        if toolWorkspace != .wiki {
            openTools(.wiki)
        }
        if let identifier, let entry = editing?.exportMaterials?.guide?.entry(identifier) { wiki.open(entry) }
    }

    func openWiki(_ resource: WikiSchema.Resource) {
        guard wikiUnavailable == nil else { return }
        openWiki()
        wiki.open(resource)
    }

    @discardableResult func openWikiURL(_ url: URL) -> Bool {
        guard let title = WikiArticle.title(from: url) else { return false }
        guard wikiUnavailable == nil else {
            editing?.statusModel.showActionError("Wait for the current operation before opening Wiki")
            return true
        }
        openWiki()
        wiki.open(title: title, guide: editing?.exportMaterials?.guide)
        return true
    }
}

struct WikiWorkspace: View {
    @Bindable var session: DocumentSession
    let editing: EditingSession?
    let height: CGFloat
    var lootWorker: WorkPool = .inventory
    @Environment(\.workspaceToolRailActive) private var toolRailActive
    private struct Request: Equatable {
        let page: UUID
        let materials: UUID?
    }

    private var entry: ResourceGuide.Entry? { editing?.exportMaterials?.guide?.entry(session.wiki.entryID ?? "") }

    var body: some View {
        @Bindable var wiki = session.wiki
        let headerHeight = Appearance.controlHeight + Appearance.grid * 2
        let footerHeight = Appearance.statusHeight
        VStack(alignment: .leading, spacing: 0) {
            if !toolRailActive, let editing { PointerTools(editing: editing, session: session).buttons.padding(.horizontal, 8).padding(.vertical, 4) }
            HStack(spacing: 4) {
                Text("Wiki").font(Appearance.note).frame(maxWidth: .infinity, alignment: .leading)
                IconActionButton("list.bullet", title: "Wiki index", detail: "Browse the local resource reference.") { wiki.showIndex() }
                IconActionButton(
                    "arrow.up.right.square", title: "Open current wiki article on the web",
                    detail: "Open Minecraft Wiki in the browser for more details and current information.",
                    disabledReason: wiki.webURL(in: editing?.exportMaterials?.guide) == nil ? "Choose a resource with a wiki article first" : nil
                ) {
                    wiki.browse(guide: editing?.exportMaterials?.guide) { NSWorkspace.shared.open($0) }
                }
                IconActionButton(
                    CommandIcon.back.symbol, title: "Back · Esc", detail: "Return to the previous local reference or resource index.",
                    disabledReason: wiki.canGoBack ? nil : "Already at the Wiki index. Esc returns to the scene."
                ) { wiki.goBack() }
                IconActionButton(CommandIcon.cancel.symbol, title: "Close Wiki", detail: "Return to the scene, keeping the reference and its index position.") {
                    session.closeToolControls()
                }
            }.padding(8)
            if wiki.selectedTitle == nil {
                if let browser = wiki.index {
                    ResourceBrowser(
                        browser: browser, selected: "", showsHeader: false, embedded: true, showsNames: true, allows3DPreviews: false, choose: { wiki.open($0) }
                    )
                } else {
                    Text("Loading local resources…").font(Appearance.note).padding(8).frame(maxHeight: .infinity, alignment: .topLeading)
                }
            } else {
                if wiki.loading {
                    ProgressView("Opening local article…").font(Appearance.note).padding(8)
                } else {
                    WikiReadingView(
                        wiki: wiki, session: session, entry: entry, materials: editing?.exportMaterials, lootWorker: lootWorker,
                        maximumHeight: max(44, height - headerHeight - footerHeight - (toolRailActive ? 0 : headerHeight + Appearance.grid * 2))
                    ).id(wiki.pageID)
                }
            }
            Text(
                wiki.article.map {
                    "Java " + $0.article.appliesTo.clientVersions.joined(separator: ", ")
                        + ($0.article.provenance.editorialState == .accepted ? " · Local Wiki" : " · Editorial review pending")
                }
                    ?? (wiki.library != nil ? "Java " + WikiLibrary.referenceVersion + " · Local Wiki" : "Local reference")
            ).font(Appearance.note).foregroundStyle(Appearance.secondaryInk)
                .padding(.horizontal, 8).frame(height: footerHeight)
        }.frame(width: Appearance.panelWidth, height: wiki.selectedTitle == nil ? height : nil, alignment: .topLeading).background(Appearance.paper)
            .task(id: editing?.exportMaterials?.identity) { wiki.prepareIndex(materials: editing?.exportMaterials) }
            .task(id: Request(page: wiki.pageID, materials: editing?.exportMaterials?.identity)) { await wiki.load(materials: editing?.exportMaterials) }
            .onChange(of: wiki.failure) { _, message in if !message.isEmpty { session.issues.report("Wiki: " + message, code: "wiki.content") } }
    }
}

private struct WikiReadingView: View {
    @Bindable var wiki: WikiSession
    let session: DocumentSession
    let entry: ResourceGuide.Entry?
    let materials: MaterialLibrary?
    let lootWorker: WorkPool
    let maximumHeight: CGFloat
    @State private var position: ScrollPosition
    @State private var pendingOffset: CGFloat?
    @State private var geometry: Geometry?
    @State private var settledHeight: CGFloat?
    private let ticket: UUID
    private struct Geometry: Equatable {
        let offset: CGFloat
        let viewport: CGFloat
        let content: CGFloat
        let maximum: CGFloat
    }

    init(wiki: WikiSession, session: DocumentSession, entry: ResourceGuide.Entry?, materials: MaterialLibrary?, lootWorker: WorkPool, maximumHeight: CGFloat) {
        self.wiki = wiki
        self.session = session
        self.entry = entry
        self.materials = materials
        self.lootWorker = lootWorker
        self.maximumHeight = maximumHeight
        ticket = wiki.pageID
        _position = State(initialValue: ScrollPosition(y: 0))
        _pendingOffset = State(initialValue: wiki.scrollOffset)
    }

    var body: some View {
        ContentSizedScrollView(maximumHeight: maximumHeight, position: $position) {
            VStack(alignment: .leading, spacing: 12) {
                if !wiki.failure.isEmpty {
                    Text("Wiki content unavailable: " + wiki.failure).font(Appearance.note).fixedSize(horizontal: false, vertical: true)
                } else if let page = wiki.article, let library = wiki.library {
                    WikiArticleCard(
                        page: page, library: library, materials: materials,
                        open: { wiki.open(articleID: $0) }, openResource: { wiki.open($0) },
                        modelPreview: page.preview.presentation == .model
                            ? AnyView(WikiModelPreview(session: session, preview: page.preview, materials: materials)) : nil,
                        supplement: page.resource.map { resource in
                            AnyView(
                                WikiResourceFacts(
                                    resource: resource, library: library, materials: materials, open: { wiki.open($0) }, failed: { session.issues.report($0) },
                                    worker: lootWorker))
                        })
                } else if !wiki.alternatives.isEmpty {
                    let page = wiki.referencePage
                    let names = wiki.alternativeNames
                    Text("Choose a reference").font(Appearance.body)
                    VStack(alignment: .leading, spacing: Appearance.grid) {
                        ForEach(wiki.alternatives[page.rows], id: \.bookResource) { record in
                            let resource = record.bookResource
                            let title = (names[resource] ?? record.name) + " · " + resource.kind.rawValue
                            Button {
                                guard wiki.pageID == ticket else { return }
                                wiki.open(record)
                            } label: {
                                Text(title).font(Appearance.note).frame(maxWidth: .infinity, alignment: .leading)
                            }.buttonStyle(PixelButtonStyle(expands: true))
                                .hoverHint(title + "\n" + resource.resourceID).accessibilityHint(resource.resourceID)
                        }
                        ListPageControls(page, subject: "references") { index in
                            guard wiki.pageID == ticket else { return }
                            wiki.showReferencePage(index)
                            position.scrollTo(y: 0)
                        }
                    }
                } else if let entry {
                    WikiLocalReference(entry: entry, kind: wiki.entryKind, materials: materials, supportsPreparedWiki: wiki.library != nil)
                } else {
                    Text(wiki.missingArticleDescription).font(Appearance.note).fixedSize(horizontal: false, vertical: true)
                }
            }.padding(8).frame(maxWidth: .infinity, alignment: .leading)
                .background {
                    GeometryReader { content in
                        Color.clear.preference(key: WikiReaderLayout.self, value: .init(height: content.size.height))
                    }
                }
        }
        .onPreferenceChange(WikiReaderLayout.self) { layout in
            let kind = wiki.article?.resource?.kind
            let hasLoot = kind == .block || kind == .entity
            settledHeight = hasLoot && layout.lootPending != false ? nil : layout.height
            if let geometry, pendingOffset != nil { updateScroll(geometry) }
        }
        .onScrollGeometryChange(for: Geometry.self) { geometry in
            Geometry(
                offset: max(0, geometry.contentOffset.y + geometry.contentInsets.top), viewport: geometry.containerSize.height,
                content: geometry.contentSize.height,
                maximum: max(0, geometry.contentSize.height - geometry.containerSize.height + geometry.contentInsets.top + geometry.contentInsets.bottom))
        } action: { _, geometry in
            self.geometry = geometry
            updateScroll(geometry)
        }
    }

    private func updateScroll(_ geometry: Geometry) {
        guard wiki.pageID == ticket, !wiki.loading, geometry.viewport > 1, geometry.content > 1 else { return }
        if let pendingOffset {
            if pendingOffset > geometry.maximum + 1 {
                guard let settledHeight, abs(geometry.content - settledHeight) < 1 else { return }
            }
            let target = min(pendingOffset, geometry.maximum)
            if abs(geometry.offset - target) < 1 {
                self.pendingOffset = nil
                wiki.scrollOffset = target
            } else {
                position.scrollTo(y: target)
            }
        } else {
            wiki.scrollOffset = geometry.offset
        }
    }
}

struct WikiReaderLayout: PreferenceKey {
    struct Value: Equatable {
        var height: CGFloat?
        var lootPending: Bool?
    }
    static let defaultValue = Value()
    static func reduce(value: inout Value, nextValue: () -> Value) {
        let next = nextValue()
        if let height = next.height { value.height = height }
        if let pending = next.lootPending { value.lootPending = pending }
    }
}

private struct WikiLocalReference: View {
    let entry: ResourceGuide.Entry
    let kind: String?
    let materials: MaterialLibrary?
    let supportsPreparedWiki: Bool
    @State private var preview = CatalogPreview()

    private var reference: ResourceGuide.Entry {
        let compatible = supportsPreparedWiki && (entry.kinds.isSubset(of: ["block", "item"]) || entry.kinds.count == 1)
        let missing =
            supportsPreparedWiki
            ? "There is no prepared local article for this resource type."
            : "Prepared articles are available for Java " + WikiLibrary.referenceVersion + ". This client has no prepared Wiki set."
        return ResourceGuide.Entry(
            id: entry.id, name: entry.name(for: kind ?? ""), kinds: entry.kinds,
            description: !compatible
                ? missing
                : entry.description.isEmpty ? entry.groupDescription ?? "There is no detailed local reference for this resource." : entry.description,
            tags: [], properties: [:], facts: compatible ? Array(entry.facts.prefix(6)) : [], source: compatible ? entry.source : nil)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(reference.name).font(Appearance.body).fixedSize(horizontal: false, vertical: true).hoverHint(entry.id)
            HStack(alignment: .top, spacing: 8) {
                ResourceReferencePreview(entry: reference, materials: materials, preview: preview, kind: kind)
                Text(reference.description).font(Appearance.note).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            ResourceFactsCard(facts: reference.facts)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
