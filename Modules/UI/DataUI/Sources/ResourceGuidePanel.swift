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
    @State private var drops: [String] = []
    @State private var recipeError = ""
    @State private var detailsFor: String?
    private struct Request: Equatable {
        let id: String
        let kind: String
        let entity: WorldEntity?
        let materials: Data?
    }
    private struct DetailsRequest: Equatable {
        let id: String
        let kind: String
        let materials: Data?
    }
    package init(
        entry: ResourceGuide.Entry, materials: MaterialLibrary?, embedded: Bool = false, entity: WorldEntity? = nil, failed: ((Error) -> Void)? = nil,
        export: ((ResourceTexture) -> Void)? = nil, selectedDetails: AnyView? = nil, selectedActions: AnyView? = nil, kind: String? = nil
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
                entry: entry, showsSummary: false, recipes: recipes, drops: drops, materials: materials, showsLinks: false, showsBlockStates: !embedded)
            if !recipeError.isEmpty { Text(recipeError).font(Appearance.note).foregroundStyle(Appearance.secondaryInk) }

        }.frame(maxWidth: .infinity, alignment: .leading)
            .task(id: Request(id: entry.id, kind: kind, entity: entity, materials: materials?.fingerprint)) {
                await preview.load(entry.id, kind: kind, materials: materials, motion: false, views: 1, entity: entity, side: 192)
            }
            .task(id: DetailsRequest(id: entry.id, kind: kind, materials: materials?.fingerprint)) {
                if detailsFor != kind + "|" + entry.id {
                    recipes = []
                    drops = []
                    recipeError = ""
                    detailsFor = kind + "|" + entry.id
                }
                guard !Task.isCancelled else { return }
                guard kind != "effect", kind != "player" else {
                    recipes = []
                    drops = []
                    recipeError = ""
                    return
                }
                guard let source = materials?.guide?.recipes else {
                    recipes = []
                    drops = []
                    recipeError = ""
                    return
                }
                do {
                    let id = entry.id
                    let ready = try await WorkPool.inventory.runCancellable { check in try source.recipes(for: id, check: check) }
                    guard !Task.isCancelled else { return }
                    var nextDrops: [String] = []
                    if kind == "entity" || kind == "block" {
                        let entity = kind == "entity"
                        let ready = try await WorkPool.inventory.runCancellable { check in try source.drops(for: id, entity: entity, check: check) }
                        guard !Task.isCancelled else { return }
                        nextDrops = ready
                    }
                    recipes = ready
                    drops = nextDrops
                    recipeError = ""
                } catch is CancellationError {} catch {
                    recipeError = "Resource details unavailable: " + error.localizedDescription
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
            ResourceReferenceLinks(entry: entry)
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
    package let drops: [String]
    package let materials: MaterialLibrary?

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
            if !drops.isEmpty { ResourceDropsCard(identifiers: drops, materials: materials) }
            if showsLinks { ResourceReferenceLinks(entry: entry) }

        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    package init(
        entry: ResourceGuide.Entry, showsSummary: Bool = true, recipes: [ResourceRecipes.Recipe] = [], drops: [String] = [], materials: MaterialLibrary? = nil,
        showsLinks: Bool = true, showsBlockStates: Bool = true
    ) {
        self.showsLinks = showsLinks
        self.showsBlockStates = showsBlockStates
        self.entry = entry
        self.showsSummary = showsSummary
        self.recipes = recipes
        self.drops = drops
        self.materials = materials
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
    var body: some View {
        HStack(spacing: Appearance.grid) {
            if let source = entry.source {
                Link(destination: source) { ActionIcon("link").font(.system(size: 16, weight: .medium)).frame(width: 20, height: 20) }
                    .buttonStyle(PixelButtonStyle(horizontalPadding: 4)).accessibilityLabel("Read official Minecraft source").hoverHint(
                        "Minecraft.net source\nOpen the official reference for this resource.")
            }
            if let url = entry.wiki {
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
    @Environment(\.dismiss) private var dismiss
    @State private var selected: String?
    @State private var selectedKind: String?
    @State private var browser: ResourceBrowserSession
    package init(
        guide: ResourceGuide, selected: String? = nil, materials: MaterialLibrary? = nil, failed: ((Error) -> Void)? = nil,
        export: ((ResourceTexture) -> Void)? = nil
    ) {
        self.guide = guide
        self.materials = materials
        self.failed = failed
        self.export = export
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
                        ResourceReference(entry: entry, materials: materials, failed: failed, export: export, kind: selectedKind)
                    } else {
                        Text("No matching resources").font(Appearance.note)
                    }
                }.frame(maxWidth: .infinity)
            }
        }.padding(16).frame(width: 650, height: 520).foregroundStyle(Appearance.ink).background(Appearance.paper)
    }
}
