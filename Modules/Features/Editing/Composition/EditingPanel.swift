import Editing
import DataEditing
import DataUI
import PixelUI
import Meshing
import WorldModel
import SwiftUI

struct EditingPanel: View {
    @Bindable var editing: EditingSession
    let session: DocumentSession

    var section: ToolSection = .blocks

    var body: some View {
        Group {
            if section == .blocks {
                if editing.selection != nil {
                    VStack(alignment: .leading,spacing: 8) {
                        blockSection
                        GroundSeparationPanel(editing: editing)
                    }.disabled(editing.selectedEntity != nil)
                }
                else { IconActionButton("cursorarrow",title:"Select blocks",detail:"Choose a block or region in the scene to fill, replace or erase. Opening selection does not change blocks.") { session.choosePointerTool(.select) } }
            } else if section == .objects {
                VStack(alignment: .leading,spacing: 8) {
                    HStack(spacing: 4) {
                        ForEach(editing.selectedEntity == nil ? [WorkspaceCommand.players,.editData,.editEntities] : [.players,.editData],id: \.self) { command in
                            IconActionButton(command == .players ? "person" : "curlybraces",hint: command.hint,disabledReason: command.disabledReason(in: session)) { command.perform(in: session) }
                        }
                        if editing.selectionHasInventory {
                            IconActionButton("shippingbox",title: "Inventory",detail: "Open the selected object's inventory in the shared data editor.",disabledReason: WorkspaceCommand.editData.disabledReason(in: session)) {
                                session.openDataEditor(tab: .inventory)
                            }.frame(width: Appearance.controlHeight)
                        }
                    }
                    EntityCreationPanel(editing: editing,session: session)
                    if editing.selection != nil { objectSection }
                }
            } else if section == .history { HistoryPanel(editing: editing,expanded: true) }
            else {
                VStack(alignment: .leading,spacing: 4) {
                    DocumentChangedFilesPanel(editing: editing,players: session.players)
                    HStack(spacing: 4) {
                        IconActionButton("square.and.arrow.down",title:"Import…",detail:"Choose a structure file, then place its copy in Paint. The source file stays unchanged.") { session.importClipboard() }
                        IconActionButton("square.and.arrow.up",title:"Export structure…",detail:"Export the selected contents to a separate Minecraft structure file. The source document stays unchanged.") { editing.exportSelection() }.disabled(editing.selection == nil && editing.virtualStructure == nil)
                        IconActionButton("shippingbox.and.arrow.backward",title:"Export 3D model…",detail:"Export this selection's geometry and textures for another 3D application. The source document stays unchanged.") { editing.exportModel() }.disabled(editing.selection == nil && editing.virtualStructure == nil)
                    }.disabled(editing.busy || editing.fileBusy)
                    fragments.disabled(editing.busy || editing.fileBusy)
                    if !editing.statusModel.fileMessage.isEmpty {
                        PanelNote(editing.statusModel.fileMessage).textSelection(.enabled)
                    }
                }
            }
        }.font(Appearance.body).frame(maxWidth: .infinity,alignment: .leading).padding(8)
            .background(Appearance.paper)
    }

