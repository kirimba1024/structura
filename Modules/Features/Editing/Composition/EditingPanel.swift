import DataEditing
import DataUI
import Editing
import Meshing
import PixelUI
import SwiftUI
import WorldModel

struct EditingPanel: View {
    @Bindable var editing: EditingSession
    let session: DocumentSession

    var section: ToolSection = .blocks

    var body: some View {
        Group {
            if section == .blocks {
                ReplaceSelectionPanel(session: session, editing: editing)
            } else if section == .selection {
                SelectionToolsPanel(editing: editing)
            } else if section == .extrusion {
                ExtrusionPanel(editing: editing)
            } else if section == .generation {
                StructureGenerationPanel(editing: editing)
            } else if section == .cleanup {
                SelectionEditor(editing: editing, session: session)
            } else if section == .objects {
                VStack(alignment: .leading, spacing: 8) {
                    PixelActionGroup {
                        ForEach(editing.selectedEntity == nil ? [WorkspaceCommand.players, .editData, .editEntities] : [.players, .editData], id: \.self) {
                            command in
                            IconActionButton(
                                command == .players ? "person" : "curlybraces", hint: command.hint, disabledReason: command.disabledReason(in: session)
                            ) { command.perform(in: session) }
                        }
                        if editing.selectionHasInventory {
                            IconActionButton(
                                "shippingbox", title: "Inventory", detail: "Open the selected object's inventory in the shared data editor.",
                                disabledReason: WorkspaceCommand.editData.disabledReason(in: session)
                            ) {
                                session.openDataEditor(tab: .inventory)
                            }.frame(width: Appearance.controlHeight)
                        }
                    }
                    EntityCreationPanel(editing: editing, session: session)
                    if editing.selection != nil { objectSection }
                }
            } else if section == .history {
                HistoryPanel(editing: editing, frame: { session.frameHistory($0) })
            } else {
                FilesWorkspace(editing: editing, session: session)

            }
        }.font(Appearance.body).frame(maxWidth: .infinity, alignment: .leading).padding(8)
            .background(Appearance.paper)
    }

    private var objectSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Section("Change NBT values") {
                TextField("Path, e.g. Items[0].Count", text: $editing[dynamicMember: \.objectModel.nbtPath])
                TextField("Typed value, e.g. 64b", text: $editing[dynamicMember: \.objectModel.nbtValue])
                    .hoverHint("NBT changes\nUpdate existing paths in selected block objects and creatures, preserving each NBT type.")
                IconActionButton(
                    "eye", title: "Preview NBT changes",
                    detail: "Preview changes to existing NBT paths in selected block objects and creatures. Each NBT type and unrelated field is preserved.",
                    disabledReason: editing.selectedGroup == nil ? nil : "Select one entity or a block region to change NBT values"
                ) { editing.proposeNBTBatch() }.disabled(reason: editing.busy ? "Wait for the current edit to finish" : nil)
            }
        }
    }

}
