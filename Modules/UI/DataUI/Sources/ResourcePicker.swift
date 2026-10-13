import PixelUI
import Voxel
import Meshing
import MapsCore
import Minecraft
import Assets
import Concurrency
import WorldModel
import SwiftUI

package struct ResourcePicker: View {
    private struct Query: Equatable {
        let identifier: String
        let kind: String?
        let materials: Data?
    }
    @Binding  package var identifier: String
    package let materials: MaterialLibrary?
    package var kind: String? = "item"
    @FocusState private var focused: Bool
    @State private var suggestions = ResourceSuggestions()
    @State private var images: [String: CGImage] = [:]
    @State private var browser: ResourceBrowserSession?
    @State private var suggestionKind: String?
    @State private var searchInput = ResourceSearchInput()
    private static let worker = WorkPool(name: "Resource suggestions",count: 1,priority: .maintenance)

    package var body: some View {
        VStack(alignment: .leading,spacing: 2) {
            HStack(spacing: 6) {
                Button {
                    focused = false
                    browser = ResourceBrowserSession(materials: materials,kind: kind)
                } label: { icon(identifier).background(Appearance.input).border(Appearance.muted,width: 1) }
                    .buttonStyle(.plain).help("Browse resources").accessibilityLabel("Browse resources")
                    .popover(isPresented: Binding(get: { browser != nil },set: { if !$0 { browser = nil } }),arrowEdge: .leading) {
                        if let browser { ResourceBrowser(browser: browser,selected: ResourceIdentifier(identifier).identifier,choose: choose) }
                    }
                TextField("Name or ID",text: $identifier).modifier(PixelTextFieldAppearance())
                    .focused($focused).onSubmit {
                        if kind == "block",identifier.contains("[") { focused = false }
                        else {
                            if let first = suggestions.submit(identifier) { choose(first) }
                        }
                    }
            }
            if focused,suggestionKind == kind {
                ForEach(suggestions.matching(identifier)) { entry in
                    Button { choose(entry) } label: {
                        HStack(spacing: 6) {
                            icon(entry.id)
                            VStack(alignment: .leading,spacing: 1) {
                                Text(entry.name).lineLimit(1)
                                Text(entry.id).font(.system(size: 10)).foregroundStyle(Appearance.muted).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }.padding(3).frame(maxWidth: .infinity,alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(.plain).help(entry.description)
                }
            }
        }.font(Appearance.note).task(id: Query(identifier: identifier,kind: kind,materials: materials?.fingerprint)) { await update() }
    }

    private func icon(_ id: String) -> some View {
        Group {
            if let image = images[id] {
                Image(decorative: image,scale: 1).resizable().interpolation(.none).scaledToFit()
            } else { Text("?").foregroundStyle(Appearance.muted) }
        }.frame(width: 26,height: 26)
    }

    private func choose(_ entry: ResourceGuide.Entry) {
        identifier = entry.id
        focused = false
    }

    private func update() async {
        let query = identifier,kind = kind,materials = materials
        let debounce = searchInput.receive(query,typing: focused)
        do {
            if debounce { try await Task.sleep(for: RequestTiming.resourceSearch) }
            let ready = try await Self.worker.runCancellable { check in
                let guide = try materials?.guide ?? ResourceGuide.catalog.get()
                let term = kind == "block" ? query.split(separator: "[",maxSplits: 1).first.map(String.init) ?? "" : query
                let entries = guide.search(term,kind: kind,limit: 6)
                var pixels: [String: RasterImage] = [:]
                for id in Set(entries.map(\.id)+[query]) {
                    try check()
                    let iconID = kind == "block" ? (try? BlockState(identifier: id))?.name ?? id : id
                    if let materials,let image = try? InventoryItemIcon.image(iconID,materials: materials) { pixels[id] = image }
                }
                return (entries,pixels)
            }
            guard !Task.isCancelled,identifier == query,self.kind == kind else { return }
            suggestionKind = kind
            if let first = suggestions.receive(ready.0,for: query,current: identifier) { choose(first) }
            images = ready.1.compactMapValues { PixelImage.rgba(Data($0.pixels),width: $0.width,height: $0.height) }
        } catch {}
    }
    package init(identifier: Binding<String>, materials: MaterialLibrary?, kind: String? = "item") {
        self._identifier = identifier
        self.materials = materials
        self.kind = kind
    }
}
