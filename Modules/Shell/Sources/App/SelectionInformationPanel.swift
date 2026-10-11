import Editing
import DataUI
import PixelUI
import Voxel
import Meshing
import Formats
import Document
import WorldModel
import SwiftUI

struct SelectionInformationPanel: View {
    @Bindable var editing: EditingSession

    var body: some View {
        VStack(alignment: .leading,spacing: 6) {
            if let guide = editing.exportMaterials?.guide,let id = editing.selectedEntity?.referenceIdentifier ?? editing.selectionModel.selectionState?.name,let entry = guide.entry(id) {
                ResourceGuideCard(entry: entry)
            }
            if let entity = editing.selectedEntity { savedValues(entity.data) }
            if let state = editing.selectionModel.selectionState {
                Text(state.name).font(Appearance.note).textSelection(.enabled)
                ForEach(state.properties.keys.sorted(),id: \.self) { key in
                    HStack { Text(key); Spacer(); Text(state.properties[key] ?? "") }.font(Appearance.note)
                }
                if let object = editing.selectionModel.selectionObject {
                    savedValues(object)
                    Button(InventoryEditing.containsInventory(object) ? "Open inventory" : "Open block data") {
                        editing.objectModel.showsInventory = true
                        editing.inspectBlock()
                    }.buttonStyle(PixelButtonStyle(expands: true)).disabled(editing.busy || editing.preview != nil)
                    if editing.objectModel.showsInventory,editing.objectModel.inspectedObject {
                        if InventoryEditing.containsInventory(object) {
                            InventoryGridPanel(text: $editing[dynamicMember: \.objectModel.objectNBT],dataVersion: editing.objectModel.inspectedDataVersion,materials: editing.exportMaterials,input: editing.blockInventoryInput)
                        }
                        Button("Preview changes") { editing.proposeNBT() }
                            .buttonStyle(PixelButtonStyle(expands: true)).disabled(editing.busy || editing.preview != nil)
                        DisclosureGroup("Raw block data…") { NBTTreePanel(text: $editing[dynamicMember: \.objectModel.objectNBT],expanded: true,worker: editing.files) }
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
