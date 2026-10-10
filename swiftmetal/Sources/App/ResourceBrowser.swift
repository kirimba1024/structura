import SwiftUI

struct ResourceBrowser: View {
    @Bindable var browser: ResourceBrowserSession
    let selected: String
    let choose: (ResourceGuide.Entry) -> Void
    @State private var hovered: String?
    @FocusState private var searching: Bool
    @Environment(\.dismiss) private var dismiss
    private let columns = Array(repeating: GridItem(.flexible(),spacing: 4),count: 6)

    var body: some View {
        VStack(alignment: .leading,spacing: 8) {
            HStack {
                Text(browser.title).font(Appearance.body)
                Spacer()
                Button("Close") { dismiss() }.buttonStyle(PixelButtonStyle()).keyboardShortcut(.cancelAction)
            }
            TextField("Search names, IDs or categories",text: $browser.search)
                .modifier(PixelTextFieldAppearance()).focused($searching)
            HStack {
                Text("Category")
                Picker("Category",selection: $browser.category) {
                    Text("All").tag(String?.none)
                    ForEach(browser.content?.categories ?? []) { category in
                        Text(category.name+" · \(category.count)").tag(Optional(category.id))
                    }
                }.labelsHidden().frame(maxWidth: .infinity)
            }.frame(height: Appearance.controlHeight)
            ScrollView {
                LazyVGrid(columns: columns,spacing: 4) {
                    ForEach(browser.content?.entries ?? []) { entry in
                        Button {
                            guard browser.isCurrent else { return }
                            choose(entry); dismiss()
                        } label: {
                            Group {
                                if let image = browser.images[entry.id] {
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
            VStack(alignment: .leading,spacing: 2) {
                if let entry = browser.content?.entries.first(where: { $0.id == (hovered ?? selected) }) {
                    Text(entry.name).lineLimit(1)
                    Text(entry.id).foregroundStyle(Appearance.muted).lineLimit(1)
                } else {
                    Text(browser.loading ? "Loading resources…" : browser.error.isEmpty ? "Choose an icon to use it" : browser.error)
                        .fixedSize(horizontal: false,vertical: true)
                }
            }.frame(height: 34,alignment: .topLeading)
            HStack(spacing: 8) {
                Button("Previous") { browser.turnPage(-1) }.disabled(!browser.isCurrent || browser.page == 0)
                Spacer(minLength: 0)
                Text("\(browser.content?.total ?? 0) · \((browser.content?.index ?? 0)+1)/\(browser.content?.count ?? 1)")
                Spacer(minLength: 0)
                Button("Next") { browser.turnPage(1) }.disabled(!browser.isCurrent || browser.page+1 >= (browser.content?.count ?? 1))
            }.buttonStyle(PixelButtonStyle())
        }.padding(12).frame(width: 416,height: 496).font(Appearance.note)
            .foregroundStyle(Appearance.ink).background(Appearance.paper)
            .task(id: browser.request) { await browser.update() }
            .onAppear { searching = true }
    }
}
