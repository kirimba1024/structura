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
                VStack(alignment: .leading, spacing: 4) {
                    DocumentChangedFilesPanel(editing: editing, players: session.players)
                    PixelActionGroup {
                        IconActionButton(
                            "square.and.arrow.down", title: "Import…",
                            detail: "Choose a structure file, then place its copy in Paint. The source file stays unchanged."
                        ) { session.importClipboard() }
                        IconActionButton(
                            "square.and.arrow.up", title: "Export structure…",
                            detail: "Export the selected contents to a separate Minecraft structure file. The source document stays unchanged."
                        ) { editing.exportSelection() }.disabled(editing.selection == nil && editing.virtualStructure == nil)
                        IconActionButton(
                            "shippingbox.and.arrow.backward", title: "Export 3D model…",
                            detail: "Export this selection's geometry and textures for another 3D application. The source document stays unchanged."
                        ) { editing.exportModel() }.disabled(editing.selection == nil && editing.virtualStructure == nil)
                    }.disabled(editing.busy || editing.fileBusy)
                    fragments.disabled(editing.busy || editing.fileBusy)
                    if !editing.statusModel.fileMessage.isEmpty {
                        PanelNote(editing.statusModel.fileMessage).textSelection(.enabled)
                    }
                }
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
                ) { editing.proposeNBTBatch() }.disabled(editing.busy)
            }
        }
    }

    private var fragments: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text("Fragments")
                IconActionButton("arrow.clockwise", title: "Refresh fragment library", detail: "Reload saved fragments.") { editing.refreshFragments() }
            }
            HStack(spacing: 4) {
                TextField("Name", text: $editing.fragmentName).modifier(PixelTextFieldAppearance())
                TextField("Tags", text: $editing.fragmentTags).modifier(PixelTextFieldAppearance()).hoverHint("Fragment tags\nSeparate tags with commas.")
                IconActionButton(
                    "structura.save", title: "Save clipboard as fragment", detail: "Save a named clipboard copy with these tags and anchor.",
                    disabledReason: editing.clipboard == nil ? "Copy a selection first." : editing.fileBusy ? "Wait for the current file operation." : nil
                ) { editing.saveFragment() }
            }
            HStack(spacing: 4) {
                Text("Anchor").font(Appearance.note)
                ForEach(BlockAxis.allCases, id: \.self) { axis in
                    TextField("", value: anchor(axis), format: .number)
                        .modifier(
                            PixelTextFieldAppearance(
                                axis: axis.index, title: "Clipboard anchor", detail: "Set the reference point used to align this fragment when placing a copy.")
                        )
                }
            }
            ForEach(editing.fragments) { item in
                HStack(spacing: Appearance.grid) {
                    Text(item.name + (item.legacy ? " (legacy)" : "")).lineLimit(1)
                    IconActionButton(
                        "square.and.arrow.down", title: "Load fragment · " + item.name,
                        detail: "Load this saved fragment onto the clipboard. The current document stays unchanged until a copy is placed."
                    ) { editing.loadFragment(item) }
                }
            }
        }
    }

    private func anchor(_ axis: BlockAxis) -> Binding<Int> {
        Binding {
            let p = editing.clipboardAnchor
            return p[axis]
        } set: { value in
            let p = editing.clipboardAnchor
            editing.clipboardAnchor = p.replacing(axis, with: value)
        }
    }

}
