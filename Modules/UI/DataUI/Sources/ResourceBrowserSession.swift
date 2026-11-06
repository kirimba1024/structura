import Assets
import Concurrency
import CoreGraphics
import Foundation
import Meshing
import Observation

package enum ResourceCatalogKind: String, CaseIterable, Identifiable, Sendable {
    case block, item, entity, effect, worldEffect, player
    package var id: String { rawValue }
    package var title: String {
        switch self {
        case .block: "Blocks"
        case .item: "Items"
        case .entity: "Entities"
        case .effect: "Status effects"
        case .worldEffect: "World effects"
        case .player: "Saved players"
        }
    }
    package var symbol: String {
        switch self {
        case .block: "cube"
        case .item: "structura.items"
        case .entity: "pawprint"
        case .effect: "heart"
        case .worldEffect: "sparkles"
        case .player: "person"
        }
    }
}

package struct CatalogProfile: Identifiable, Equatable, Sendable {
    package let id: String
    package let name: String
    package let detail: String
    package init(id: String, name: String, detail: String = "") {
        self.id = id
        self.name = name
        self.detail = detail
    }
}

package enum CatalogChoice: Identifiable, Sendable {
    case resource(ResourceGuide.Entry, kind: String)
    case player(CatalogProfile)
    package var identifier: String {
        switch self {
        case .resource(let value, _): value.id
        case .player(let value): value.id
        }
    }
    package var kind: String {
        switch self {
        case .resource(_, let kind): kind
        case .player: "player"
        }
    }
    package var id: String { kind + "|" + identifier }
    package var name: String {
        switch self {
        case .resource(let value, let kind): value.name(for: kind)
        case .player(let value): value.name
        }
    }
    package var detail: String {
        switch self {
        case .resource: identifier
        case .player(let value): [value.id, value.detail].filter { !$0.isEmpty }.joined(separator: "\n")
        }
    }
    package var resource: ResourceGuide.Entry? { if case .resource(let entry, _) = self { entry } else { nil } }
}

package struct ResourceBrowserRequest: Equatable, Sendable {
    package let search: String
    package let category: String?
    package let page: Int
    package let pageSize: Int
    package let models: Bool
    package let sourceVersion: Int
    package init(search: String, category: String?, page: Int, models: Bool = false, sourceVersion: Int = 0, pageSize: Int = ResourceCatalogPage.size) {
        self.search = search
        self.category = category
        self.page = page
        self.pageSize = ResourceCatalogPage.limitedSize(pageSize)
        self.models = models
        self.sourceVersion = sourceVersion
    }
}

