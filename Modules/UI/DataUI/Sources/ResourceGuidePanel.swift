import AppKit
import Assets
import Concurrency
import Meshing
import PixelUI
import SwiftUI
import WorldModel

package struct ResourceReference: View {
    package let entry: ResourceGuide.Entry
    package let materials: MaterialLibrary?
    package let embedded: Bool
    package let entity: WorldEntity?
    package let failed: ((Error) -> Void)?
    package let export: ((ResourceTexture) -> Void)?
    package let openResource: ((WikiSchema.Resource) -> Void)?
    private let resourceKind: String?
    private var kind: String {
        resourceKind
            ?? (entry.kinds.contains("block") ? "block" : entry.kinds.contains("entity") ? "entity" : entry.kinds.contains("effect") ? "effect" : "item")
    }
    private let selectedDetails: AnyView?
    private let selectedActions: AnyView?
    @State private var preview = CatalogPreview()
    @State private var gallery = false
    @State private var recipes: [ResourceRecipes.Recipe] = []
    @State private var loot: ResourceLootCard.State?
    @State private var recipeError = ""
    @State private var detailsRequest = UUID()
    private struct Request: Equatable {
        let id: String
        let kind: String
        let entity: WorldEntity?
        let materials: UUID?
    }
    private struct DetailsRequest: Equatable {
        let id: String
        let kind: String
        let materials: UUID?
    }
    package init(
        entry: ResourceGuide.Entry, materials: MaterialLibrary?, embedded: Bool = false, entity: WorldEntity? = nil, failed: ((Error) -> Void)? = nil,
        export: ((ResourceTexture) -> Void)? = nil, selectedDetails: AnyView? = nil, selectedActions: AnyView? = nil, kind: String? = nil,
        openResource: ((WikiSchema.Resource) -> Void)? = nil
    ) {
        self.entry = entry
        self.materials = materials
        self.embedded = embedded
        self.entity = entity
        self.failed = failed
        self.export = export
        self.selectedDetails = selectedDetails
        self.selectedActions = selectedActions
        self.resourceKind = kind
        self.openResource = openResource
    }
    package var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                CatalogThumbnail(image: preview.frames.first, name: entry.name, kind: kind, smooth: true, identifier: entry.id, problem: preview.problem).frame(
                    width: 96, height: 96)
                if embedded {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(entry.summary).font(Appearance.note).fixedSize(horizontal: false, vertical: true)
                        if let entity { ResourceEntityFacts(entity: entity) }
                        referenceActions
                        identifier
                        if let selectedDetails { selectedDetails }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(entry.name).font(Appearance.body).hoverHint(entry.id)
                        Text(entry.summary).font(Appearance.note).fixedSize(horizontal: false, vertical: true)
                        referenceActions
                        identifier
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            if gallery {
                ResourceTexturesPanel(reference: entry, entity: entity, materials: materials, failed: failed, export: export)
            }
            if !embedded, let entity { ResourceEntityFacts(entity: entity) }
            ResourceGuideCard(
                entry: entry, showsSummary: false, recipes: recipes, loot: loot, materials: materials, showsLinks: false, showsBlockStates: !embedded,
                openItem: openResource.map { action in { action(.init(resourceID: $0, kind: .item)) } })
            if !recipeError.isEmpty, case nil = loot { Text(recipeError).font(Appearance.note).foregroundStyle(Appearance.secondaryInk) }

        }.frame(maxWidth: .infinity, alignment: .leading)
            .task(id: Request(id: entry.id, kind: kind, entity: entity, materials: materials?.identity)) {
                await preview.load(entry.id, kind: kind, materials: materials, motion: false, views: 1, entity: entity, side: 192)
            }
            .task(id: DetailsRequest(id: entry.id, kind: kind, materials: materials?.identity)) {
                let ticket = UUID()
                detailsRequest = ticket
                recipes = []
                loot = kind == "block" || kind == "entity" ? .loading : nil
                recipeError = ""
                guard !Task.isCancelled else { return }
                guard kind != "effect", kind != "player" else {
                    recipes = []
                    loot = nil
                    recipeError = ""
                    return
                }
                guard let source = materials?.guide?.recipes else {
                    recipes = []
                    loot = kind == "block" || kind == "entity" ? .unavailable("Choose a Minecraft client to read loot tables.") : nil
                    recipeError = ""
                    return
                }
                do {
                    let id = entry.id
                    let readsLoot = kind == "entity" || kind == "block"
                    let entity = kind == "entity"
                    let ready = try await WorkPool.inventory.runCancellable { check in
                        let recipes = try source.recipes(for: id, check: check)
                        let loot = try readsLoot ? source.loot(for: id, entity: entity, check: check) : nil
                        return (recipes, loot)
                    }
                    guard !Task.isCancelled, detailsRequest == ticket else { return }
                    recipes = ready.0
                    loot = ready.1.map(ResourceLootCard.State.ready)
                    recipeError = ""
                } catch is CancellationError {} catch {
                    guard !Task.isCancelled, detailsRequest == ticket else { return }
                    recipeError = "Resource details unavailable: " + error.localizedDescription
                    if kind == "block" || kind == "entity" { loot = .failed(recipeError) }
                    failed?(error)
                }
            }
    }
    private var identifier: some View {
        Text(entry.id).font(.system(size: 10, design: .monospaced)).lineLimit(1).truncationMode(.middle)
            .textSelection(.enabled).hoverHint(entry.id)
    }

    private var referenceActions: some View {
        PixelActionGroup {
            if !embedded {
                IconActionButton(
                    "square.grid.2x2", title: "Textures", detail: "Inspect the original resource images.", selected: gallery,
                    disabledReason: materials == nil ? "Load Minecraft resources first." : nil
                ) { gallery.toggle() }
            }
            ResourceReferenceLinks(entry: entry, kind: kind, openResource: openResource)
            IconActionButton("doc.on.doc", title: "Copy resource ID", detail: entry.id) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(entry.id, forType: .string)
            }
            if let selectedActions { selectedActions }
        }
    }

}

