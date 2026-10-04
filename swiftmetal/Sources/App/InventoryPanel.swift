import SwiftUI

struct InventoryPanel: View {
    @Binding var text: String
    let dataVersion: Int
    var materials: MaterialLibrary?

    var body: some View {
        DisclosureGroup("Inventory…") {
            InventoryGridPanel(text: $text,dataVersion: dataVersion,materials: materials)
            InventorySlotEditor(text: $text,dataVersion: dataVersion)
        }
    }
}

struct InventorySlotEditor: View {
    @Binding var text: String
    let dataVersion: Int
    @State private var slot = 0
    @State private var item = "minecraft:stone"
    @State private var count = 1
    @State private var message = "Read a slot, edit it, then Preview NBT. A count of 0 removes the slot."

    var body: some View {
        DisclosureGroup("Slot fields…") {
            HStack {
                Text("Slot"); TextField("Slot",value: $slot,format: .number).frame(width: 48)
                Button("Read") {
                    do {
                        let value = try InventoryEditing.items(SNBT.decode(text)).first { $0["Slot"]?.integer == slot }
                        item = value?["id"]?.text ?? "minecraft:stone"; count = (value?["count"] ?? value?["Count"])?.integer ?? 0
                        message = value == nil ? "Empty slot" : "Other item fields will be preserved"
                    } catch { message = error.localizedDescription }
                }
                Text("Count"); TextField("Count",value: $count,format: .number).frame(width: 48)
            }
            TextField("Item id",text: $item)
            Button("Update NBT text") {
                do {
                    text = try SNBT.encode(InventoryEditing.update(SNBT.decode(text),slot: slot,item: item,count: count,dataVersion: dataVersion))
                    message = "NBT text updated. Choose Preview NBT, then Apply."
                } catch { message = error.localizedDescription }
            }
            Text(message).font(.system(size: 11)).fixedSize(horizontal: false,vertical: true)
        }
    }
}
