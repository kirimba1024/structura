import PixelUI
import Meshing
import Assets
import SwiftUI

package struct ResourceBrowser: View {
    @Bindable  package var browser: ResourceBrowserSession
    package let selected: String
    package let choose: (ResourceGuide.Entry) -> Void
    var showsHeader: Bool
    var embedded: Bool
    @State private var hovered: String?
    @FocusState private var searching: Bool
    @Environment(\.dismiss) private var dismiss
    private var columns: [GridItem] {
        embedded ? [GridItem(.adaptive(minimum: 48), spacing: 4)] : Array(repeating: GridItem(.flexible(), spacing: 4), count: 6)
    }

    package var body: some View {
        Group {
            if embedded {
                GeometryReader { geometry in
                    content.onChange(of: geometry.size, initial: true) { _, size in
                        let columns = max(1, Int((size.width - 20) / 52))
                        let rows = max(1, Int((size.height - 134) / 48))
                        browser.pageSize = columns * rows
                    }
                }
            } else {
                content.frame(width: 416, height: showsHeader ? 496 : 456)
            }
        }.font(Appearance.note).foregroundStyle(Appearance.ink).background(Appearance.paper)
            .task(id: browser.request) { await browser.update() }
            .onAppear { searching = !embedded }
    }

    private var content: some View {
        VStack(alignment: .leading,spacing: 8) {
            if showsHeader && !embedded {
                HStack {
                Text(browser.title).font(Appearance.body)
                Spacer()
                Button("Close") { dismiss() }.buttonStyle(PixelButtonStyle()).keyboardShortcut(.cancelAction)
            } }
            TextField("Search names, IDs or categories",text: $browser.search)
                .modifier(PixelTextFieldAppearance()).focused($searching)
            ScrollView(.horizontal) {
                HStack(spacing: 4) {
                    Button("All") { browser.category = nil }.buttonStyle(PixelButtonStyle(selected: browser.category == nil))
                    ForEach(browser.content?.categories ?? []) { category in
                        Button { browser.category = category.id } label: {
                            if let image = browser.groupImages[category.id] {
                                Image(decorative: image,scale: 1).resizable().interpolation(.none).frame(width: 24,height: 24)
                            } else { Text(category.name).font(.system(size: 9)) }
                        }.buttonStyle(PixelButtonStyle(selected: browser.category == category.id))
                            .help(category.name+" · \(category.count)").accessibilityLabel(category.name)
                    }
                }
            }.scrollIndicators(.hidden).frame(height: 28)
            ScrollView {
                LazyVGrid(columns: columns,spacing: 4) {
                    ForEach(browser.content?.entries ?? []) { entry in
                        Button {
                            guard browser.isCurrent else { return }
                            choose(entry)
                            if !embedded { dismiss() }
                        } label: {
                            Group {
                                if let image = browser.images[entry.id],!["minecraft:air","minecraft:cave_air","minecraft:void_air","minecraft:structure_void"].contains(entry.id) {
                                    Image(decorative: image,scale: 1).resizable().interpolation(.none).scaledToFit()
                                } else {
                                    Text(entry.name).font(.system(size: 9)).lineLimit(2).multilineTextAlignment(.center)
                                }
                            }.frame(width: 32,height: 32).padding(6).frame(maxWidth: .infinity)
                                .background(entry.id == selected ? Appearance.highlight : Appearance.input)
                                .border(entry.id == selected ? Appearance.accent : Appearance.muted,width: 1)
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain).disabled(!browser.isCurrent)
                            .help(entry.name+"\n"+entry.id).accessibilityLabel(entry.name+", "+entry.id)
                            .onHover { hovered = $0 ? entry.id : nil }
                    }
                }
                if browser.content?.total == 0 && !browser.loading { Text("No matching resources").padding(.top,12) }
            }.frame(maxWidth: .infinity,maxHeight: .infinity)
            HStack(spacing: 4) {
                VStack(alignment: .leading, spacing: 2) {
                    if let entry = browser.content?.entries.first(where: { $0.id == (hovered ?? selected) }) {
                        Text(entry.name).lineLimit(1)
                        Text(entry.id).foregroundStyle(Appearance.muted).lineLimit(1)
                    } else {
                        Text(browser.loading ? "Loading resources…" : browser.error.isEmpty ? categoryName : browser.error).lineLimit(2)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 4) {
                    Button {
                        browser.turnPage(-1)
                    } label: {
                        Image(systemName: "chevron.left")
                    }
                    .disabled(!browser.isCurrent || browser.page == 0).help("Previous page").accessibilityLabel("Previous page")
                    Text("\(browser.content?.total ?? 0) · \((browser.content?.index ?? 0)+1)/\(browser.content?.count ?? 1)").lineLimit(1)
                    Button {
                        browser.turnPage(1)
                    } label: {
                        Image(systemName: "chevron.right")
                    }
                    .disabled(!browser.isCurrent || browser.page + 1 >= (browser.content?.count ?? 1)).help("Next page").accessibilityLabel("Next page")
                }.buttonStyle(PixelButtonStyle())
            }.frame(height: 34)
        }.padding(12)
    }

    private var categoryName: String {
        browser.category
            ?? (browser.kind == "item" ? "All items" : browser.kind == "block" ? "All blocks" : browser.kind == "entity" ? "All entities" : "All resources")
    }

    package init(
        browser: ResourceBrowserSession, selected: String, showsHeader: Bool = true, embedded: Bool = false, choose: @escaping (ResourceGuide.Entry) -> Void
    ) {
        self.browser = browser
        self.selected = selected
        self.choose = choose
        self.showsHeader = showsHeader
        self.embedded = embedded
    }
}