package struct ResourceCatalogPage: Sendable {
    package struct Category: Identifiable, Sendable {
        package let id: String
        package let count: Int
        package let name: String
        package let icon: String
        package var iconKind: String {
            switch id {
            case "structura:entities/creatures": "entity"
            case "structura:effects": "effect"
            default: "item"
            }
        }
        package init(id: String, count: Int, name: String? = nil, icon: String = "minecraft:chest") {
            self.id = id
            self.count = count
            self.name = name ?? id
            self.icon = icon
        }
    }
    package static let size = 36
    package static let maximumSize = 256
    package static func limitedSize(_ size: Int) -> Int { min(maximumSize, max(1, size)) }
    package let entries: [ResourceGuide.Entry]
    package let choices: [CatalogChoice]
    package let kind: String?
    package let categories: [Category]
    package let total: Int
    package let index: Int
    package let pageSize: Int
    package let missingModTabs: Bool
    package var count: Int { max(1, (total + pageSize - 1) / pageSize) }

    package init(
        guide: ResourceGuide, kind: String?, request: ResourceBrowserRequest,
        catalog: CreativeCatalog? = try? CreativeCatalog.bundled(version: MinecraftClient.preferredVersion),
        accepts: @Sendable (ResourceGuide.Entry) -> Bool = { _ in true }
    ) {
        let catalog = ResourceCatalogIndex(guide: guide, kind: kind, catalog: catalog, accepts: accepts)
        self.init(catalog: catalog, results: catalog.search(request.search, category: request.category), page: request.page, size: request.pageSize)
    }

    package init(catalog: ResourceCatalogIndex, results: ResourceCatalogIndex.Results, page: Int, size: Int = ResourceCatalogPage.size) {
        missingModTabs = catalog.missingModTabs
        categories = catalog.tabs.map { Category(id: $0.id, count: $0.entries.count, name: $0.name, icon: $0.icon) }
        let matches = results.entries
        pageSize = Self.limitedSize(size)
        total = matches.count
        index = min(max(0, page), max(0, (total - 1) / pageSize))
        entries = Array(matches.dropFirst(index * pageSize).prefix(pageSize))
        let resolvedKind = results.kind
        self.kind = resolvedKind
        choices = entries.map { entry in
            let exactKinds = entry.kinds(named: results.search)
            let exactKind = exactKinds.count == 1 ? exactKinds.first : nil
            let contextKind = resolvedKind.flatMap { entry.kinds.contains($0) ? $0 : nil }
            return .resource(
                entry,
                kind: contextKind ?? exactKind
                    ?? (entry.kinds.contains("block")
                        ? "block" : entry.kinds.contains("entity") ? "entity" : entry.kinds.contains("effect") ? "effect" : "item"))
        }
    }

    package init(profiles: [CatalogProfile], request: ResourceBrowserRequest) {
        let words = request.search.split(whereSeparator: \.isWhitespace).map(String.init)
        let matches = profiles.filter { profile in words.allSatisfy { (profile.name + " " + profile.id).localizedCaseInsensitiveContains($0) } }
        pageSize = request.pageSize
        total = matches.count
        index = min(max(0, request.page), max(0, (total - 1) / pageSize))
        entries = []
        categories = []
        missingModTabs = false
        kind = "player"
        choices = matches.dropFirst(index * pageSize).prefix(pageSize).map(CatalogChoice.player)
    }
}

