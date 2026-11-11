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
                if editing.selection != nil {
                    VStack(alignment: .leading, spacing: 8) {
                        blockSection
                        GroundSeparationPanel(editing: editing)
                    }.disabled(editing.selectedEntity != nil)
                } else {
                    IconActionButton(
                        "cursorarrow", title: "Select blocks",
                        detail: "Choose a block or region in the scene to fill, replace or erase. Opening selection does not change blocks."
                    ) { session.choosePointerTool(.select) }
                }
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

    private var blockSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            SelectionMaskPanel(editing: editing)
            if !editing.materialModel.replaceAll {
                Text("From block state and ID").font(Appearance.note)
                TextField("Source block", text: $editing[dynamicMember: \.materialModel.replaceIdentifier]).modifier(PixelTextFieldAppearance())
                PixelPicker(title: "Match source", selection: $editing[dynamicMember: \.materialModel.replaceMatch], values: ReplaceMatchMode.allCases)
                    .hoverHint(
                        "Replacement mode\nExact state matches one saved state. All states matches every state of the source block. Material also preserves compatible properties and supported block data; explicit target properties take priority."
                    )
            }
            Text("To block state and ID").font(Appearance.note)
            TextField("Target block", text: $editing[dynamicMember: \.materialModel.replacement.blockIdentifier]).modifier(PixelTextFieldAppearance())
            Text(editing.previewDetail).font(Appearance.note).foregroundStyle(editing.previewFailure == nil ? Appearance.ink : .red)
                .frame(maxWidth: .infinity, minHeight: 36, alignment: .topLeading).fixedSize(horizontal: false, vertical: true)
            Section("Block state") {
                IconActionButton(
                    "eyedropper", title: "Pick selected block",
                    detail: "Use the block at corner A as the replacement destination. Paint keeps its own material. No blocks change."
                ) { editing.sampleBlock(forReplacement: true) }
                HStack {
                    if !editing.materialModel.recentMaterials.isEmpty {
                        Menu("Recent") {
                            ForEach(editing.materialModel.recentMaterials, id: \.self) { name in Button(name) { editing.chooseReplacementMaterial(name) } }
                        }
                    }
                    if let result = editing.currentAnalysis, !result.usedMaterials.isEmpty {
                        Menu("Used here") {
                            ForEach(result.usedMaterials, id: \.self) { name in Button(name.minecraftPath) { editing.chooseReplacementMaterial(name) } }
                        }.hoverHint("Blocks found by the last Analyze selection, most used first")
                    }
                }
            }.disabled(editing.busy || editing.preview != nil)
            Section("Selection options") {
                if editing.structure != nil {
                    IconActionButton(
                        "arrow.up.left.and.arrow.down.right", title: "Grow structure to selection…",
                        detail: "Expand the structure bounds to include the selected region. Review the result before Save."
                    ) { editing.growStructure() }.disabled(editing.busy)
                } else {
                    IconActionButton(
                        "square.dashed", title: "Create empty columns here",
                        detail: "Create missing columns as empty space without terrain generation. Undo restores the draft; Save writes the columns."
                    ) { editing.createColumns() }.disabled(editing.busy)
                }
                HStack {
                    IconActionButton("link", title: "Connected", detail: "Select connected blocks from the current selection. This changes only the selection.")
                    { editing.selectConnected(planar: false) }
                    IconActionButton("square", title: "Plane", detail: "Select connected blocks in the chosen axis plane. This changes only the selection.") {
                        editing.selectConnected(planar: true)
                    }
                    PixelPicker(title: "Plane axis", selection: $editing.transformAxis, values: BlockAxis.allCases)
                }
                PixelActionGroup {
                    IconActionButton(
                        "square.3.layers.3d", title: "Surface", detail: "Select the highest block in each column. This changes only the selection."
                    ) { editing.selectSurface() }
                    IconActionButton(
                        "arrow.up.to.line", title: "Above",
                        detail: "Select the empty cell above the highest block of each column. This changes only the selection."
                    ) { editing.selectSurface(above: true) }
                    IconActionButton("sun.max", title: "Exposed", detail: "Select blocks with at least one side next to air. This changes only the selection.")
                    { editing.selectExposed() }
                }
                if let count = editing.selectedCells?.count { Text("\(count.formatted()) selected cells") }
                HStack {
                    PixelIntegerField(
                        "Extrusion distance", value: $editing[dynamicMember: \.brushModel.extrudeDistance], range: -128...128,
                        detail: "Repeat a one-block-thick selection along the chosen axis."
                    ).frame(width: 64)
                    IconActionButton(
                        "eye", title: "Preview",
                        detail: "Preview repeating a one-block-thick selection along the chosen axis. Apply accepts the extrusion; Undo restores the document."
                    ) { editing.proposeExtrude() }
                }
                .hoverHint("Extrude\nRepeat a one-block-thick selection along the chosen axis.")
                TextField("Only: stone | dirt & y=0..64", text: $editing[dynamicMember: \.materialModel.replacement.filterExpression]).modifier(
                    PixelTextFieldAppearance()
                )
                .hoverHint("Conditions\nair, solid, nbt, @property=value; ! excludes, & combines, | accepts either.")
                TextField(text: $editing[dynamicMember: \.materialModel.replacement.mixture], prompt: Text(verbatim: "Mix: 3*stone; 1*dirt")) {
                    Text("Mixture")
                }.modifier(
                    PixelTextFieldAppearance())
                HStack {
                    PixelPicker(
                        title: "Material distribution", selection: $editing[dynamicMember: \.materialModel.replacement.gradient],
                        values: ["Random", "X", "Y", "Z"],
                        label: { $0 })
                    TextField("", value: $editing[dynamicMember: \.materialModel.replacement.mixtureSeed], formatter: Formatter.blockCoordinate).modifier(
                        PixelTextFieldAppearance()
                    ).frame(width: 72).hoverHint("Mixture seed\nUse the same number to repeat a random material distribution.")
                }
                PixelActionGroup {
                    ForEach(BlockAxis.allCases, id: \.self) { axis in
                        IconActionButton(
                            "minus", title: "Nudge −1 on " + axis.rawValue,
                            detail: "Move the selected contents one block backwards along " + axis.rawValue + ". Undo restores the previous position."
                        ) { editing.nudge(axis, amount: -1) }
                        IconActionButton(
                            "plus", title: "Nudge +1 on " + axis.rawValue,
                            detail: "Move the selected contents one block forwards along " + axis.rawValue + ". Undo restores the previous position."
                        ) { editing.nudge(axis, amount: 1) }
                    }
                }
            }.disabled(editing.busy || editing.preview != nil)
        }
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
