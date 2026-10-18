import PixelUI
import Meshing
import Assets
import SwiftUI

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
    @State private var preview = CatalogPreview()
    package init(entry: ResourceGuide.Entry,materials: MaterialLibrary?,embedded: Bool = false) { self.entry = entry; self.materials = materials; self.embedded = embedded }
    package var body: some View {
        VStack(alignment: .leading,spacing: 10) {
            HStack(spacing: 12) {
                if let image = preview.frames.first {
                    CatalogThumbnail(image: image,name: entry.name).frame(width: 72,height: 72).padding(4).background(Appearance.highlight)
                }
                if !embedded { VStack(alignment: .leading,spacing: 4) {
                    Text(entry.name).font(Appearance.body)
                    Text(entry.kinds.contains("block") ? "Block" : entry.kinds.contains("entity") ? "Entity" : "Item").font(Appearance.note).foregroundStyle(Appearance.muted)
                } }
            }.frame(maxWidth: .infinity,alignment: embedded ? .center : .leading)
            ResourceGuideCard(entry: entry)
            if !embedded { Text(entry.id).font(.system(size: 10,design: .monospaced)).foregroundStyle(Appearance.muted).textSelection(.enabled)
                .hoverHint("Resource ID\nUse this exact identifier in commands, resource packs and saved data.")
            }
        }.frame(maxWidth: .infinity,alignment: .leading)
            .task(id: entry.id) { await preview.load(entry.id,kind: entry.kinds.contains("block") ? "block" : entry.kinds.contains("entity") ? "entity" : "item",materials: materials,motion: false) }
    }
}

package struct ResourceGuideCard: View {
    package let entry: ResourceGuide.Entry
    package let showsSummary: Bool

    package var body: some View {
        VStack(alignment: .leading,spacing: 6) {
            if showsSummary,!entry.description.isEmpty {
                Text(entry.description).font(Appearance.note).fixedSize(horizontal: false,vertical: true)
            }
            if showsSummary,entry.description.isEmpty,let group = entry.groupDescription {
                Text(group).font(Appearance.note).fixedSize(horizontal: false,vertical: true)
            }
            if !entry.properties.isEmpty {
                Text("Appearance settings").font(Appearance.note)
                ForEach(entry.properties.keys.sorted(),id: \.self) { key in
                    HStack(alignment: .top,spacing: 8) {
                        Text(propertyTitle(key)).frame(maxWidth: .infinity,alignment: .leading)
                        Text(entry.properties[key]!.map { $0 == "true" ? "Yes" : $0 == "false" ? "No" : $0 }.joined(separator: " · ")).foregroundStyle(Appearance.muted).frame(maxWidth: .infinity,alignment: .trailing)
                    }.font(Appearance.note).fixedSize(horizontal: false,vertical: true)
                        .hoverHint("Saved appearance · "+key+"\nThese are the values supported by the Minecraft "+(entry.stateCatalogVersion ?? "block-state")+" catalog. Properties changes the selected block; this reference does not edit it.")
                }
            }
            if let url = entry.wiki { Link("Read on Minecraft Wiki ↗",destination: url).font(Appearance.note) }
        }.frame(maxWidth: .infinity,alignment: .leading)
    }
    package init(entry: ResourceGuide.Entry,showsSummary: Bool = true) {
        self.entry = entry; self.showsSummary = showsSummary
    }
    private func propertyTitle(_ key: String) -> String {
        ["snowy":"Snow-covered sides","waterlogged":"Contains water","facing":"Facing direction","axis":"Grain direction","half":"Upper or lower part","age":"Growth stage","type":"Shape variant"][key]
            ?? key.replacingOccurrences(of: "_",with: " ").capitalized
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
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            TextField("Search blocks, items, entities and categories",text: $search).modifier(PixelTextFieldAppearance())
            HStack(alignment: .top,spacing: 12) {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading,spacing: 2) {
                            ForEach(matches) { entry in
                                Button { selected = entry.id } label: {
                                    VStack(alignment: .leading,spacing: 2) {
                                        Text(entry.name).font(Appearance.note)
                                        Text(entry.kinds.sorted().joined(separator: " · ")).font(.system(size: 10)).foregroundStyle(Appearance.muted)
                                    }.frame(maxWidth: .infinity,alignment: .leading).padding(6)
                                        .background(selected == entry.id ? Appearance.highlight : Appearance.paper).contentShape(Rectangle())
                                }.buttonStyle(.plain).id(entry.id)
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
            Text("\(guide.entries.count.formatted()) resources · states, groups and available descriptions work offline").font(Appearance.note)
        }.padding(16).frame(width: 650,height: 520).foregroundStyle(Appearance.ink).background(Appearance.paper).disclosureGroupStyle(PixelDisclosureStyle())
    }
}
