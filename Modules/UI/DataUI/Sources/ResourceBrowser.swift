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
    var canChoose: Bool
    var showsNames: Bool
    var allows3DPreviews: Bool
    @State private var hovered: String?
    @State private var preview = CatalogPreview()
    @AppStorage("catalog3dPreviews") private var models = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var searching: Bool
    @Environment(\.dismiss) private var dismiss
    private var columns: [GridItem] {
        embedded ? [GridItem(.adaptive(minimum: 64),spacing: 4)] : Array(repeating: GridItem(.flexible(),spacing: 4),count: 6)
    }
    private var usesModels: Bool { allows3DPreviews && models }

    package var body: some View {
        content.frame(width: embedded ? nil : 416,height: embedded ? nil : showsHeader ? 496 : 456)
            .frame(maxWidth: embedded ? .infinity : nil,minHeight: embedded ? 0 : nil,maxHeight: embedded ? .infinity : nil)
            .font(Appearance.note).foregroundStyle(Appearance.ink).background(Appearance.paper)
            .task(id: browser.request) { await browser.update() }
            .task(id: usesModels ? hovered : nil) { await preview.load(usesModels ? hovered : nil,kind: browser.kind,materials: browser.materials,motion: !reduceMotion) }
            .onChange(of: usesModels,initial: true) { _,value in browser.models = value }
            .onChange(of: browser.request) { _,_ in hovered = nil }
            .onAppear { if !embedded { searching = true } }
    }

    private var content: some View {
        VStack(alignment: .leading,spacing: 8) {
            if showsHeader {
                HStack {
                Text(browser.title).font(Appearance.body)
                Spacer()
                IconActionButton("xmark",title: "Close resources · Esc",detail: "Close this resource browser without choosing a different resource.") { dismiss() }.keyboardShortcut(.cancelAction)
            } }
            TextField("",text: $browser.search,prompt: Text("Search names, IDs or categories").foregroundStyle(Appearance.secondaryInk))
                .modifier(PixelTextFieldAppearance()).focused($searching).accessibilityLabel("Search names, IDs or categories")
                .hoverHint("Search resources\nTyping searches every category. Select a category to narrow the results.")
            if let notice = browser.catalogNotice {
                Text(notice).foregroundStyle(Appearance.secondaryInk).fixedSize(horizontal: false,vertical: true)
            }
            if allows3DPreviews { HStack {
                PixelIconToggle("cube.transparent",title: "3D previews",detail: "Show 3D models; hover over one to rotate it.",isOn: $models)
                Spacer(minLength: 0)
            }.font(Appearance.note).frame(height: Appearance.controlHeight) }
            ScrollView(.horizontal) {
                HStack(spacing: 4) {
                    IconActionButton("square.grid.2x2",title: "All categories",detail: "Show every category in the current catalog. The selected material and document stay unchanged.",selected: browser.category == nil) { browser.category = nil }
                    ForEach(browser.content?.categories ?? []) { category in
                        Button { browser.category = category.id } label: {
                            if let image = browser.groupImages[category.id] {
                                CatalogThumbnail(image: image,name: category.name).frame(width: 24,height: 24)
                            } else { Text(category.name).font(.system(size: 9)) }
                        }.buttonStyle(PixelButtonStyle(selected: browser.category == category.id))
                            .hoverHint(category.name+" · \(category.count)").accessibilityLabel(category.name)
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
                            VStack(spacing: 2) {
                                CatalogThumbnail(image: ["minecraft:air","minecraft:cave_air","minecraft:void_air","minecraft:structure_void"].contains(entry.id) ? nil : browser.images[entry.id],name: entry.name,
                                frames: preview.identifier == entry.id ? preview.frames : [],kind: browser.kind)
                                    .frame(width: usesModels ? 44 : 32,height: usesModels ? 44 : 32)
                                if showsNames {
                                    Text(entry.name).font(.system(size: 10)).lineLimit(2).multilineTextAlignment(.center).fixedSize(horizontal: false,vertical: true)
                                        .frame(maxWidth: .infinity).frame(height: 26,alignment: .top)
                                }
                            }.padding(showsNames ? 2 : 6).frame(maxWidth: .infinity)
                                .background(entry.id == selected ? Appearance.highlight : Appearance.input)
                                .border(entry.id == selected ? Appearance.accent : Appearance.muted,width: 1)
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain).disabled(!browser.isCurrent || !canChoose)
                            .hoverHint(entry.name+"\n"+entry.id).accessibilityLabel(entry.name+", "+entry.id)
                            .onHover { hovered = $0 ? entry.id : nil }
                    }
                }
                if browser.isCurrent,browser.content?.total == 0 {
                    VStack(alignment: .leading,spacing: 8) {
                        Text(browser.emptyMessage).fixedSize(horizontal: false,vertical: true)
                        if browser.category != nil {
                            Button("Search all categories") { browser.category = nil }.buttonStyle(PixelButtonStyle())
                                .hoverHint("Search all categories\nKeep this query and show matches from every category.")
                        } else {
                            Text("Try another name or ID.").foregroundStyle(Appearance.secondaryInk)
                        }
                    }.frame(maxWidth: .infinity,alignment: .leading).padding(.top,12)
                }
            }.frame(maxWidth: .infinity,minHeight: 0,maxHeight: .infinity)
            HStack(spacing: 4) {
                VStack(alignment: .leading, spacing: 2) {
                    if let entry = browser.content?.entries.first(where: { $0.id == (hovered ?? selected) }) {
                        Text(entry.name).lineLimit(1)
                        Text(entry.id).foregroundStyle(Appearance.secondaryInk).lineLimit(1)
                    } else {
                        Text(browser.loading ? "Loading resources…" : browser.error.isEmpty ? categoryName : browser.error).lineLimit(2)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 4) {
                    IconActionButton("chevron.left",title: "Previous page",detail: "Show the previous page of resources in this category and search.",
                        disabledReason: !browser.isCurrent ? "Wait for the current resource query." : browser.page == 0 ? "This is the first page." : nil) { browser.turnPage(-1) }
                    Text("\(browser.content?.total ?? 0) · \((browser.content?.index ?? 0)+1)/\(browser.content?.count ?? 1)").lineLimit(1)
                    IconActionButton("chevron.right",title: "Next page",detail: "Show the next page of resources in this category and search.",
                        disabledReason: !browser.isCurrent ? "Wait for the current resource query." : browser.page + 1 >= (browser.content?.count ?? 1) ? "This is the last page." : nil) { browser.turnPage(1) }
                }.buttonStyle(PixelButtonStyle())
            }.frame(height: 34)
        }.padding(embedded ? 8 : 12)
    }

    private var categoryName: String {
        browser.category == nil
            ? (browser.kind == "item" ? "All items" : browser.kind == "block" ? "All blocks" : browser.kind == "entity" ? "All entities" : "All resources")
            : browser.categoryName
    }

    package init(
        browser: ResourceBrowserSession, selected: String, showsHeader: Bool = true, embedded: Bool = false, canChoose: Bool = true,
        showsNames: Bool = false,allows3DPreviews: Bool = true,choose: @escaping (ResourceGuide.Entry) -> Void
    ) {
        self.browser = browser
        self.selected = selected
        self.choose = choose
        self.showsHeader = showsHeader; self.embedded = embedded
        self.canChoose = canChoose
        self.showsNames = showsNames; self.allows3DPreviews = allows3DPreviews
    }
}
