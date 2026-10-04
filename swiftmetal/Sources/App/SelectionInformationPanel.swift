import SwiftUI

struct SelectionInformationPanel: View {
    @ObservedObject var editing: EditingSession

    var body: some View {
        VStack(alignment: .leading,spacing: 6) {
            if let guide = editing.exportMaterials?.guide,let id = editing.selectedEntity?.id ?? editing.selectionState?.name,let entry = guide.entry(id) {
                ResourceGuideCard(entry: entry)
            }
            if let entity = editing.selectedEntity { savedValues(entity.data) }
            if let state = editing.selectionState {
                Text(state.name).font(Appearance.note).textSelection(.enabled)
                ForEach(state.properties.keys.sorted(),id: \.self) { key in
                    HStack { Text(key); Spacer(); Text(state.properties[key] ?? "") }.font(Appearance.note)
                }
                if let object = editing.selectionObject {
                    savedValues(object)
                    Button(InventoryEditing.containsInventory(object) ? "Open inventory" : "Open block data") {
                        editing.showsInventory = true
                        editing.inspectBlock()
                    }.buttonStyle(PixelButtonStyle(expands: true)).disabled(editing.busy || editing.preview != nil)
                    if editing.showsInventory,editing.inspectedObject {
                        if InventoryEditing.containsInventory(object) {
                            InventoryGridPanel(text: $editing.objectNBT,dataVersion: editing.inspectedDataVersion,materials: editing.exportMaterials)
                        }
                        Button("Preview changes") { editing.proposeNBT() }
                            .buttonStyle(PixelButtonStyle(expands: true)).disabled(editing.busy || editing.preview != nil)
                        DisclosureGroup("Raw block data…") { NBTTreePanel(text: $editing.objectNBT,expanded: true) }
                    }
                }
            }
        }.frame(maxWidth: .infinity,alignment: .leading)
    }

    private func savedValues(_ root: NBT) -> some View {
        let fields = ["CustomName","Health","Age","Color","Variant","PuffState","BurnTime","CookTime","CookTimeTotal","BrewTime","Fuel","TransferCooldown","LootTable","Lock"]
        return VStack(alignment: .leading,spacing: 4) {
            ForEach(fields.filter { root[$0] != nil },id: \.self) { key in
                HStack(alignment: .top) {
                    Text(key).foregroundStyle(Appearance.muted)
                    Spacer(minLength: 6)
                    Text((try? SNBT.encode(root[key]!)) ?? "").textSelection(.enabled).fixedSize(horizontal: false,vertical: true)
                }.font(Appearance.note)
            }
        }
    }
}
