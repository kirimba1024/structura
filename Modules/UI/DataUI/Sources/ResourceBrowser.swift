import AppKit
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
    private let onClose: (() -> Void)?
    var showsHeader: Bool
    var embedded: Bool
    var canChoose: Bool
    var showsNames: Bool
    var allows3DPreviews: Bool
    @State private var hovered: String?
    @State private var hoveredKind: String?
    @State private var submitted: ResourceBrowserRequest?
    @State private var preview = CatalogPreview()
    @State private var columnCount = 1
    @State private var keyboardChoice: String?
    @AppStorage("catalog3dPreviews") private var models = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var searching: Bool
    @Environment(\.dismiss) private var dismiss
    private var cellWidth: CGFloat { showsNames ? 72 : 48 }
    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: cellWidth, maximum: cellWidth), spacing: 4)]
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
            .task(id: usesModels ? "\(hoveredKind ?? "")|\(hovered ?? "")|\(reduceMotion)" : nil) {
                await preview.load(usesModels ? hovered : nil, kind: hoveredKind, materials: browser.materials, motion: !reduceMotion)
            }
            .onChange(of: usesModels, initial: true) { _, value in browser.models = value }
            .onChange(of: browser.request) { _, value in
                hovered = nil
                hoveredKind = nil
                keyboardChoice = nil
                if submitted != value { submitted = nil }
            }
            .onChange(of: browser.isCurrent) { _, ready in
                if ready, submitted == browser.request {
                    submitted = nil
                    selectFirst()
                }
            }
            .background(ResourceBrowserKeyInput(handle: handleKey))
            .onAppear { if !embedded { searching = true } }
    }

    private var content: some View {
        ScrollViewReader { scroll in
            VStack(alignment: .leading, spacing: 8) {
                header
                if let maximumContentHeight = maximumContentHeight ?? (embedded ? nil : popupHeight) {
                    ContentSizedScrollView(maximumHeight: maximumContentHeight) { results }
                } else {
                    ScrollView { results }.frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity).background(viewport)
                }
            }.padding(embedded ? 8 : 12)
                .onChange(of: keyboardChoice) { _, value in
                    if let value { scroll.scrollTo(value, anchor: .center) }
                }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            if showsHeader {
                HStack {
                    Text(browser.title).font(Appearance.body)
                    Spacer()
                    IconActionButton("xmark", title: "Close resources · Esc", detail: "Close this resource browser without choosing a different resource.") {
                        close()
                    }.keyboardShortcut(.cancelAction)
                }
            }
            if let typeSelection, !types.isEmpty {
                PixelSegmentedPicker(title: "Resource type", selection: typeSelection, values: types, label: { $0.title })
                    .disabled(!canChangeType)
            }
            HStack(spacing: 4) {
                if allows3DPreviews, browser.kind != "player" {
                    PixelIconToggle("rotate.3d", title: "3D previews", detail: "Show 3D models; hover over one to rotate it.", isOn: $models)
                }
                TextField("", text: $browser.search, prompt: Text("Search…").foregroundStyle(Appearance.secondaryInk))
                    .modifier(PixelTextFieldAppearance()).focused($searching).accessibilityLabel("Search names, IDs, tags or Wiki information")
                    .hoverHint(
                        "Search resources\nSearch by name, ID, alias, tags, properties or local Wiki information. Use #logs or waterlogged=true. Up/Down enters the results; arrows move between cards and Return chooses the focused resource. Esc closes a resource picker."
                    )
                    .onSubmit { if browser.isCurrent { selectFirst() } else { submitted = browser.request } }
                if let customIdentifier {
                    IconActionButton(
                        "plus.square", title: "Use custom ID",
                        detail: "Use the full identifier in the search field even when it is absent from this catalog. The action belongs to the current tool.",
                        enabled: canChoose && browser.search.contains(":")
                    ) { customIdentifier(browser.search) }
                }
                if let content = browser.content, content.count > 1 || content.offset > 0 { pageNavigation }
            }
            if let notice = browser.catalogNotice {
                Text(notice).foregroundStyle(Appearance.secondaryInk).fixedSize(horizontal: false, vertical: true)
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
                                frames: preview.identifier == entry.identifier ? preview.frames : [], kind: entry.kind, identifier: entry.identifier,
                                problem: preview.identifier == entry.identifier ? preview.problem : nil
                            )
                            .frame(width: usesModels ? 44 : 32, height: usesModels ? 44 : 32)
                            .frame(width: cellWidth, height: 48)
                            if showsNames {
                                Text(entry.name).font(Appearance.note).lineLimit(2).multilineTextAlignment(.center)
                                    .frame(width: cellWidth - 8, height: 32, alignment: .top).padding(.horizontal, 4)
                            }
                        }.frame(width: cellWidth)
                            .background(entry.identifier == selected ? Appearance.highlight : Appearance.input)
                            .border(
                                entry.identifier == selected || keyboardChoice == entry.id ? Appearance.accent : Appearance.muted,
                                width: keyboardChoice == entry.id ? 2 : 1
                            )
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).disabled(!browser.isCurrent || !canChoose)
                        .id(entry.id)
                        .hoverHint(
                            entry.name + "\n" + entry.detail
                                + (InventoryItemIcon.typeSymbol(entry.identifier, kind: entry.kind) == nil
                                    ? "" : "\nType symbol; actual contents belong to each instance.")
                        ).accessibilityLabel(entry.name + ", " + entry.identifier)
                        .accessibilityValue(keyboardChoice == entry.id ? "Keyboard selection" : entry.identifier == selected ? "Current resource" : "")
                        .onHover {
                            hovered = $0 ? entry.identifier : nil
                            hoveredKind = $0 ? entry.kind : nil
                        }
                }
            }.onGeometryChange(for: Int.self) { [width = cellWidth] geometry in
                max(1, Int((geometry.size.width + 4) / (width + 4)))
            } action: {
                columnCount = $0
            }
            if browser.isCurrent, browser.content?.total == 0 {
                VStack(alignment: .leading, spacing: 8) {
                    Text(browser.emptyMessage).fixedSize(horizontal: false, vertical: true)
                    Text("Try another name or ID.").foregroundStyle(Appearance.secondaryInk)
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.top, 12)
            }
        }
    }

    private var pageNavigation: some View {
        HStack(spacing: 2) {
            IconActionButton(
                "chevron.left", title: "Previous page", detail: "Show the previous page of resources in this catalog and search.",
                disabledReason: !browser.isCurrent
                    ? "Wait for the current resource query." : (browser.content?.offset ?? 0) == 0 ? "This is the first page." : nil
            ) { browser.turnPage(-1) }
            Text(pageLabel)
                .font(.system(size: 10)).monospacedDigit().lineLimit(1).fixedSize()
                .accessibilityLabel(pageHint).hoverHint(pageHint)
            IconActionButton(
                "chevron.right", title: "Next page", detail: "Show the next page of resources in this catalog and search.",
                disabledReason: !browser.isCurrent
                    ? "Wait for the current resource query."
                    : (browser.content?.offset ?? 0) + browser.pageSize >= (browser.content?.total ?? 0) ? "This is the last page." : nil
            ) { browser.turnPage(1) }
        }.fixedSize()
    }

    private var pageLabel: String {
        guard let content = browser.content else { return "1/1" }
        if content.offset % content.pageSize != 0 { return "\(content.offset + 1)–\(min(content.total, content.offset + content.pageSize))/\(content.total)" }
        return "\(content.index + 1)/\(content.count)"
    }

    private var pageHint: String {
        guard let content = browser.content else { return "Resources are loading" }
        return "Items \(min(content.total, content.offset + 1))–\(min(content.total, content.offset + content.pageSize)) of \(content.total)"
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
        let columns = max(1, Int(min(limit, (size.width + 4) / (cellWidth + 4))))
        let rows = max(1, Int(min(limit, floor((size.height + 4) / (showsNames ? 84 : 52)))))
        return min(ResourceCatalogPage.maximumSize, columns * rows)
    }

    private func select(_ entry: CatalogChoice) {
        guard browser.isCurrent, canChoose else { return }
        choose(entry)
        if !embedded { close() }
    }

    private func close() {
        if let onClose { onClose() } else { dismiss() }
    }

    private func selectFirst() {
        if let first = browser.content?.choices.first { select(first) }
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        if event.type == .leftMouseDown {
            keyboardChoice = nil
            return false
        }
        guard event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty else {
            keyboardChoice = nil
            return false
        }
        if event.keyCode == 53, !embedded {
            if !event.isARepeat { close() }
            return true
        }
        if event.keyCode == 36 || event.keyCode == 76 || event.keyCode == 49 && keyboardChoice != nil {
            if !event.isARepeat {
                if let keyboardChoice {
                    if let entry = browser.content?.choices.first(where: { $0.id == keyboardChoice }) { select(entry) }
                } else if searching {
                    if browser.isCurrent { selectFirst() } else { submitted = browser.request }
                }
            }
            return keyboardChoice != nil || searching || !embedded
        }
        guard [123, 124, 125, 126].contains(event.keyCode) else {
            keyboardChoice = nil
            return false
        }
        guard browser.isCurrent, canChoose, let choices = browser.content?.choices, !choices.isEmpty else {
            keyboardChoice = nil
            return event.keyCode == 125 || event.keyCode == 126
        }
        guard let index = keyboardChoice.flatMap({ id in choices.firstIndex { $0.id == id } }) else {
            guard event.keyCode == 125 || event.keyCode == 126 else { return false }
            keyboardChoice = event.keyCode == 125 ? choices[0].id : choices[choices.count - 1].id
            return true
        }
        let movement: Int
        switch event.keyCode {
        case 123: movement = -1
        case 124: movement = 1
        case 126:
            if index < columnCount {
                keyboardChoice = nil
                searching = true
                return true
            }
            movement = -columnCount
        default: movement = columnCount
        }
        keyboardChoice = choices[min(choices.count - 1, max(0, index + movement))].id
        return true
    }

    package init(
        browser: ResourceBrowserSession, selected: String, showsHeader: Bool = true, embedded: Bool = false, canChoose: Bool = true,
        showsNames: Bool = true, allows3DPreviews: Bool = true, types: [ResourceCatalogKind] = [], typeSelection: Binding<ResourceCatalogKind>? = nil,
        canChangeType: Bool = true,
        customIdentifier: ((String) -> Void)? = nil, maximumContentHeight: CGFloat? = nil, onClose: (() -> Void)? = nil,
        choose: @escaping (CatalogChoice) -> Void
    ) {
        self.browser = browser
        self.selected = selected
        self.choose = choose
        self.types = types
        self.typeSelection = typeSelection
        self.canChangeType = canChangeType
        self.customIdentifier = customIdentifier
        self.maximumContentHeight = maximumContentHeight
        self.onClose = onClose
        self.showsHeader = showsHeader
        self.embedded = embedded
        self.canChoose = canChoose
        self.showsNames = showsNames
        self.allows3DPreviews = allows3DPreviews
    }
}