@MainActor @Observable package final class ResourceBrowserSession {
    package var search = "" {
        didSet {
            page = 0
            if search != oldValue, !search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { category = nil }
        }
    }
    package var category: String? { didSet { page = 0 } }
    package var models = false
    package private(set) var page = 0
    package private(set) var pageSize = ResourceCatalogPage.size
    package private(set) var content: ResourceCatalogPage?
    package private(set) var images: [String: CGImage] = [:]
    package private(set) var groupImages: [String: CGImage] = [:]
    package private(set) var loading = false
    package private(set) var error = ""
    package private(set) var shownRequest: ResourceBrowserRequest?
    package var profiles: [CatalogProfile] = [] {
        didSet {
            if profiles != oldValue {
                sourceVersion &+= 1
                page = 0
            }
        }
    }
    package var profileNotice: String?
    private var sourceVersion = 0
    private var guide: ResourceGuide?
    private var catalog: ResourceCatalogIndex?
    private var results: ResourceCatalogIndex.Results?
    private let fallbackGuide: (@Sendable () throws -> ResourceGuide)?
    package let materials: MaterialLibrary?
    package let kind: String?
    private let worker: WorkPool
    private let waitForSearch: @Sendable () async throws -> Void
    private let accepts: @Sendable (ResourceGuide.Entry) -> Bool
    private var searchInput = ResourceSearchInput()
    private var updateID = UUID()
    package var request: ResourceBrowserRequest {
        .init(search: search, category: category, page: page, models: models, sourceVersion: sourceVersion, pageSize: pageSize)
    }
    package var isCurrent: Bool { shownRequest == request && !loading }
    package var catalogNotice: String? {
        if kind == "player" { return profileNotice }
        if guide?.coverage == .bundledWiki { return "Offline reference. Choose a Minecraft client in Settings for previews." }
        if guide?.coverage == .bundledBlocks {
            return "Only bundled blocks are available. Choose a Minecraft client in Settings for items, entities and effects."
        }
        if materials != nil, materials?.creativeCatalog == nil {
            return "Creative categories are not available for this client. All resources remain searchable."
        }
        if content?.missingModTabs == true {
            return "Some mod resources have no Creative tab data for this profile. They remain available in Other resources and Search."
        }
        return nil
    }
    package var categoryName: String {
        category.flatMap { id in content?.categories.first { $0.id == id || $0.name == id }?.name } ?? category ?? "All resources"
    }
    package var emptyMessage: String {
        kind == "player" ? "No matching saved players." : category == nil ? "No matching resources in this catalog." : "No matches in \(categoryName)."
    }
    package var title: String {
        switch kind {
        case "block": "Choose block"
        case "item": "Choose item"
        case "entity": "Choose entity"
        case "effect": "Choose status effect"
        case "player": "Choose saved player"
        default: "Choose resource"
        }
    }

    package init(
        materials: MaterialLibrary?, kind: String?, guide: ResourceGuide? = nil, fallbackGuide: (@Sendable () throws -> ResourceGuide)? = nil,
        worker: WorkPool = .inventory,
        waitForSearch: @escaping @Sendable () async throws -> Void = { try await Task.sleep(for: RequestTiming.resourceSearch) },
        accepts: @escaping @Sendable (ResourceGuide.Entry) -> Bool = { _ in true }
    ) {
        self.materials = materials
        self.kind = kind
        self.guide = guide
        self.fallbackGuide = fallbackGuide
        self.worker = worker
        self.waitForSearch = waitForSearch
        self.accepts = accepts
    }

    package func turnPage(_ delta: Int) {
        guard isCurrent, let content else { return }
        page = min(max(0, page + delta), content.count - 1)
    }

    package func resizePage(to size: Int) {
        let size = ResourceCatalogPage.limitedSize(size)
        guard size != pageSize else { return }
        let offset = page * pageSize
        pageSize = size
        page = offset / size
    }

    package func update() async {
        let requested = request
        let materials = materials
        let kind = kind
        let guide = guide
        let fallbackGuide = fallbackGuide
        let worker = worker
        let accepts = accepts
        let profiles = profiles
        let id = UUID()
        let catalog = catalog
        let results = results
        let debounce = searchInput.receive(requested.search)
        updateID = id
        loading = true
        error = ""
        defer { if updateID == id { loading = false } }
        do {
            if debounce { try await waitForSearch() }
            let ready = try await worker.runCancellable { check in
                let guide = kind == "player" ? nil : try guide ?? materials?.guide ?? (materials == nil ? fallbackGuide?() : nil) ?? ResourceGuide.catalog.get()
                try check()
                let prepared: ResourceCatalogIndex?
                if let catalog {
                    prepared = catalog
                } else if let guide {
                    let profile = try materials == nil ? CreativeCatalog.bundled(version: MinecraftClient.preferredVersion) : materials?.creativeCatalog
                    prepared = ResourceCatalogIndex(guide: guide, kind: kind, catalog: profile, accepts: accepts)
                } else {
                    prepared = nil
                }
                let matches =
                    results?.search == requested.search && results?.category == requested.category
                    ? results : prepared?.search(requested.search, category: requested.category)
                let content =
                    prepared.flatMap { prepared in
                        matches.map { ResourceCatalogPage(catalog: prepared, results: $0, page: requested.page, size: requested.pageSize) }
                    }
                    ?? ResourceCatalogPage(profiles: profiles, request: requested)
                var pixels: [String: RasterImage] = [:]
                var groups: [String: RasterImage] = [:]
                for category in content.categories where catalog == nil {
                    try check()
                    if let materials, let image = try? InventoryItemIcon.catalog(category.icon, kind: category.iconKind, materials: materials) {
                        groups[category.id] = image
                    }
                }
                for choice in content.choices where choice.kind != "player" {
                    try check()
                    if let materials,
                        let image = try? InventoryItemIcon.catalog(choice.identifier, kind: choice.kind, materials: materials, models: requested.models)
                    {
                        pixels[choice.identifier] = image
                    }
                }
                return (guide, prepared, matches, content, pixels, groups)
            }
            guard updateID == id, !Task.isCancelled, request == requested else { return }
            self.guide = ready.0
            self.catalog = ready.1
            self.results = ready.2
            content = ready.3
            images = ready.4.compactMapValues { PixelImage.rgba(Data($0.pixels), width: $0.width, height: $0.height) }
            if catalog == nil { groupImages = ready.5.compactMapValues { PixelImage.rgba(Data($0.pixels), width: $0.width, height: $0.height) } }
            shownRequest = requested
        } catch {
            guard updateID == id, !Task.isCancelled, request == requested else { return }
            self.error = "Could not load resources. Try searching again."
        }
    }
}
