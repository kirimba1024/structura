import SwiftUI

struct ResourcePicker: View {
    @Binding var identifier: String
    let materials: MaterialLibrary?
    var kind: String? = "item"
    @FocusState private var focused: Bool
    @State private var suggestions: [ResourceGuide.Entry] = []
    @State private var images: [String: CGImage] = [:]
    private static let worker = WorkPool(name: "Resource suggestions",count: 1,priority: .maintenance)

    var body: some View {
        VStack(alignment: .leading,spacing: 2) {
            HStack(spacing: 6) {
                icon(identifier)
                TextField("Name or ID",text: $identifier).modifier(PixelTextFieldAppearance())
                    .focused($focused).onSubmit {
                        if kind == "block",identifier.contains("[") { focused = false }
                        else {
                            if let first = suggestions.first { choose(first) }
                        }
                    }
            }
            if focused {
                ForEach(suggestions) { entry in
                    Button { choose(entry) } label: {
                        HStack(spacing: 6) {
                            icon(entry.id)
                            VStack(alignment: .leading,spacing: 1) {
                                Text(entry.name).lineLimit(1)
                                Text(entry.id).font(.system(size: 10)).foregroundStyle(Appearance.muted).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }.padding(3).frame(maxWidth: .infinity,alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(.plain).help(entry.description)
                }
            }
        }.font(Appearance.note).task(id: identifier) { await update() }
    }

    private func icon(_ id: String) -> some View {
        Group {
            if let image = images[id] {
                Image(decorative: image,scale: 1).resizable().interpolation(.none).scaledToFit()
            } else { Text("?").foregroundStyle(Appearance.muted) }
        }.frame(width: 26,height: 26)
    }

    private func choose(_ entry: ResourceGuide.Entry) {
        identifier = entry.id
        focused = false
    }

    private func update() async {
        let query = identifier,kind = kind,materials = materials
        do {
            try await Task.sleep(for: .milliseconds(60))
            let ready = try await Self.worker.runCancellable { check in
                let guide = try materials?.guide ?? ResourceGuide.catalog.get()
                let term = kind == "block" ? query.split(separator: "[",maxSplits: 1).first.map(String.init) ?? "" : query
                let entries = guide.search(term,kind: kind,limit: 6)
                var pixels: [String: RasterImage] = [:]
                for id in Set(entries.map(\.id)+[query]) {
                    try check()
                    let iconID = kind == "block" ? (try? BlockState(identifier: id))?.name ?? id : id
                    if let materials,let image = try? InventoryItemIcon.image(iconID,materials: materials) { pixels[id] = image }
                }
                return (entries,pixels)
            }
            guard !Task.isCancelled,identifier == query else { return }
            suggestions = ready.0
            images = ready.1.compactMapValues { PixelImage.rgba(Data($0.pixels),width: $0.width,height: $0.height) }
        } catch {}
    }
}
