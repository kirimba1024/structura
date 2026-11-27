import Analysis
import Assets
import Concurrency
import CoreGraphics
import Foundation
import Meshing
import Minecraft
import Observation
import WorldModel

package enum ResourceCatalogKind: String, CaseIterable, Identifiable, Sendable {
    case block, item, entity, effect, worldEffect, player
    package var id: String { rawValue }
    package var title: String {
        switch self {
        case .block: "Blocks"
        case .item: "Items"
        case .entity: "Creatures"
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
    package let page: Int
    package let pageSize: Int
    package let offset: Int?
    package let models: Bool
    package let sourceVersion: Int
    package init(search: String, page: Int, models: Bool = false, sourceVersion: Int = 0, pageSize: Int = ResourceCatalogPage.size, offset: Int? = nil) {
        self.search = search
        self.page = page
        self.pageSize = ResourceCatalogPage.limitedSize(pageSize)
        self.offset = offset
        self.models = models
        self.sourceVersion = sourceVersion
    }
}

package struct ResourceCatalogPage: Sendable {
    package static let size = 36
    package static let maximumSize = 256
    package static func limitedSize(_ size: Int) -> Int { min(maximumSize, max(1, size)) }
    package let entries: [ResourceGuide.Entry]
    package let choices: [CatalogChoice]
    package let kind: String?
    package let total: Int
    package let index: Int
    package let offset: Int
    package let pageSize: Int
    package var count: Int { max(1, (total + pageSize - 1) / pageSize) }

    package init(
        guide: ResourceGuide, kind: String?, request: ResourceBrowserRequest,
        catalog: CreativeCatalog? = try? CreativeCatalog.bundled(version: MinecraftClient.preferredVersion),
        accepts: @Sendable (ResourceGuide.Entry) -> Bool = { _ in true }
    ) {
        let catalog = ResourceCatalogIndex(guide: guide, kind: kind, catalog: catalog, accepts: accepts)
        self.init(results: catalog.search(request.search), page: request.page, size: request.pageSize, offset: request.offset)
    }

    package init(results: ResourceCatalogIndex.Results, page: Int, size: Int = ResourceCatalogPage.size, offset: Int? = nil) {
        let matches = results.entries
        pageSize = Self.limitedSize(size)
        total = matches.count
        index = min(max(0, page), max(0, (total - 1) / pageSize))
        if let offset { self.offset = min(max(0, offset), max(0, total - 1)) } else { self.offset = index * pageSize }
        entries = Array(matches.dropFirst(self.offset).prefix(pageSize))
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
        if let requested = request.offset { offset = min(max(0, requested), max(0, total - 1)) } else { offset = index * pageSize }
        entries = []
        kind = "player"
        choices = matches.dropFirst(offset).prefix(pageSize).map(CatalogChoice.player)
    }
}

@MainActor @Observable package final class ResourceBrowserSession {
    package struct Navigation: Equatable {
        let search: String
        let offset: Int
        let models: Bool
        package var estimatedBytes: Int { 512 + search.utf8.count * 2 }
    }
    package var navigation: Navigation { Navigation(search: search, offset: navigationOffset, models: models) }
    package func restoreNavigation(_ value: Navigation) {
        search = value.search
        navigationOffset = value.offset
        page = value.offset / pageSize
        models = value.models
    }
    package var search = "" {
        didSet {
            page = 0
            navigationOffset = 0
        }
    }
    package var models = false
    package private(set) var page = 0
    private var navigationOffset = 0
    package private(set) var pageSize = ResourceCatalogPage.size
    package private(set) var content: ResourceCatalogPage?
    package private(set) var images: [String: CGImage] = [:]
    package private(set) var imageProblems: [String: String] = [:]
    package private(set) var loading = false
    package private(set) var error = ""
    package private(set) var shownRequest: ResourceBrowserRequest?
    package var profiles: [CatalogProfile] = [] {
        didSet {
            if profiles != oldValue {
                sourceVersion &+= 1
                page = 0
                navigationOffset = 0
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
        .init(search: search, page: page, models: models, sourceVersion: sourceVersion, pageSize: pageSize, offset: navigationOffset)
    }
    package var isCurrent: Bool { shownRequest == request && !loading }
    package var catalogNotice: String? {
        if kind == "player" { return profileNotice }
        if guide?.coverage == .bundledWiki { return "Offline reference. Choose a Minecraft client in Settings for previews." }
        if guide?.coverage == .bundledBlocks {
            return "Only bundled blocks are available. Choose a Minecraft client in Settings for items, entities and effects."
        }
        return nil
    }
    package var emptyMessage: String {
        kind == "player" ? "No matching saved players." : "No matching resources in this catalog."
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
        guard delta < 0 ? content.offset > 0 : delta > 0 && content.offset + pageSize < content.total else { return }
        let movement = min(content.count, max(-content.count, delta)) * pageSize
        navigationOffset = min(max(0, content.offset + movement), max(0, (content.total - 1) / pageSize * pageSize))
        page = navigationOffset / pageSize
    }

    package func resizePage(to size: Int) {
        let size = ResourceCatalogPage.limitedSize(size)
        guard size != pageSize else { return }
        let offset = navigationOffset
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
        shownRequest = nil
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
                let matches = results?.search == requested.search ? results : prepared?.search(requested.search)
                let content =
                    matches.map { ResourceCatalogPage(results: $0, page: requested.page, size: requested.pageSize, offset: requested.offset) }
                    ?? ResourceCatalogPage(profiles: profiles, request: requested)
                var pixels: [String: Result<RasterImage?, Error>] = [:]
                for choice in content.choices where choice.kind != "player" {
                    try check()
                    if let materials {
                        do {
                            pixels[choice.id] = .success(
                                try ResourcePreview.catalog(
                                    choice.identifier, kind: choice.kind, materials: materials, dataVersion: MinecraftTarget.dataVersion,
                                    models: requested.models))
                        } catch is CancellationError {
                            throw CancellationError()
                        } catch {
                            pixels[choice.id] = .failure(error)
                        }
                    }
                }
                return (guide, prepared, matches, content, pixels)
            }
            guard updateID == id, !Task.isCancelled, request == requested else { return }
            self.guide = ready.0
            self.catalog = ready.1
            self.results = ready.2
            content = ready.3
            var images: [String: CGImage] = [:]
            var problems: [String: String] = [:]
            for choice in ready.3.choices {
                guard let result = ready.4[choice.id] else { continue }
                do {
                    guard let pixels = try result.get() else { continue }
                    guard let image = PixelImage.rgba(Data(pixels.pixels), width: pixels.width, height: pixels.height) else {
                        throw WorldError.invalid("The preview has invalid image data")
                    }
                    images[choice.identifier] = image
                } catch {
                    problems[choice.id] = error.localizedDescription
                }
            }
            self.images = images
            imageProblems = problems
            shownRequest = requested
        } catch is CancellationError {} catch {
            guard updateID == id, !Task.isCancelled, request == requested else { return }
            self.error = "Could not load resources. Try searching again."
        }
    }
}
