import Foundation
import CoreGraphics
import Observation

struct ResourceBrowserRequest: Equatable,Sendable {
    let search: String
    let category: String?
    let page: Int
}

struct ResourceCatalogPage: Sendable {
    struct Category: Identifiable,Sendable {
        let id: String
        let count: Int
        var name: String { id.minecraftPath.replacingOccurrences(of: "_",with: " ").capitalized }
    }
    static let size = 36
    let entries: [ResourceGuide.Entry]
    let categories: [Category]
    let total: Int
    let index: Int
    var count: Int { max(1,(total+Self.size-1)/Self.size) }

    init(guide: ResourceGuide,kind: String?,request: ResourceBrowserRequest) {
        let available = guide.entries.filter { kind == nil || $0.kinds.contains(kind!) }
        var counts: [String: Int] = [:]
        for entry in available {
            for tag in entry.tags where !tag.minecraftPath.contains("/") { counts[tag,default: 0] += 1 }
        }
        categories = counts.map { Category(id: $0.key,count: $0.value) }.sorted { ($0.name,$0.id) < ($1.name,$1.id) }
        let matches = guide.search(request.search,kind: kind,limit: guide.entries.count)
            .filter { request.category == nil || $0.tags.contains(request.category!) }
        total = matches.count
        index = min(max(0,request.page),max(0,(total-1)/Self.size))
        entries = Array(matches.dropFirst(index*Self.size).prefix(Self.size))
    }
}

@MainActor @Observable final class ResourceBrowserSession {
    var search = "" { didSet { page = 0 } }
    var category: String? { didSet { page = 0 } }
    private(set) var page = 0
    private(set) var content: ResourceCatalogPage?
    private(set) var images: [String: CGImage] = [:]
    private(set) var loading = false
    private(set) var error = ""
    private(set) var shownRequest: ResourceBrowserRequest?
    private var guide: ResourceGuide?
    private let materials: MaterialLibrary?
    let kind: String?
    private static let worker = WorkPool.inventory
    var request: ResourceBrowserRequest { .init(search: search,category: category,page: page) }
    var isCurrent: Bool { shownRequest == request && !loading }
    var title: String {
        switch kind {
        case "block": "Choose block"
        case "item": "Choose item"
        case "entity": "Choose entity"
        default: "Choose resource"
        }
    }

    init(materials: MaterialLibrary?,kind: String?,guide: ResourceGuide? = nil) {
        self.materials = materials; self.kind = kind; self.guide = guide
    }

    func turnPage(_ delta: Int) {
        guard isCurrent,let content else { return }
        page = min(max(0,page+delta),content.count-1)
    }

    func update() async {
        let requested = request,materials = materials,kind = kind,guide = guide
        loading = true; error = ""
        do {
            try await Task.sleep(for: .milliseconds(60))
            let ready = try await Self.worker.runCancellable { check in
                let guide = try guide ?? materials?.guide ?? ResourceGuide.catalog.get()
                let content = ResourceCatalogPage(guide: guide,kind: kind,request: requested)
                var pixels: [String: RasterImage] = [:]
                for entry in content.entries {
                    try check()
                    if let materials,let image = try? InventoryItemIcon.image(entry.id,materials: materials) { pixels[entry.id] = image }
                }
                return (guide,content,pixels)
            }
            guard !Task.isCancelled,request == requested else { return }
            self.guide = ready.0; content = ready.1
            images = ready.2.compactMapValues { PixelImage.rgba(Data($0.pixels),width: $0.width,height: $0.height) }
            shownRequest = requested; loading = false
        } catch {
            guard !Task.isCancelled,request == requested else { return }
            self.error = "Could not load resources. Try searching again."
            loading = false
        }
    }
}