package struct ResourceGuideCard: View {
    package let entry: ResourceGuide.Entry
    package let showsSummary: Bool
    package let showsLinks: Bool
    package let showsBlockStates: Bool
    package let recipes: [ResourceRecipes.Recipe]
    package let loot: ResourceLootCard.State?
    package let materials: MaterialLibrary?
    package let openItem: ((String) -> Void)?

    package var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if showsSummary {
                Text(entry.summary).font(Appearance.note).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(Array(entry.facts.enumerated()), id: \.offset) { _, fact in
                ReferenceFactRow(fact.title) { Text(fact.text) }
            }
            if let first = recipes.first {
                ResourceRecipeCard(recipe: first, materials: materials)
                if recipes.count > 1 {
                    Section("More recipes (\(recipes.count-1))") {
                        ForEach(recipes.dropFirst()) { ResourceRecipeCard(recipe: $0, materials: materials) }
                    }.font(Appearance.note)
                }
            }
            if showsBlockStates, !entry.properties.isEmpty {
                Section("Possible block states") {
                    ForEach(entry.properties.keys.sorted(), id: \.self) { key in
                        HStack(alignment: .top, spacing: 8) {
                            Text(propertyTitle(key)).frame(maxWidth: .infinity, alignment: .leading)
                            Text(entry.properties[key]!.map { $0 == "true" ? "Yes" : $0 == "false" ? "No" : $0 }.joined(separator: " · ")).foregroundStyle(
                                Appearance.secondaryInk
                            ).frame(maxWidth: .infinity, alignment: .trailing)
                        }.font(Appearance.note).fixedSize(horizontal: false, vertical: true)
                            .hoverHint("Possible values · " + key + "\nUse Properties to change the selected block.")
                    }
                }.font(Appearance.note)
            }
            if let loot {
                ResourceLootCard(
                    loot, materials: materials,
                    itemName: { id in
                        guard let entry = materials?.guide?.entry(id), entry.kinds.contains("item") else { return nil }
                        return entry.name(for: "item")
                    }, open: openItem)
            }
            if showsLinks { ResourceReferenceLinks(entry: entry) }

        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    package init(
        entry: ResourceGuide.Entry, showsSummary: Bool = true, recipes: [ResourceRecipes.Recipe] = [], loot: ResourceLootCard.State? = nil,
        materials: MaterialLibrary? = nil, showsLinks: Bool = true, showsBlockStates: Bool = true, openItem: ((String) -> Void)? = nil
    ) {
        self.showsLinks = showsLinks
        self.showsBlockStates = showsBlockStates
        self.entry = entry
        self.showsSummary = showsSummary
        self.recipes = recipes
        self.loot = loot
        self.materials = materials
        self.openItem = openItem
    }
    private func propertyTitle(_ key: String) -> String {
        [
            "snowy": "Snow-covered sides", "waterlogged": "Contains water", "facing": "Facing direction", "axis": "Grain direction",
            "half": "Upper or lower part", "age": "Growth stage", "type": "Shape variant",
        ][key]
            ?? key.replacingOccurrences(of: "_", with: " ").capitalized
    }
}

private struct ResourceReferenceLinks: View {
    let entry: ResourceGuide.Entry
    let kind: String?
    let openResource: ((WikiSchema.Resource) -> Void)?

    init(entry: ResourceGuide.Entry, kind: String? = nil, openResource: ((WikiSchema.Resource) -> Void)? = nil) {
        self.entry = entry
        self.kind = kind
        self.openResource = openResource
    }

    var body: some View {
        HStack(spacing: Appearance.grid) {
            if let source = entry.source {
                Link(destination: source) { ActionIcon("link").font(.system(size: 16, weight: .medium)).frame(width: 20, height: 20) }
                    .buttonStyle(PixelButtonStyle(horizontalPadding: 4)).accessibilityLabel("Read official Minecraft source").hoverHint(
                        "Minecraft.net source\nOpen the official reference for this resource.")
            }
            if let openResource, let kind = kind.flatMap(WikiSchema.Kind.init(rawValue:)) {
                Button {
                    openResource(.init(resourceID: entry.id, kind: kind))
                } label: {
                    ActionIcon("book").font(.system(size: 16, weight: .medium)).frame(width: 20, height: 20)
                }.buttonStyle(PixelButtonStyle(horizontalPadding: 4)).accessibilityLabel("Read local Wiki").hoverHint(
                    "Read local Wiki\n" + entry.name + "\nOpen the selected resource's local Wiki article.")
            } else if let url = entry.wiki {
                Link(destination: url) { ActionIcon("book").font(.system(size: 16, weight: .medium)).frame(width: 20, height: 20) }
                    .buttonStyle(PixelButtonStyle(horizontalPadding: 4)).accessibilityLabel("Read on Minecraft Wiki").hoverHint(
                        "Minecraft Wiki\nOpen this resource's detailed reference.")
            }
        }
    }
}

package struct ResourceGuidePanel: View {
    package let guide: ResourceGuide
    package let materials: MaterialLibrary?
    package let failed: ((Error) -> Void)?
    package let export: ((ResourceTexture) -> Void)?
    package let openResource: ((WikiSchema.Resource) -> Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var selected: String?
    @State private var selectedKind: String?
    @State private var browser: ResourceBrowserSession
    package init(
        guide: ResourceGuide, selected: String? = nil, materials: MaterialLibrary? = nil, failed: ((Error) -> Void)? = nil,
        export: ((ResourceTexture) -> Void)? = nil, openResource: ((WikiSchema.Resource) -> Void)? = nil
    ) {
        self.guide = guide
        self.materials = materials
        self.failed = failed
        self.export = export
        self.openResource = openResource
        _selected = State(initialValue: selected)
        _browser = State(initialValue: ResourceBrowserSession(materials: materials, kind: nil, guide: guide))
    }

    package var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Minecraft reference").font(Appearance.title)
                Spacer()
                IconActionButton("xmark", title: "Done", detail: "Close the resource reference and return to the current editor. Data stays unchanged.") {
                    dismiss()
                }.keyboardShortcut(.cancelAction)
            }
            HStack(alignment: .top, spacing: 12) {
                ResourceBrowser(browser: browser, selected: selected ?? "", showsHeader: false, embedded: true) { choice in
                    selected = choice.identifier
                    selectedKind = choice.kind
                }.frame(width: 288)
                ScrollView {
                    if let entry = guide.entry(selected ?? browser.content?.entries.first?.id ?? "") {
                        ResourceReference(entry: entry, materials: materials, failed: failed, export: export, kind: selectedKind, openResource: openResource)
                    } else {
                        Text("No matching resources").font(Appearance.note)
                    }
                }.frame(maxWidth: .infinity)
            }
        }.padding(16).frame(width: 650, height: 520).foregroundStyle(Appearance.ink).background(Appearance.paper)
    }
}
