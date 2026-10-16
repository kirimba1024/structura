import PixelUI
import Meshing
import Assets
import SwiftUI

package struct ResourceInfoButton: View {
    package let entry: ResourceGuide.Entry
    @State private var shown = false
    package init(entry: ResourceGuide.Entry) { self.entry = entry }
    package var body: some View {
        Button { shown.toggle() } label: { Image(systemName: "info.circle").font(.system(size: 14)) }
            .buttonStyle(.plain).frame(width: 24,height: Appearance.controlHeight)
            .help(entry.description.isEmpty ? entry.name+" · "+entry.id : entry.description)
            .accessibilityLabel("About "+entry.name)
            .popover(isPresented: $shown) {
                ScrollView {
                    VStack(alignment: .leading,spacing: 8) {
                        Text(entry.name).font(Appearance.body)
                        Text(entry.id).font(Appearance.note).textSelection(.enabled)
                        ResourceGuideCard(entry: entry)
                    }.padding(12)
                }.frame(width: 320,height: 320).foregroundStyle(Appearance.ink).background(Appearance.paper)
                    .disclosureGroupStyle(PixelDisclosureStyle())
            }
    }
}

package struct ResourceGuideCard: View {
    package let entry: ResourceGuide.Entry

    package var body: some View {
        VStack(alignment: .leading,spacing: 6) {
            if entry.description.isEmpty {
                Text("No individual description available").font(Appearance.note).foregroundStyle(Appearance.muted)
            } else {
                Text("Description").font(Appearance.note)
                Text(entry.description).font(Appearance.note).fixedSize(horizontal: false,vertical: true)
            }
            if let group = entry.groupDescription {
                Text("About this group").font(Appearance.note)
                Text(group).font(Appearance.note).fixedSize(horizontal: false,vertical: true)
            }
            if !entry.properties.isEmpty {
                Text("Block states · allowed values").font(Appearance.note)
                ForEach(entry.properties.keys.sorted(),id: \.self) { key in
                    Text(key+": "+entry.properties[key]!.joined(separator: ", ")).font(Appearance.note).fixedSize(horizontal: false,vertical: true)
                }
            } else if entry.kinds.contains("block") {
                Text(entry.stateCatalogVersion == nil ? "State properties are not available in this catalog" : "No state properties in this catalog").font(Appearance.note).foregroundStyle(Appearance.muted)
            }
            if let version = entry.stateCatalogVersion { Text("State catalog: Minecraft \(version)").font(Appearance.note).foregroundStyle(Appearance.muted) }
            if !entry.tags.isEmpty {
                DisclosureGroup("Categories · \(entry.tags.count)") {
                    Text(entry.tags.joined(separator: "\n")).font(Appearance.note).textSelection(.enabled)
                }
            }
            if let url = entry.wiki { Link("Read on Minecraft Wiki ↗",destination: url).font(Appearance.note) }
        }.frame(maxWidth: .infinity,alignment: .leading)
    }
    package init(entry: ResourceGuide.Entry) {
        self.entry = entry
    }
}

package struct ResourceGuidePanel: View {
    package let guide: ResourceGuide
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var selected: String?
    package init(guide: ResourceGuide,selected: String? = nil) {
        self.guide = guide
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
                        VStack(alignment: .leading,spacing: 12) {
                            Text(entry.name).font(Appearance.body)
                            Text(entry.id).font(Appearance.note).textSelection(.enabled)
                            ResourceGuideCard(entry: entry)
                        }.frame(maxWidth: .infinity,alignment: .leading)
                    } else { Text("No matching resources").font(Appearance.note) }
                }.frame(maxWidth: .infinity)
            }
            Text("\(guide.entries.count.formatted()) resources · states, groups and available descriptions work offline").font(Appearance.note)
        }.padding(16).frame(width: 650,height: 520).foregroundStyle(Appearance.ink).background(Appearance.paper).disclosureGroupStyle(PixelDisclosureStyle())
    }
}
