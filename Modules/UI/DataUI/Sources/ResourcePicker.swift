import Assets
import Concurrency
import Document
import Meshing
import Minecraft
import PixelUI
import SwiftUI
import WorldModel

package struct ResourcePicker: View {
    private struct Query: Equatable {
        let identifier: String
        let kind: String?
        let materials: Data?
    }
    @Binding package var identifier: String
    package let materials: MaterialLibrary?
    package var kind: String? = "item"
    package var catalogFirst = false
    package var showsIdentifier = true
    package var labelOverride: String?
    @Binding package var browsing: Bool
    package var labelPrefix = ""
    @FocusState private var focused: Bool
    @State private var suggestions = ResourceSuggestions()
    @State private var images: [String: CGImage] = [:]
    @State private var selectedName: (identifier: String,name: String)?
    @State private var browser: ResourceBrowserSession?
    @State private var suggestionKind: String?
    @State private var searchInput = ResourceSearchInput()
    private static let worker = WorkPool(name: "Resource suggestions", count: 1, priority: .maintenance)

    package var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if catalogFirst {
                browseButton
                if showsIdentifier {
                    DisclosureGroup(kind == "block" ? "Block state and ID" : "Use item ID") {
                        searchField
                        suggestionList
                    }
                }
            } else {
                HStack(spacing: 6) {
                    browseButton
                    searchField
                }
                suggestionList
            }
        }.font(Appearance.note).task(id: Query(identifier: identifier, kind: kind, materials: materials?.fingerprint)) { await update() }
            .onChange(of: browsing, initial: true) { _, shown in
                if shown { openBrowser() } else { browser = nil }
            }
    }

    private var browseButton: some View {
        Group {
            if catalogFirst {
                Button(action: openBrowser) {
                    HStack(spacing: 8) {
                        if !labelPrefix.isEmpty { Text(labelPrefix).foregroundStyle(Appearance.secondaryInk) }
                        icon(identifier)
                        Text(labelOverride ?? (identifier.isEmpty ? kind == "block" ? "Choose block…" : "Choose item…" : selectedName?.identifier == identifier ? selectedName!.name : identifier)).lineLimit(
                            1)
                        Spacer(minLength: 0)
                        if !identifier.isEmpty { Text("Change").foregroundStyle(Appearance.secondaryInk) }
                    }
                }.buttonStyle(PixelButtonStyle(expands: true)).hoverHint(kind == "block" ? "Choose a block by name, category or icon" : "Choose an item by name, category or icon")
            } else {
                Button(action: openBrowser) { icon(identifier).background(Appearance.input).border(Appearance.muted, width: 1) }
                    .buttonStyle(.plain).hoverHint("Browse resources\nChoose a resource by name, ID, category or icon. The selected identifier fills this field; document data is not applied here.").accessibilityLabel("Browse resources")
            }
        }.hintPopover(
            isPresented: Binding(
                get: { browser != nil },
                set: {
                    if !$0 {
                        browser = nil
                        browsing = false
                    }
                }), arrowEdge: .leading
        ) {
            if let browser { ResourceBrowser(browser: browser, selected: ResourceIdentifier(identifier).identifier, choose: choose) }
        }
    }

    private var searchField: some View {
        TextField("Name or ID", text: $identifier).modifier(PixelTextFieldAppearance())
            .focused($focused).onSubmit {
                if kind == "block", identifier.contains("[") { focused = false } else if let first = suggestions.submit(identifier) { choose(first) }
            }
    }

    @ViewBuilder private var suggestionList: some View {
        if focused, suggestionKind == kind {
            ForEach(suggestions.matching(identifier)) { entry in
                Button {
                    choose(entry)
                } label: {
                    HStack(spacing: 6) {
                        icon(entry.id)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(entry.name).lineLimit(1)
                            Text(entry.id).font(.system(size: 10)).foregroundStyle(Appearance.secondaryInk).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }.padding(3).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(.plain).hoverHint(entry.description)
            }
        }
    }

    private func openBrowser() {
        focused = false
        if browser == nil { browser = ResourceBrowserSession(materials: materials, kind: kind) }
        browsing = true
    }

    private func icon(_ id: String) -> some View {
        Group {
            if let image = images[id] {
                Image(decorative: image, scale: 1).resizable().interpolation(.none).scaledToFit()
            } else {
                Text(id.isEmpty ? "+" : "?").foregroundStyle(Appearance.secondaryInk)
            }
        }.frame(width: 26, height: 26)
    }

    private func choose(_ entry: ResourceGuide.Entry) {
        identifier = entry.id
        focused = false
    }

    private func update() async {
        let query = identifier
        let kind = kind
        let materials = materials
        let debounce = searchInput.receive(query, typing: focused)
        do {
            if debounce { try await Task.sleep(for: RequestTiming.resourceSearch) }
            let ready = try await Self.worker.runCancellable { check in
                let guide = try materials?.guide ?? ResourceGuide.catalog.get()
                let term = kind == "block" ? query.split(separator: "[", maxSplits: 1).first.map(String.init) ?? "" : query
                let entries = guide.search(term, kind: kind, limit: 6)
                var pixels: [String: RasterImage] = [:]
                for id in Set(entries.map(\.id) + [query]) {
                    try check()
                    let iconID = kind == "block" ? (try? BlockState(identifier: id))?.name ?? id : id
                    if let materials, let image = try? InventoryItemIcon.image(iconID, materials: materials) { pixels[id] = image }
                }
                return (entries,pixels,guide.entry(term)?.name)
            }
            guard !Task.isCancelled, identifier == query, self.kind == kind else { return }
            suggestionKind = kind
            if let first = suggestions.receive(ready.0, for: query, current: identifier) { choose(first) }
            images = ready.1.compactMapValues { PixelImage.rgba(Data($0.pixels), width: $0.width, height: $0.height) }
            selectedName = ready.2.map { (query,$0) }
        } catch {}
    }
    package init(
        identifier: Binding<String>, materials: MaterialLibrary?, kind: String? = "item", catalogFirst: Bool = false,
        browsing: Binding<Bool> = .constant(false),
        labelPrefix: String = "",showsIdentifier: Bool = true,labelOverride: String? = nil
    ) {
        self._identifier = identifier
        self.materials = materials
        self.kind = kind
        self.catalogFirst = catalogFirst
        self._browsing = browsing
        self.labelPrefix = labelPrefix
        self.showsIdentifier = showsIdentifier
        self.labelOverride = labelOverride
    }
}
