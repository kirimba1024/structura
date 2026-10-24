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
    let session: DocumentSession
    var showsIdentifier = true
    var showsKnownFacts = true
    var showsActions = true

    var body: some View {
        VStack(alignment: .leading,spacing: 6) {
            if let entity = editing.selectedEntity { if showsIdentifier { Text(entity.referenceIdentifier).font(Appearance.note).textSelection(.enabled) }; savedValues(entity.data) }
            if let state = editing.selectionModel.selectionState {
                if showsIdentifier { Text(state.name).font(Appearance.note).textSelection(.enabled) }
                ForEach(state.properties.keys.sorted(),id: \.self) { key in
                    HStack { Text(key); Spacer(); Text(state.properties[key] ?? "") }.font(Appearance.note).textSelection(.enabled).hoverHint("Current block state · "+key)
                }
                if let object = editing.selectionModel.selectionObject {
                    savedValues(object)
                }
            }
            if showsActions { actions }
        }.frame(maxWidth: .infinity,alignment: .leading)
    }

    @ViewBuilder var actions: some View {
            if editing.selectionHasInventory || editing.selectionModel.selectionObject != nil {
                IconActionButton(editing.selectionHasInventory ? "shippingbox" : "slider.horizontal.3",
                                 title: editing.selectionHasInventory ? "Inventory" : "Block data",
                                 detail: "Open this object's shared data editor. Pending fields and inventory stay with the object; Apply changes accepts one undoable edit.",
                                 disabledReason: WorkspaceCommand.editData.disabledReason(in: session)) {
                    session.openDataEditor(tab: editing.selectionHasInventory ? .inventory : .properties)
                }.frame(width: Appearance.controlHeight)
            }
    }

    private func savedValues(_ root: NBT) -> some View {
        let fields = ["CustomName","Health","Age","Color","Variant","PuffState","BurnTime","CookTime","CookTimeTotal","BrewTime","Fuel","TransferCooldown","LootTable","Lock"]
        let repeated = showsKnownFacts || editing.selectedEntity == nil ? [] : ["Health","Age","Variant"]
        return VStack(alignment: .leading,spacing: 4) {
            ForEach(fields.filter { root[$0] != nil && !repeated.contains($0) },id: \.self) { key in
                HStack(alignment: .top) {
                    Text(key).foregroundStyle(Appearance.secondaryInk)
                    Spacer(minLength: 6)
                    Text((try? SNBT.encode(root[key]!)) ?? "").textSelection(.enabled).fixedSize(horizontal: false,vertical: true)
                }.font(Appearance.note)
            }
        }
    }
}
