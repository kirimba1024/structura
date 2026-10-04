import SwiftUI

struct ResourceGuideCard: View {
    let entry: ResourceGuide.Entry

    var body: some View {
        VStack(alignment: .leading,spacing: 6) {
            Text(entry.description).font(Appearance.note).fixedSize(horizontal: false,vertical: true)
            if !entry.tags.isEmpty {
                DisclosureGroup("Categories · \(entry.tags.count)") {
                    Text(entry.tags.joined(separator: "\n")).font(Appearance.note).textSelection(.enabled)
                }
            }
            if let url = entry.wiki { Link("Read on Minecraft Wiki ↗",destination: url).font(Appearance.note) }
        }.frame(maxWidth: .infinity,alignment: .leading)
    }
}

struct ResourceGuidePanel: View {
    let guide: ResourceGuide
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var selected: String?
    init(guide: ResourceGuide,selected: String? = nil) {
        self.guide = guide
        _selected = State(initialValue: selected)
    }
    private var matches: [ResourceGuide.Entry] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return query.isEmpty ? guide.entries : guide.entries.filter {
            $0.name.localizedCaseInsensitiveContains(query) || $0.id.localizedCaseInsensitiveContains(query) || $0.tags.contains { $0.localizedCaseInsensitiveContains(query) }
        }
    }

    var body: some View {
        VStack(alignment: .leading,spacing: 10) {
            HStack {
                Text("Minecraft reference").font(Appearance.title)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            TextField("Search blocks, items, entities and categories",text: $search).textFieldStyle(PixelTextFieldStyle())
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
                            if !entry.properties.isEmpty {
                                Text("Available block states").font(Appearance.body)
                                ForEach(entry.properties.keys.sorted(),id: \.self) { key in
                                    Text(key+": "+entry.properties[key]!.joined(separator: ", ")).font(Appearance.note).fixedSize(horizontal: false,vertical: true)
                                }
                            }
                        }.frame(maxWidth: .infinity,alignment: .leading)
                    } else { Text("No matching resources").font(Appearance.note) }
                }.frame(maxWidth: .infinity)
            }
            Text("\(guide.entries.count.formatted()) resources · descriptions and game catalog available offline").font(Appearance.note)
        }.padding(16).frame(width: 650,height: 520).foregroundStyle(Appearance.ink).background(Appearance.paper).disclosureGroupStyle(PixelDisclosureStyle())
    }
}