    private var blockSection: some View {
        VStack(alignment: .leading,spacing: 4) {
            HStack(spacing: 4) {
                Text("Block").frame(width: 64,alignment: .leading)
                ResourcePicker(identifier: $editing[dynamicMember: \.materialModel.blockIdentifier],materials: editing.exportMaterials,kind: "block",catalogFirst: true)
            }.disabled(editing.busy || editing.preview != nil)
            HStack(spacing: 4) {
                IconActionButton("paintbrush.pointed",title: "Fill selection",detail: "Fill the selected blocks with the chosen material. Preview waits for Apply; Undo restores an accepted change.") { editing.propose(erase: false) }
                IconActionButton("eraser",title: "Erase selection",detail: "Erase selected blocks. Preview waits for Apply; Undo restores an accepted change.") { editing.propose(erase: true) }
            }.buttonStyle(PixelButtonStyle(expands: true)).disabled(editing.busy)
            HStack(alignment: .top,spacing: 4) {
                ResourcePicker(identifier: $editing[dynamicMember: \.materialModel.replaceIdentifier],materials: editing.exportMaterials,kind: "block",catalogFirst: true)
                    .hoverHint("Block to replace\nAll states matches every orientation and property value. Exact state uses the entered properties and Minecraft defaults for omitted ones.")
                IconActionButton("arrow.triangle.2.circlepath",title: "Replace selection material",detail: "Replace matching blocks in the selection using the chosen match mode. Preview waits for Apply; Undo restores an accepted change.") { editing.propose(erase: false,replace: true) }
            }.disabled(editing.busy || editing.preview != nil)
            PixelPicker(title: "Replace mode",selection: $editing[dynamicMember: \.materialModel.replaceMatch],values: ReplaceMatchMode.allCases)
                .disabled(editing.busy || editing.preview != nil)
                .hoverHint("Replacement mode\nExact state matches one saved state. All states matches every state of the source block. Material also preserves compatible properties and supported block data; explicit target properties take priority.")
            HStack(spacing: 4) {
                ForEach([EditorCommand.apply,.cancel],id: \.self) { command in
                    IconActionButton(command.symbol,hint: command.hint(in: session),enabled: editing.preview != nil,disabledReason: command.disabledReason(in: session)) { command.perform(in: session) }
                }
            }.buttonStyle(PixelButtonStyle(expands: true))
            Text(editing.previewDetail).font(Appearance.note).foregroundStyle(editing.previewFailure == nil ? Appearance.ink : .red)
                .frame(maxWidth: .infinity,minHeight: 36,alignment: .topLeading).fixedSize(horizontal: false,vertical: true)
            DisclosureGroup("Block state…") {
                IconActionButton("eyedropper",title:"Pick selected block",detail:"Use the block at corner A as the brush material. The middle mouse button samples the block under the pointer. No blocks change.") { editing.sampleBlock() }
                HStack {
                    if !editing.materialModel.recentMaterials.isEmpty {
                        Menu("Recent") {
                            ForEach(editing.materialModel.recentMaterials,id: \.self) { name in Button(name) { editing.chooseMaterial(name) } }
                        }
                    }
                    if !editing.materialModel.usedMaterials.isEmpty {
                        Menu("Used here") {
                            ForEach(editing.materialModel.usedMaterials,id: \.self) { name in Button(name.minecraftPath) { editing.chooseMaterial(name) } }
                        }.hoverHint("Blocks found by the last Analyze selection, most used first")
                    }
                }
            }.disabled(editing.busy || editing.preview != nil)
            DisclosureGroup("Selection and fill options…") {
                if editing.structure != nil {
                    IconActionButton("arrow.up.left.and.arrow.down.right",title:"Grow structure to selection…",detail:"Expand the structure bounds to include the selected region. Review the result before Save.") { editing.growStructure() }.disabled(editing.busy)
                } else {
                    IconActionButton("square.dashed",title:"Create empty columns here",detail:"Create missing columns as empty space without terrain generation. Undo restores the draft; Save writes the columns.") { editing.createColumns() }.disabled(editing.busy)
                }
                HStack {
                    IconActionButton("link",title:"Connected",detail:"Select connected blocks from the current selection. This changes only the selection.") { editing.selectConnected(planar: false) }
                    IconActionButton("square",title:"Plane",detail:"Select connected blocks in the chosen axis plane. This changes only the selection.") { editing.selectConnected(planar: true) }
                    Picker("Axis",selection: $editing.transformAxis) {
                        ForEach(BlockAxis.allCases,id: \.self) { Text($0.rawValue).tag($0) }
                    }.labelsHidden().frame(width: 64)
                }
                HStack {
                    IconActionButton("square.3.layers.3d",title:"Surface",detail:"Select the highest block in each column. This changes only the selection.") { editing.selectSurface() }
                    IconActionButton("arrow.up.to.line",title:"Above",detail:"Select the empty cell above the highest block of each column. This changes only the selection.") { editing.selectSurface(above: true) }
                    IconActionButton("sun.max",title:"Exposed",detail:"Select blocks with at least one side next to air. This changes only the selection.") { editing.selectExposed() }
                }
                if let count = editing.selectedCells?.count { Text("\(count.formatted()) selected cells") }
                HStack {
                    Stepper("Extrude: \(editing.brushModel.extrudeDistance)",value: $editing[dynamicMember: \.brushModel.extrudeDistance],in: -128...128)
                    IconActionButton("eye",title:"Preview",detail:"Preview repeating a one-block-thick selection along the chosen axis. Apply accepts the extrusion; Undo restores the document.") { editing.proposeExtrude() }
                }
                .hoverHint("Extrude\nRepeat a one-block-thick selection along the chosen axis.")
                TextField("Only: stone | dirt & y=0..64",text: $editing[dynamicMember: \.materialModel.filterExpression]).modifier(PixelTextFieldAppearance())
                    .hoverHint("Conditions\nair, solid, nbt, @property=value; ! excludes, & combines, | accepts either.")
                TextField("Mix: 3*stone; 1*dirt",text: $editing[dynamicMember: \.materialModel.mixture]).modifier(PixelTextFieldAppearance())
                HStack {
                    Picker("Mix",selection: $editing[dynamicMember: \.materialModel.gradient]) {
                        ForEach(["Random","X","Y","Z"],id: \.self) { Text($0).tag($0) }
                    }
                    Text("Seed")
                    TextField("Seed",value: $editing[dynamicMember: \.materialModel.mixtureSeed],formatter: Formatter.blockCoordinate).modifier(PixelTextFieldAppearance()).frame(width: 72)
                }
                HStack {
                    Text("Nudge")
                    ForEach(BlockAxis.allCases,id: \.self) { axis in
                        IconActionButton("minus",title: "Nudge −1 on "+axis.rawValue,detail: "Move the selected contents one block backwards along "+axis.rawValue+". Undo restores the previous position.") { editing.nudge(axis,amount: -1) }
                        IconActionButton("plus",title: "Nudge +1 on "+axis.rawValue,detail: "Move the selected contents one block forwards along "+axis.rawValue+". Undo restores the previous position.") { editing.nudge(axis,amount: 1) }
                    }
                }
            }.disabled(editing.busy || editing.preview != nil)
        }
    }

