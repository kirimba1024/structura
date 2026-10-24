import PixelUI
import Meshing
import Assets
import Concurrency
import WorldModel
import SwiftUI
import AppKit

package struct ResourceInfoButton: View {
    package let entry: ResourceGuide.Entry
    package let materials: MaterialLibrary?
    @State private var shown = false
    package init(entry: ResourceGuide.Entry,materials: MaterialLibrary? = nil) { self.entry = entry; self.materials = materials }
    package var body: some View {
        Button { shown.toggle() } label: { Image(systemName: "info.circle").font(.system(size: 14)) }
            .buttonStyle(.plain).frame(width: 24,height: Appearance.controlHeight)
            .hoverHint("About "+entry.name+"\nRead a short description, inspect a resource preview and appearance settings, or open the Minecraft Wiki.")
            .accessibilityLabel("About "+entry.name)
            .hintPopover(isPresented: $shown) {
                ScrollView {
                    ResourceReference(entry: entry,materials: materials).padding(12)
                }.frame(width: 320,height: 320).foregroundStyle(Appearance.ink).background(Appearance.paper)
                    .disclosureGroupStyle(PixelDisclosureStyle())
            }
    }
}

package struct ResourceReference: View {
    package let entry: ResourceGuide.Entry
    package let materials: MaterialLibrary?
    package let embedded: Bool
    package let entity: WorldEntity?
    package let failed: ((Error) -> Void)?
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
        let entity: WorldEntity?
        let materials: Data?
    }
    private struct DetailsRequest: Equatable {
        let id: String
        let materials: Data?
    }
    package init(entry: ResourceGuide.Entry,materials: MaterialLibrary?,embedded: Bool = false,entity: WorldEntity? = nil,failed: ((Error) -> Void)? = nil,selectedDetails: AnyView? = nil,selectedActions: AnyView? = nil) {
        self.entry = entry; self.materials = materials; self.embedded = embedded; self.entity = entity; self.failed = failed; self.selectedDetails = selectedDetails; self.selectedActions = selectedActions
    }
    package var body: some View {
        VStack(alignment: .leading,spacing: 10) {
            HStack(alignment: .top,spacing: 12) {
                CatalogThumbnail(image: preview.frames.first,name: entry.name,smooth: true).frame(width: 96,height: 96)
                if embedded {
                    VStack(alignment: .leading,spacing: 6) {
                        Text(entry.summary).font(Appearance.note).fixedSize(horizontal: false,vertical: true)
                        if let entity { ResourceEntityFacts(entity: entity) }
                        referenceActions
                        identifier
                        if let selectedDetails { selectedDetails }
                    }.frame(maxWidth: .infinity,alignment: .leading)
                }
                else {
                    VStack(alignment: .leading,spacing: 6) {
                        Text(entry.name).font(Appearance.body).hoverHint(entry.id)
                        Text(entry.summary).font(Appearance.note).fixedSize(horizontal: false,vertical: true)
                        referenceActions
                        identifier
                    }.frame(maxWidth: .infinity,alignment: .leading)
                }
            }.frame(maxWidth: .infinity,alignment: .leading)
            if gallery {
                ResourceTexturesPanel(states: entry.kinds.contains("block") ? [BlockState(name: entry.id,properties: [:])] : [],items: entry.kinds.contains("item") && !entry.kinds.contains("block") ? [entry.id] : [],entity: entity,materials: materials,failed: failed)
            }
            if !embedded,let entity { ResourceEntityFacts(entity: entity) }
            ResourceGuideCard(entry: entry,showsSummary: false,recipes: recipes,drops: drops,materials: materials,showsLinks: false,showsBlockStates: !embedded)
            if !recipeError.isEmpty { Text(recipeError).font(Appearance.note).foregroundStyle(Appearance.secondaryInk) }

        }.frame(maxWidth: .infinity,alignment: .leading)
            .task(id: Request(id: entry.id,entity: entity,materials: materials?.fingerprint)) {
                await preview.load(entry.id,kind: entry.kinds.contains("block") ? "block" : entry.kinds.contains("entity") ? "entity" : "item",materials: materials,motion: false,views: 1,entity: entity,side: 192)
            }
            .task(id: DetailsRequest(id: entry.id,materials: materials?.fingerprint)) {
                if detailsFor != entry.id { recipes = []; drops = []; recipeError = ""; detailsFor = entry.id }
                guard !Task.isCancelled else { return }
                guard let source = materials?.guide?.recipes else { recipes = []; drops = []; recipeError = ""; return }
                do {
                    let id = entry.id
                    let ready = try await WorkPool.inventory.runCancellable { check in try source.recipes(for: id,check: check) }
                    guard !Task.isCancelled else { return }
                    var nextDrops: [String] = []
                    if entry.kinds.contains("entity") || entry.kinds.contains("block") {
                        let entity = entry.kinds.contains("entity")
                        let ready = try await WorkPool.inventory.runCancellable { check in try source.drops(for: id,entity: entity,check: check) }
                        guard !Task.isCancelled else { return }
                        nextDrops = ready
                    }
                    recipes = ready; drops = nextDrops; recipeError = ""
                } catch is CancellationError {} catch { recipeError = "Resource details unavailable: "+error.localizedDescription; failed?(error) }
            }
    }
    private var identifier: some View {
        Text(entry.id).font(.system(size: 10,design: .monospaced)).lineLimit(1).truncationMode(.middle)
            .textSelection(.enabled).hoverHint(entry.id)
    }

    private var referenceActions: some View {
        HStack(spacing: 4) {
            if !embedded { IconActionButton("square.grid.2x2",title: "Textures",detail: "Inspect the original resource images.",selected: gallery,disabledReason: materials == nil ? "Load Minecraft resources first." : nil) { gallery.toggle() } }
            ResourceReferenceLinks(entry: entry)
            IconActionButton("doc.on.doc",title: "Copy resource ID",detail: entry.id) {
                NSPasteboard.general.clearContents(); NSPasteboard.general.setString(entry.id,forType: .string)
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
        VStack(alignment: .leading,spacing: 6) {
            if showsSummary {
                Text(entry.summary).font(Appearance.note).fixedSize(horizontal: false,vertical: true)
            }
            ForEach(Array(entry.facts.enumerated()),id: \.offset) { _,fact in
                VStack(alignment: .leading,spacing: 2) {
                    Text(fact.title).font(Appearance.note).foregroundStyle(Appearance.secondaryInk)
                    Text(fact.text).font(Appearance.note).fixedSize(horizontal: false,vertical: true)
                }
            }
            if let first = recipes.first {
                ResourceRecipeCard(recipe: first,materials: materials)
                if recipes.count > 1 { DisclosureGroup("More recipes (\(recipes.count-1))") {
                    ForEach(recipes.dropFirst()) { ResourceRecipeCard(recipe: $0,materials: materials) }
                }.font(Appearance.note) }
            }
            if showsBlockStates,!entry.properties.isEmpty {
                DisclosureGroup("Possible block states") {
                ForEach(entry.properties.keys.sorted(),id: \.self) { key in
                    HStack(alignment: .top,spacing: 8) {
                        Text(propertyTitle(key)).frame(maxWidth: .infinity,alignment: .leading)
                        Text(entry.properties[key]!.map { $0 == "true" ? "Yes" : $0 == "false" ? "No" : $0 }.joined(separator: " · ")).foregroundStyle(Appearance.secondaryInk).frame(maxWidth: .infinity,alignment: .trailing)
                    }.font(Appearance.note).fixedSize(horizontal: false,vertical: true)
                        .hoverHint("Possible values · "+key+"\nUse Properties to change the selected block.")
                }
                }.font(Appearance.note)
            }
            if !drops.isEmpty { ResourceDropsCard(identifiers: drops,materials: materials) }
            if showsLinks { ResourceReferenceLinks(entry: entry) }

        }.frame(maxWidth: .infinity,alignment: .leading)
    }
    package init(entry: ResourceGuide.Entry,showsSummary: Bool = true,recipes: [ResourceRecipes.Recipe] = [],drops: [String] = [],materials: MaterialLibrary? = nil,showsLinks: Bool = true,showsBlockStates: Bool = true) {
        self.showsLinks = showsLinks; self.showsBlockStates = showsBlockStates
        self.entry = entry; self.showsSummary = showsSummary; self.recipes = recipes; self.drops = drops; self.materials = materials
    }
    private func propertyTitle(_ key: String) -> String {
        ["snowy":"Snow-covered sides","waterlogged":"Contains water","facing":"Facing direction","axis":"Grain direction","half":"Upper or lower part","age":"Growth stage","type":"Shape variant"][key]
            ?? key.replacingOccurrences(of: "_",with: " ").capitalized
    }
}

private struct ResourceReferenceLinks: View {
    let entry: ResourceGuide.Entry
    var body: some View {
            HStack(spacing: Appearance.grid) {
                if let source = entry.source {
                    Link(destination: source) { Image(systemName: "link").font(.system(size: 16,weight: .medium)).frame(width: 20,height: 20) }
                        .buttonStyle(PixelButtonStyle(horizontalPadding: 4)).accessibilityLabel("Read official Minecraft source").hoverHint("Minecraft.net source\nOpen the official reference for this resource.")
                }
                if let url = entry.wiki {
                    Link(destination: url) { Image(systemName: "book").font(.system(size: 16,weight: .medium)).frame(width: 20,height: 20) }
                        .buttonStyle(PixelButtonStyle(horizontalPadding: 4)).accessibilityLabel("Read on Minecraft Wiki").hoverHint("Minecraft Wiki\nOpen this resource's detailed reference.")
                }
            }
    }
}

package struct ResourceGuidePanel: View {
    package let guide: ResourceGuide
    package let materials: MaterialLibrary?
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var selected: String?
    package init(guide: ResourceGuide,selected: String? = nil,materials: MaterialLibrary? = nil) {
        self.guide = guide; self.materials = materials
        _selected = State(initialValue: selected)
    }
    private var matches: [ResourceGuide.Entry] {
        guide.search(search,limit: guide.entries.count)
    }

    package var body: some View {
        VStack(alignment: .leading,spacing: 10) {
            HStack {
                Text("Minecraft reference").font(Appearance.title)
                Spacer()
                IconActionButton("xmark",title:"Done",detail:"Close the resource reference and return to the current editor. Data stays unchanged.") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            TextField("Search blocks, items, entities and categories",text: $search).modifier(PixelTextFieldAppearance())
            HStack(alignment: .top,spacing: 12) {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading,spacing: 2) {
                            ForEach(matches) { entry in
                                Button { selected = entry.id } label: {
                                    HStack(spacing: 6) {
                                        ResourceIcon(entry.id,kind: entry.kinds.contains("block") ? "block" : entry.kinds.contains("entity") ? "entity" : "item",materials: materials)
                                        Text(entry.name).font(Appearance.note).frame(maxWidth: .infinity,alignment: .leading)
                                    }.padding(4)
                                        .background(selected == entry.id ? Appearance.highlight : Appearance.paper).contentShape(Rectangle())
                                }.buttonStyle(.plain).hoverHint(entry.name+"\n"+entry.id+" · "+entry.kinds.sorted().joined(separator: " · ")).id(entry.id)
                            }
                        }
                    }.onAppear { if let selected { proxy.scrollTo(selected,anchor: .center) } }
                }.frame(width: 210)
                ScrollView {
                    if let entry = guide.entry(selected ?? matches.first?.id ?? "") {
                        ResourceReference(entry: entry,materials: materials)
                    } else { Text("No matching resources").font(Appearance.note) }
                }.frame(maxWidth: .infinity)
            }
            Text("\(guide.entries.count.formatted()) resources").font(Appearance.note)
        }.padding(16).frame(width: 650,height: 520).foregroundStyle(Appearance.ink).background(Appearance.paper).disclosureGroupStyle(PixelDisclosureStyle())
    }
}
