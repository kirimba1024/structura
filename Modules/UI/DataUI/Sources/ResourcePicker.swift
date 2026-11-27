import Analysis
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
        let identifier: NBTString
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
    private enum Focus: Hashable { case identifier, browse }
    @FocusState private var focus: Focus?
    @State private var suggestions = ResourceSuggestions()
    @State private var images: [String: CGImage] = [:]
    @State private var selectedName: (identifier: String, name: String)?
    @State private var browser: ResourceBrowserSession?
    @State private var returnTo: Focus?
    @State private var searchInput = ResourceSearchInput()
    private static let worker = WorkPool(name: "Resource identifier resolution", count: 1, priority: .maintenance)

    package var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if catalogFirst {
                browseButton
                if showsIdentifier {
                    Section(kind == "block" ? "Block state and ID" : "Use item ID") {
                        searchField
                    }
                }
            } else {
                HStack(spacing: 6) {
                    browseButton
                    searchField
                }
            }
        }.font(Appearance.note).task(id: Query(identifier: NBTString(identifier), kind: kind, materials: materials?.fingerprint)) { await update() }
            .onChange(of: browsing, initial: true) { _, shown in
                if shown { openBrowser() } else { closeBrowser() }
            }
            .onChange(of: kind) { _, _ in
                closeBrowser(restoringFocus: false)
            }
            .onChange(of: materials?.identity) { _, _ in closeBrowser(restoringFocus: false) }
            .onChange(of: NBTString(identifier)) { _, _ in
                if browser != nil { closeBrowser(restoringFocus: false) }
            }
            .onDisappear { closeBrowser(restoringFocus: false) }
    }

    private var browseButton: some View {
        Group {
            if catalogFirst {
                Button(action: openBrowser) {
                    HStack(spacing: 8) {
                        if !labelPrefix.isEmpty { Text(labelPrefix).foregroundStyle(Appearance.secondaryInk) }
                        icon(identifier)
                        Text(
                            labelOverride
                                ?? (identifier.isEmpty
                                    ? kind == "block" ? "Choose block…" : "Choose item…"
                                    : selectedName?.identifier == identifier ? selectedName!.name : identifier)
                        ).lineLimit(
                            1)
                        Spacer(minLength: 0)
                        if !identifier.isEmpty { Text("Change").foregroundStyle(Appearance.secondaryInk) }
                    }
                }.buttonStyle(PixelButtonStyle(expands: true)).hoverHint(kind == "block" ? "Choose a block by name or icon" : "Choose an item by name or icon")
            } else {
                Button(action: openBrowser) { icon(identifier).background(Appearance.input).border(Appearance.muted, width: 1) }
                    .buttonStyle(.plain).workspaceToolControl().hoverHint(
                        "Browse resources\nChoose a resource by name, ID or icon. The selected identifier fills this field; document data is not applied here."
                    ).accessibilityLabel("Browse resources")
            }
        }.focused($focus, equals: .browse).hintPopover(
            isPresented: Binding(
                get: { browser != nil },
                set: {
                    if !$0 {
                        closeBrowser()
                    }
                }), arrowEdge: .leading
        ) {
            if let browser {
                ResourceBrowser(
                    browser: browser, selected: ResourceIdentifier(identifier).identifier,
                    onClose: {
                        guard self.browser === browser else { return }
                        closeBrowser()
                    }
                ) {
                    guard self.browser === browser, browser.kind == kind, browser.materials?.identity == materials?.identity else { return }
                    if let entry = $0.resource { choose(entry) }
                }
            }
        }
    }

    private var searchField: some View {
        TextField("Name or ID", text: $identifier).modifier(
            PixelTextFieldAppearance(
                title: "Resource name or ID",
                detail: "Enter a resource name or complete identifier. Use the icon to browse the catalog; choosing a resource updates this field.")
        )
        .focused($focus, equals: .identifier).onSubmit {
            if kind == "block", identifier.contains("[") { focus = nil } else if let first = suggestions.submit(identifier) { choose(first) }
        }
    }

    private func openBrowser() {
        suggestions.cancelSubmission()
        if browser == nil { returnTo = focus ?? .browse }
        focus = nil
        if browser == nil { browser = ResourceBrowserSession(materials: materials, kind: kind) }
        browsing = true
    }

    private func closeBrowser(restoringFocus: Bool = true) {
        let restore = returnTo
        returnTo = nil
        browser = nil
        browsing = false
        if restoringFocus, let restore { focus = restore }
    }

    private func icon(_ id: String) -> some View {
        Group {
            if let image = images[id] {
                PixelArtImage(image)
            } else {
                if id.isEmpty {
                    Image(systemName: "plus").foregroundStyle(Appearance.secondaryInk)
                } else {
                    CatalogThumbnail(image: nil, name: ObjectNames.display(id), kind: kind, identifier: id)
                }
            }
        }.frame(width: 26, height: 26)
    }

    private func choose(_ entry: ResourceGuide.Entry) {
        identifier = entry.id
        if browser == nil { focus = nil } else { closeBrowser() }
    }

    private func update() async {
        let query = identifier
        let kind = kind
        let materials = materials
        let debounce = searchInput.receive(query, typing: focus == .identifier)
        do {
            if debounce { try await Task.sleep(for: RequestTiming.resourceSearch) }
            let ready = try await Self.worker.runCancellable { check in
                let guide = try materials?.guide ?? ResourceGuide.catalog.get()
                let term = kind == "block" ? query.split(separator: "[", maxSplits: 1).first.map(String.init) ?? "" : query
                let entries = guide.search(term, kind: kind, limit: 6)
                var pixels: [String: RasterImage] = [:]
                for id in [query] {
                    try check()
                    let iconID = kind == "block" ? (try? BlockState(identifier: id))?.name ?? id : id
                    if let materials,
                        let image = try? ResourcePreview.catalog(
                            iconID, kind: kind, materials: materials, dataVersion: MinecraftTarget.dataVersion, models: false)
                    {
                        pixels[id] = image
                    }
                }
                return (entries, pixels, guide.entry(term)?.name)
            }
            guard !Task.isCancelled, identifier.utf8.elementsEqual(query.utf8), self.kind == kind else { return }
            if let first = suggestions.receive(ready.0, for: query, current: identifier), browser == nil { choose(first) }
            images = ready.1.compactMapValues { PixelImage.rgba(Data($0.pixels), width: $0.width, height: $0.height) }
            selectedName = ready.2.map { (query, $0) }
        } catch {}
    }
    package init(
        identifier: Binding<String>, materials: MaterialLibrary?, kind: String? = "item", catalogFirst: Bool = false,
        browsing: Binding<Bool> = .constant(false),
        labelPrefix: String = "", showsIdentifier: Bool = true, labelOverride: String? = nil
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