    private var objectSection: some View {
        VStack(alignment: .leading,spacing: 4) {
            DisclosureGroup("Change NBT values…") {
                TextField("Path, e.g. Items[0].Count",text: $editing[dynamicMember: \.objectModel.nbtPath])
                TextField("Typed value, e.g. 64b",text: $editing[dynamicMember: \.objectModel.nbtValue])
                    .hoverHint("NBT changes\nUpdate existing paths in selected block objects and creatures, preserving each NBT type.")
                IconActionButton("eye",title:"Preview NBT changes",detail:"Preview changes to existing NBT paths in selected block objects and creatures. Each NBT type and unrelated field is preserved.") { editing.proposeNBTBatch() }.disabled(editing.busy)
            }
        }
    }

    private var fragments: some View {
        DisclosureGroup("Fragments…") {
            HStack {
                TextField("Name",text: $editing.fragmentName)
                IconActionButton("square.and.arrow.down",title:"Save clipboard",detail:"Save the current clipboard as a named fragment with these tags and anchor. The original selection stays unchanged.") { editing.saveFragment() }.disabled(editing.clipboard == nil || editing.fileBusy)
            }
            TextField("Tags, separated by commas",text: $editing.fragmentTags)
            HStack {
                Text("Anchor")
                ForEach(BlockAxis.allCases,id: \.self) { axis in
                    TextField("",value: anchor(axis),format: .number)
                        .modifier(PixelTextFieldAppearance(axis: axis.index,title: "Clipboard anchor",detail: "Set the reference point used to align this fragment when placing a copy."))
                }
            }
            IconActionButton("arrow.clockwise",title:"Refresh library",detail:"Reload the saved fragment list. This does not change the current document or clipboard.") { editing.refreshFragments() }
            ForEach(editing.fragments) { item in
                HStack(spacing: Appearance.grid) {
                    Text(item.name+(item.legacy ? " (legacy)" : "")).lineLimit(1)
                    IconActionButton("shippingbox",title: "Load fragment · "+item.name,detail: "Load this saved fragment onto the clipboard. The current document stays unchanged until a copy is placed.") { editing.loadFragment(item) }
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
            editing.clipboardAnchor = p.replacing(axis,with: value)
        }
    }

}
