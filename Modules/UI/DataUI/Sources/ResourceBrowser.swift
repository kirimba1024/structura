import Assets
import Meshing
import PixelUI
import SwiftUI

package struct ResourceBrowser: View {
    @Bindable package var browser: ResourceBrowserSession
    package let selected: String
    package let choose: (CatalogChoice) -> Void
    private let types: [ResourceCatalogKind]
    private let typeSelection: Binding<ResourceCatalogKind>?
    private let canChangeType: Bool
    private let customIdentifier: ((String) -> Void)?
    private let maximumContentHeight: CGFloat?
    var showsHeader: Bool
    var embedded: Bool
    var canChoose: Bool
    var showsNames: Bool
    var allows3DPreviews: Bool
    @State private var hovered: String?
    @State private var hoveredKind: String?
    @State private var submitted: ResourceBrowserRequest?
    @State private var preview = CatalogPreview()
    @AppStorage("catalog3dPreviews") private var models = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var searching: Bool
    @Environment(\.dismiss) private var dismiss
    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: 48, maximum: 48), spacing: 4)]
    }
    private var usesModels: Bool { allows3DPreviews && models && browser.kind != "player" }
    private var popupHeight: CGFloat { showsHeader ? 496 : 456 }

    package var body: some View {
        content.frame(width: embedded ? nil : 416)
            .frame(
                maxWidth: embedded ? .infinity : nil, minHeight: embedded ? 0 : nil,
                maxHeight: embedded ? maximumContentHeight == nil ? .infinity : nil : popupHeight
            )
            .font(Appearance.note).foregroundStyle(Appearance.ink).background(Appearance.paper)
            .task(id: browser.request) { await browser.update() }
            .task(id: usesModels ? (hoveredKind ?? "") + "|" + (hovered ?? "") : nil) {
                await preview.load(usesModels ? hovered : nil, kind: hoveredKind, materials: browser.materials, motion: !reduceMotion)
            }
            .onChange(of: usesModels, initial: true) { _, value in browser.models = value }
            .onChange(of: browser.request) { _, value in
                hovered = nil
                hoveredKind = nil
                if submitted != value { submitted = nil }
            }
            .onChange(of: browser.isCurrent) { _, ready in
                if ready, submitted == browser.request {
                    submitted = nil
                    selectFirst()
                }
            }
            .onAppear { if !embedded { searching = true } }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            if let maximumContentHeight = maximumContentHeight ?? (embedded ? nil : popupHeight) {
                ContentSizedScrollView(maximumHeight: maximumContentHeight) { results }
            } else {
                ScrollView { results }.frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity).background(viewport)
            }
        }.padding(embedded ? 8 : 12)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            if showsHeader {
                HStack {
                    Text(browser.title).font(Appearance.body)
                    Spacer()
                    IconActionButton("xmark", title: "Close resources · Esc", detail: "Close this resource browser without choosing a different resource.") {
                        dismiss()
                    }.keyboardShortcut(.cancelAction)
                }
            }
            if let typeSelection, !types.isEmpty {
                PixelActionGroup {
                    ForEach(types) { type in
                        IconActionButton(
                            type.symbol, title: type.title, detail: "Browse " + type.title.lowercased() + " in this catalog.", enabled: canChangeType,
                            selected: typeSelection.wrappedValue == type
                        ) { typeSelection.wrappedValue = type }
                    }
                }
            }
            HStack(spacing: 4) {
                TextField("", text: $browser.search, prompt: Text("Search…").foregroundStyle(Appearance.secondaryInk))
                    .modifier(PixelTextFieldAppearance()).focused($searching).accessibilityLabel("Search names, IDs, tags or Wiki information")
                    .hoverHint(
                        "Search resources\nSearch every category by name, ID, alias, tags, properties or local Wiki information. Use #logs for a tag, or waterlogged=true for a property. Names and IDs rank first. Select a category to narrow the results."
                    )
                    .onSubmit { if browser.isCurrent { selectFirst() } else { submitted = browser.request } }
                if let customIdentifier {
                    IconActionButton(
                        "plus.square", title: "Use custom ID",
                        detail: "Use the full identifier in the search field even when it is absent from this catalog. The action belongs to the current tool.",
                        enabled: canChoose && browser.search.contains(":")
                    ) { customIdentifier(browser.search) }
                }
                if let content = browser.content, content.count > 1 { pageNavigation }
            }
            if let notice = browser.catalogNotice {
                Text(notice).foregroundStyle(Appearance.secondaryInk).fixedSize(horizontal: false, vertical: true)
            }
            if browser.kind != "player" {
                PixelActionGroup {
                    if allows3DPreviews {
                        PixelIconToggle("cube.transparent", title: "3D previews", detail: "Show 3D models; hover over one to rotate it.", isOn: $models)
                    }
                    IconActionButton(
                        "square.grid.2x2", title: "All categories",
                        detail: "Show every category in the current catalog. The selected material and document stay unchanged.",
                        selected: browser.category == nil
                    ) { browser.category = nil }
                    ForEach(browser.content?.categories ?? []) { category in
                        Button {
                            browser.category = category.id
                        } label: {
                            if let image = browser.groupImages[category.id] {
                                CatalogThumbnail(image: image, name: category.name).frame(width: 24, height: 24)
                            } else {
                                Image(systemName: category.iconKind == "entity" ? "pawprint" : category.iconKind == "effect" ? "sparkles" : "shippingbox")
                                    .font(.system(size: 18)).foregroundStyle(Appearance.secondaryInk).frame(width: 24, height: 24)
                            }
                        }.buttonStyle(PixelButtonStyle(expands: true, selected: browser.category == category.id, horizontalPadding: 0))
                            .frame(width: Appearance.controlHeight, height: Appearance.controlHeight)
                            .hoverHint(category.name + " · \(category.count)" + (category.count == 0 ? "\nNo resources of this type in this category." : ""))
                            .accessibilityLabel(category.name).accessibilityAddTraits(browser.category == category.id ? .isSelected : [])
                            .disabled(category.count == 0)
                    }
                }
            }
        }.background {
            GeometryReader { geometry in
                Color.clear.onChange(of: geometry.size, initial: true) { _, size in
                    guard !embedded || maximumContentHeight != nil else { return }
                    let height = maximumContentHeight ?? max(1, popupHeight - size.height - 24 - 8)
                    browser.resizePage(to: capacity(for: CGSize(width: size.width, height: height)))
                }
            }
        }
    }

    private var results: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !browser.error.isEmpty {
                Text(browser.error).foregroundStyle(Appearance.secondaryInk).fixedSize(horizontal: false, vertical: true)
            }
            LazyVGrid(columns: columns, spacing: 4) {
                ForEach(browser.content?.choices ?? []) { entry in
                    Button {
                        select(entry)
                    } label: {
                        VStack(spacing: 0) {
                            CatalogThumbnail(
                                image: ["minecraft:air", "minecraft:cave_air", "minecraft:void_air", "minecraft:structure_void"].contains(entry.identifier)
                                    ? nil : browser.images[entry.identifier], name: entry.name,
                                frames: preview.identifier == entry.identifier ? preview.frames : [], kind: entry.kind, identifier: entry.identifier
                            )
                            .frame(width: usesModels ? 44 : 32, height: usesModels ? 44 : 32)
                            .frame(width: 48, height: 48)
                            if showsNames {
                                Text(entry.name).font(.system(size: 10)).lineLimit(1).truncationMode(.tail)
                                    .frame(width: 48, height: 14).clipped()
                                    .background(entry.identifier == selected ? Appearance.highlight : Appearance.paper)
                                    .overlay(alignment: .top) { Rectangle().fill(Appearance.muted.opacity(0.5)).frame(height: 1) }
                            }
                        }.frame(width: 48)
                            .background(entry.identifier == selected ? Appearance.highlight : Appearance.input)
                            .border(entry.identifier == selected ? Appearance.accent : Appearance.muted, width: 1)
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).disabled(!browser.isCurrent || !canChoose)
                        .hoverHint(
                            entry.name + "\n" + entry.detail
                                + (InventoryItemIcon.typeSymbol(entry.identifier, kind: entry.kind) == nil
                                    ? "" : "\nType symbol; actual contents belong to each instance.")
                        ).accessibilityLabel(entry.name + ", " + entry.identifier)
                        .onHover {
                            hovered = $0 ? entry.identifier : nil
                            hoveredKind = $0 ? entry.kind : nil
                        }
                }
            }
            if browser.isCurrent, browser.content?.total == 0 {
                VStack(alignment: .leading, spacing: 8) {
                    Text(browser.emptyMessage).fixedSize(horizontal: false, vertical: true)
                    if browser.category != nil {
                        Button("Search all categories") { browser.category = nil }.buttonStyle(PixelButtonStyle())
                            .hoverHint("Search all categories\nKeep this query and show matches from every category.")
                    } else {
                        Text("Try another name or ID.").foregroundStyle(Appearance.secondaryInk)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.top, 12)
            }
        }
    }

    private var pageNavigation: some View {
        HStack(spacing: 2) {
            IconActionButton(
                "chevron.left", title: "Previous page", detail: "Show the previous page of resources in this category and search.",
                disabledReason: !browser.isCurrent ? "Wait for the current resource query." : browser.page == 0 ? "This is the first page." : nil
            ) { browser.turnPage(-1) }
            Text("\((browser.content?.index ?? 0)+1)/\(browser.content?.count ?? 1)")
                .font(.system(size: 10)).monospacedDigit().lineLimit(1).fixedSize()
                .accessibilityLabel("Page \((browser.content?.index ?? 0)+1) of \(browser.content?.count ?? 1)")
            IconActionButton(
                "chevron.right", title: "Next page", detail: "Show the next page of resources in this category and search.",
                disabledReason: !browser.isCurrent
                    ? "Wait for the current resource query." : browser.page + 1 >= (browser.content?.count ?? 1) ? "This is the last page." : nil
            ) { browser.turnPage(1) }
        }.fixedSize()
    }

    private var viewport: some View {
        GeometryReader { geometry in
            Color.clear.onChange(of: geometry.size, initial: true) { _, size in
                browser.resizePage(to: capacity(for: size))
            }
        }
    }

    private func capacity(for size: CGSize) -> Int {
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else { return ResourceCatalogPage.size }
        let limit = CGFloat(ResourceCatalogPage.maximumSize)
        let columns = max(1, Int(min(limit, (size.width + 4) / 52)))
        let rows = max(1, Int(min(limit, ceil((size.height + 4) / (showsNames ? 66 : 52)))))
        return min(ResourceCatalogPage.maximumSize, columns * rows)
    }

    private func select(_ entry: CatalogChoice) {
        guard browser.isCurrent, canChoose else { return }
        choose(entry)
        if !embedded { dismiss() }
    }

    private func selectFirst() {
        if let first = browser.content?.choices.first { select(first) }
    }

    package init(
        browser: ResourceBrowserSession, selected: String, showsHeader: Bool = true, embedded: Bool = false, canChoose: Bool = true,
        showsNames: Bool = true, allows3DPreviews: Bool = true, types: [ResourceCatalogKind] = [], typeSelection: Binding<ResourceCatalogKind>? = nil,
        canChangeType: Bool = true,
        customIdentifier: ((String) -> Void)? = nil, maximumContentHeight: CGFloat? = nil, choose: @escaping (CatalogChoice) -> Void
    ) {
        self.browser = browser
        self.selected = selected
        self.choose = choose
        self.types = types
        self.typeSelection = typeSelection
        self.canChangeType = canChangeType
        self.customIdentifier = customIdentifier
        self.maximumContentHeight = maximumContentHeight
        self.showsHeader = showsHeader
        self.embedded = embedded
        self.canChoose = canChoose
        self.showsNames = showsNames
        self.allows3DPreviews = allows3DPreviews
    }
}
