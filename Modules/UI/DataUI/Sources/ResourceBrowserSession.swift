import Meshing
import Assets
import Concurrency
import Foundation
import CoreGraphics
import Observation

package struct ResourceBrowserRequest: Equatable,Sendable {
    package let search: String
    package let category: String?
    package let page: Int
    package let models: Bool
    package init(search: String, category: String?, page: Int,models: Bool = false) {
        self.search = search
        self.category = category
        self.page = page
        self.models = models
    }
}

package struct ResourceCatalogPage: Sendable {
    package struct Category: Identifiable,Sendable {
        package let id: String
        package let count: Int
        package var name: String { id }
        package var icon: String { CreativeResourceGroup(rawValue: id)?.icon ?? "minecraft:chest" }
        package init(id: String, count: Int) {
            self.id = id
            self.count = count
        }
    }
    package static let size = 36
    package let entries: [ResourceGuide.Entry]
    package let categories: [Category]
    package let total: Int
    package let index: Int
    package var count: Int { max(1, (total + Self.size - 1) / Self.size) }

    package init(guide: ResourceGuide,kind: String?,request: ResourceBrowserRequest,accepts: @Sendable (ResourceGuide.Entry) -> Bool = { _ in true }) {
        let available = guide.entries.filter { (kind == nil || $0.kinds.contains(kind!)) && accepts($0) }
        var counts: [String: Int] = [:]
        for entry in available { for group in CreativeResourceGroup.groups(entry) { counts[group.rawValue,default: 0] += 1 } }
        categories = CreativeResourceGroup.allCases.compactMap { group in counts[group.rawValue].map { Category(id: group.rawValue,count: $0) } }
        let matches = guide.search(request.search,kind: kind,limit: guide.entries.count)
            .filter { entry in
                guard accepts(entry) else { return false }
                let groups = CreativeResourceGroup.groups(entry)
                if let category = request.category { return groups.contains { $0.rawValue == category } }
                return !groups.contains(.technical) || !request.search.isEmpty
            }
        total = matches.count
        index = min(max(0, request.page), max(0, (total - 1) / Self.size))
        entries = Array(matches.dropFirst(index * Self.size).prefix(Self.size))
    }
}

@MainActor @Observable  package final class ResourceBrowserSession {
    package var search = "" {
        didSet {
            page = 0
            if search != oldValue,!search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { category = nil }
        }
    }
    package var category: String? { didSet { page = 0 } }
    package var models = false
    package private(set) var page = 0
    package private(set) var content: ResourceCatalogPage?
    package private(set) var images: [String: CGImage] = [:]
    package private(set) var groupImages: [String: CGImage] = [:]
    package private(set) var loading = false
    package private(set) var error = ""
    package private(set) var shownRequest: ResourceBrowserRequest?
    private var guide: ResourceGuide?
    package let materials: MaterialLibrary?
    package let kind: String?
    private let worker: WorkPool
    private let waitForSearch: @Sendable () async throws -> Void
    private let accepts: @Sendable (ResourceGuide.Entry) -> Bool
    private var searchInput = ResourceSearchInput()
    private var updateID = UUID()
    package var request: ResourceBrowserRequest { .init(search: search, category: category, page: page,models: models) }
    package var isCurrent: Bool { shownRequest == request && !loading }
    package var catalogNotice: String? {
        guide?.coverage == .bundledBlocks ? "Only bundled blocks are available. Choose a Minecraft client in Settings for items, entities and effects." : nil
    }
    package var emptyMessage: String {
        category.map { "No matches in \($0)." } ?? "No matching resources in this catalog."
    }
    package var title: String {
        switch kind {
        case "block": "Choose block"
        case "item": "Choose item"
        case "entity": "Choose entity"
        default: "Choose resource"
        }
    }

    package init(materials: MaterialLibrary?,kind: String?,guide: ResourceGuide? = nil,worker: WorkPool = .inventory,
                 waitForSearch: @escaping @Sendable () async throws -> Void = { try await Task.sleep(for: RequestTiming.resourceSearch) },
                 accepts: @escaping @Sendable (ResourceGuide.Entry) -> Bool = { _ in true }) {
        self.materials = materials; self.kind = kind; self.guide = guide
        self.worker = worker; self.waitForSearch = waitForSearch
        self.accepts = accepts
    }

    package func turnPage(_ delta: Int) {
        guard isCurrent,let content else { return }
        page = min(max(0,page+delta),content.count-1)
    }

    package func update() async {
        let requested = request,materials = materials,kind = kind,guide = guide,worker = worker,accepts = accepts,id = UUID()
        let debounce = searchInput.receive(requested.search)
        updateID = id
        loading = true; error = ""
        defer { if updateID == id { loading = false } }
        do {
            if debounce { try await waitForSearch() }
            let ready = try await worker.runCancellable { check in
                let guide = try guide ?? materials?.guide ?? ResourceGuide.catalog.get()
                let content = ResourceCatalogPage(guide: guide,kind: kind,request: requested,accepts: accepts)
                var pixels: [String: RasterImage] = [:]
                var groups: [String: RasterImage] = [:]
                for category in content.categories {
                    try check()
                    if let materials,let image = try? InventoryItemIcon.image(category.icon,materials: materials) { groups[category.id] = image }
                }
                for entry in content.entries {
                    try check()
                    let iconKind = kind ?? (entry.kinds.contains("block") ? "block" : entry.kinds.contains("entity") ? "entity" : "item")
                    if let materials,let image = try? InventoryItemIcon.catalog(entry.id,kind: iconKind,materials: materials,models: requested.models) { pixels[entry.id] = image }
                }
                return (guide,content,pixels,groups)
            }
            guard updateID == id,!Task.isCancelled,request == requested else { return }
            self.guide = ready.0; content = ready.1
            images = ready.2.compactMapValues { PixelImage.rgba(Data($0.pixels),width: $0.width,height: $0.height) }
            groupImages = ready.3.compactMapValues { PixelImage.rgba(Data($0.pixels),width: $0.width,height: $0.height) }
            shownRequest = requested
        } catch {
            guard updateID == id,!Task.isCancelled,request == requested else { return }
            self.error = "Could not load resources. Try searching again."
        }
    }
}
