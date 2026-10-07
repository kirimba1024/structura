import SwiftUI

struct InventoryGridPanel: View {
    @Binding var text: String
    let dataVersion: Int
    var key = "Items"
    var materials: MaterialLibrary?
    var acceptance = "Preview NBT, then Apply to accept."
    @State private var entries: [Int: NBT] = [:]
    @State private var slots = Array(0..<27)
    @State private var selected = 0
    @State private var item = "minecraft:stone"
    @State private var count = 1
    @State private var message = ""
    @State private var icons: [String: CGImage] = [:]
    @State private var iconFingerprint: Data?
    @State private var loot = false
    private static let worker = WorkPool(name: "Inventory",count: 1,priority: .interactive)

    var body: some View {
        VStack(alignment: .leading,spacing: 8) {
            if loot { PanelNote("Loot has not been generated in this container. The stored slots below are empty until Minecraft opens it.") }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(),spacing: 2),count: 9),spacing: 2) {
                ForEach(slots,id: \.self) { slot in
                    Button { choose(slot) } label: {
                        ZStack(alignment: .bottomTrailing) {
                            if let name = entries[slot]?["id"]?.text {
                                if let icon = icons[name] {
                                    Image(decorative: icon,scale: 1).resizable().interpolation(.none).scaledToFit().padding(2)
                                } else {
                                    Text(String(ObjectNames.display(name).prefix(2))).font(Appearance.note).frame(maxWidth: .infinity,maxHeight: .infinity,alignment: .center)
                                }
                                if let amount = (entries[slot]?["count"] ?? entries[slot]?["Count"])?.integer {
                                    Text(String(amount)).font(.system(size: 10,weight: .bold,design: .monospaced)).padding(1).background(Appearance.paper.opacity(0.85))
                                }
                            } else {
                                Text(String(slot)).font(.system(size: 9)).foregroundStyle(Appearance.muted).padding(2)
                            }
                        }.frame(height: 30).frame(maxWidth: .infinity).background(Appearance.input)
                            .border(selected == slot ? Appearance.accent : Appearance.muted,width: selected == slot ? 2 : 1).contentShape(Rectangle())
                    }.buttonStyle(.plain).help(slotHelp(slot)).accessibilityLabel(slotHelp(slot))
                }
            }
            Text("Slot \(selected) · \(entries[selected] == nil ? "Empty" : ObjectNames.display(entries[selected]?["id"]?.text ?? ""))").font(Appearance.note)
            ResourcePicker(identifier: $item,materials: materials)
            HStack(spacing: 4) {
                Text("Count").font(Appearance.note)
                TextField("Count",value: $count,formatter: Formatter.blockCoordinate).modifier(PixelTextFieldAppearance()).frame(width: 60)
                Button("Set slot") { update(count) }
                Button("Empty") { update(0) }
            }.buttonStyle(PixelButtonStyle(expands: true))
            if !message.isEmpty { PanelNote(message) }
            DisclosureGroup("Item data…") {
                if let entry = entries[selected],let details = try? SNBT.encode(entry) {
                    Text(details).font(.system(size: 11,design: .monospaced)).textSelection(.enabled).fixedSize(horizontal: false,vertical: true)
                } else { PanelNote("Select an occupied slot to inspect its components and NBT.") }
            }
        }.task(id: text) { await refresh() }
    }

    private func slotHelp(_ slot: Int) -> String {
        "Slot \(slot): "+(entries[slot]?["id"]?.text.map(ObjectNames.display) ?? "Empty")
    }

    private func choose(_ slot: Int) {
        selected = slot
        item = entries[slot]?["id"]?.text ?? "minecraft:stone"
        count = (entries[slot]?["count"] ?? entries[slot]?["Count"])?.integer ?? 1
    }

    private func update(_ amount: Int) {
        do {
            text = try SNBT.encode(InventoryEditing.update(SNBT.decode(text),slot: selected,item: item,count: amount,dataVersion: dataVersion,key: key))
            message = "Slot updated in the NBT draft. \(acceptance) Other item fields are preserved."
        } catch { message = error.localizedDescription }
    }

    private func refresh() async {
        let source = text,key = key,materials = materials
        let cachedNames = iconFingerprint == materials?.fingerprint ? Set(icons.keys) : []
        do {
            try await Task.sleep(for: .milliseconds(35))
            let result = try await Self.worker.runCancellable { check in
                let root = try SNBT.decode(source)
                let values = try InventoryEditing.items(root,key: key)
                let entries = Dictionary(uniqueKeysWithValues: values.map { ($0["Slot"]!.integer!,$0) })
                let largest = values.map { $0["Slot"]!.integer! }.filter { $0 >= 0 && $0 < 100 }.max() ?? 0
                let capacity = InventoryEditing.capacity(root,key: key)
                let slots = Array(0..<max(capacity,largest+1))+(key == "Inventory" ? [100,101,102,103,-106] : [])
                var images: [String: RasterImage] = [:]
                if let materials {
                    for name in Set(values.compactMap { $0["id"]?.text }).subtracting(cachedNames) {
                        try check()
                        if let image = try? InventoryItemIcon.image(name,materials: materials) { images[name] = image }
                    }
                }
                return (entries,slots,images,root["LootTable"]?.text != nil)
            }
            guard !Task.isCancelled,text == source else { return }
            entries = result.0; slots = result.1; loot = result.3
            if iconFingerprint != materials?.fingerprint || icons.count > 256 { icons = [:] }
            iconFingerprint = materials?.fingerprint
            for (name,value) in result.2 { icons[name] = PixelImage.rgba(Data(value.pixels),width: value.width,height: value.height) }
            choose(slots.contains(selected) ? selected : slots.first ?? 0)
        } catch is CancellationError {}
        catch { message = error.localizedDescription }
    }
}
