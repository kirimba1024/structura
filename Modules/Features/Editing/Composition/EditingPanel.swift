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
                else { PanelNote("Select blocks to fill, replace or erase.") }
            } else if section == .objects {
                VStack(alignment: .leading,spacing: 8) {
                    ForEach([WorkspaceCommand.players,.editData,.editEntities],id: \.self) { command in
                        Button(command.title) { command.perform(in: session) }.disabled(!command.enabled(in: session))
                            .hoverHint(command.hint+(command.disabledReason(in: session).map { "\nUnavailable: "+$0 } ?? ""))
                    }
                    EntityCreationPanel(editing: editing,session: session)
                    if editing.selection != nil { objectSection }
                }
            } else if section == .history { HistoryPanel(editing: editing,expanded: true) }
            else {
                VStack(alignment: .leading,spacing: 4) {
                    DocumentChangedFilesPanel(editing: editing,players: session.players)
                    VStack(alignment: .leading,spacing: 4) {
                        Button("Import…") { editing.importStructure() }
                        Button("Export structure…") { editing.exportSelection() }.disabled(editing.selection == nil && editing.virtualStructure == nil)
                        Button("Export 3D model…") { editing.exportModel() }.disabled(editing.selection == nil && editing.virtualStructure == nil)
                        fragments
                    }.buttonStyle(PixelButtonStyle(expands: true)).disabled(editing.busy || editing.fileBusy)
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
                Button { editing.propose(erase: false) } label: { ToolLabel("Fill…",.fill) }
                Button { editing.propose(erase: true) } label: { ToolLabel("Erase…",.erase) }
            }.buttonStyle(PixelButtonStyle(expands: true)).disabled(editing.busy)
            HStack(alignment: .top,spacing: 4) {
                ResourcePicker(identifier: $editing[dynamicMember: \.materialModel.replaceIdentifier],materials: editing.exportMaterials,kind: "block",catalogFirst: true)
                    .hoverHint("Block to replace\nAll states matches every orientation and property value. Exact state uses the entered properties and Minecraft defaults for omitted ones.")
                Button { editing.propose(erase: false,replace: true) } label: { ToolLabel("Replace…",.replace) }
                    .buttonStyle(PixelButtonStyle()).frame(width: 128)
            }.disabled(editing.busy || editing.preview != nil)
            PixelPicker(title: "Replace mode",selection: $editing[dynamicMember: \.materialModel.replaceMatch],values: ReplaceMatchMode.allCases)
                .disabled(editing.busy || editing.preview != nil)
                .hoverHint("Replacement mode\nExact state matches one saved state. All states matches every state of the source block. Material also preserves compatible properties and supported block data; explicit target properties take priority.")
            PanelNote(editing.materialModel.replaceMatch == .material
                ? "Preserves compatible properties and supported sign, shulker and banner data. Explicit target properties take priority."
                : "Replacement uses the target state and its defaults. Source properties and block data are not preserved.")
            HStack(spacing: 4) {
                ForEach([EditorCommand.apply,.cancel],id: \.self) { command in
                    Button(command.title) { command.perform(in: session) }
                        .disabled(editing.preview == nil || !command.enabled(in: session))
                        .hoverHint(command.hint(in: session)+(command.disabledReason(in: session).map { "\nUnavailable: "+$0 } ?? ""))
                }
            }.buttonStyle(PixelButtonStyle(expands: true))
            Text(editing.previewDetail).font(Appearance.note).foregroundStyle(editing.previewFailure == nil ? Appearance.ink : .red)
                .frame(maxWidth: .infinity,minHeight: 36,alignment: .topLeading).fixedSize(horizontal: false,vertical: true)
            DisclosureGroup("Block state…") {
                Button("Pick selected block") { editing.sampleBlock() }.hoverHint("Use the block at corner A; the middle button picks the block under the pointer")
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
                    Button("Grow structure to selection…") { editing.growStructure() }.disabled(editing.busy)
                } else {
                    Button("Create empty columns here") { editing.createColumns() }.disabled(editing.busy)
                    PanelNote("Creates only missing columns as empty space, without terrain generation. Undo restores the draft; Save writes them to Minecraft.")
                }
                HStack {
                    Button("Connected") { editing.selectConnected(planar: false) }
                    Button("Plane") { editing.selectConnected(planar: true) }
                    Picker("Axis",selection: $editing.transformAxis) {
                        ForEach(BlockAxis.allCases,id: \.self) { Text($0.rawValue).tag($0) }
                    }.labelsHidden().frame(width: 64)
                }
                HStack {
                    Button("Surface") { editing.selectSurface() }.hoverHint("The highest block of each column")
                    Button("Above") { editing.selectSurface(above: true) }.hoverHint("The empty cell above the highest block of each column")
                    Button("Exposed") { editing.selectExposed() }.hoverHint("Blocks with at least one side next to air")
                }
                if let count = editing.selectedCells?.count { Text("\(count.formatted()) selected cells") }
                HStack {
                    Stepper("Extrude: \(editing.brushModel.extrudeDistance)",value: $editing[dynamicMember: \.brushModel.extrudeDistance],in: -128...128)
                    Button("Preview") { editing.proposeExtrude() }
                }
                PanelNote("Extrude repeats a one-block-thick selection along the chosen axis.")
                TextField("Only: stone | dirt & y=0..64",text: $editing[dynamicMember: \.materialModel.filterExpression]).modifier(PixelTextFieldAppearance())
                PanelNote("Conditions: air, solid, nbt, @property=value; ! excludes, & combines, | accepts either.")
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
                        Button("\(axis.rawValue)−") { editing.nudge(axis,amount: -1) }
                        Button("+") { editing.nudge(axis,amount: 1) }
                    }
                }
            }.disabled(editing.busy || editing.preview != nil)
        }
    }

    private var objectSection: some View {
        VStack(alignment: .leading,spacing: 4) {
            DisclosureGroup("Inspect and block NBT…",isExpanded: $editing[dynamicMember: \.objectModel.showsBlockInspector]) {
                Button { editing.inspectBlock() } label: { ToolLabel("Inspect corner A",.inspect) }
                if !editing.objectModel.inspectedState.isEmpty { Text(editing.objectModel.inspectedState).textSelection(.enabled).fixedSize(horizontal: false,vertical: true) }
                if editing.objectModel.inspectedObject {
                    NBTTreePanel(text: $editing[dynamicMember: \.objectModel.objectNBT],expanded: true,worker: editing.files)
                    InventoryPanel(text: $editing[dynamicMember: \.objectModel.objectNBT],dataVersion: editing.objectModel.inspectedDataVersion,materials: editing.exportMaterials,input: editing.blockInventoryInput)
                    TextEditor(text: $editing[dynamicMember: \.objectModel.objectNBT]).font(.system(size: 11,design: .monospaced)).frame(height: 180)
                    HStack {
                        Button("Preview NBT") { editing.proposeNBT() }
                        Button("Clear NBT…") { editing.proposeNBT(remove: true) }
                    }
                }
            }.disabled(editing.busy || editing.preview != nil)
            DisclosureGroup("Change NBT values…") {
                TextField("Path, e.g. Items[0].Count",text: $editing[dynamicMember: \.objectModel.nbtPath])
                TextField("Typed value, e.g. 64b",text: $editing[dynamicMember: \.objectModel.nbtValue])
                PanelNote("Updates existing paths in selected block objects and creatures. Keeps each NBT type.")
                Button("Preview NBT changes") { editing.proposeNBTBatch() }.disabled(editing.busy)
            }
            DisclosureGroup("Creatures and inventories…",isExpanded: $editing[dynamicMember: \.objectModel.showsCreatures]) {
                Button("Find in selection") { editing.inspectEntities() }
                if !editing.objectModel.entitySummary.isEmpty {
                    Text(editing.objectModel.entitySummary).fixedSize(horizontal: false,vertical: true)
                    NBTTreePanel(text: $editing[dynamicMember: \.objectModel.entitiesNBT],expanded: true,worker: editing.files)
                    TextEditor(text: $editing[dynamicMember: \.objectModel.entitiesNBT]).font(.system(size: 11,design: .monospaced)).frame(height: 180)
                    HStack {
                        Button("Preview NBT") { editing.proposeEntities() }
                        Button("Remove…") { editing.proposeEntities(remove: true) }
                    }
                }
            }.disabled(editing.busy || editing.fileBusy || editing.preview != nil)
        }
    }

    private var fragments: some View {
        DisclosureGroup("Fragments…") {
            HStack {
                TextField("Name",text: $editing.fragmentName)
                Button("Save clipboard") { editing.saveFragment() }.disabled(editing.clipboard == nil || editing.fileBusy)
            }
            TextField("Tags, separated by commas",text: $editing.fragmentTags)
            HStack {
                Text("Anchor")
                ForEach(BlockAxis.allCases,id: \.self) { axis in
                    TextField(axis.rawValue,value: anchor(axis),format: .number)
                }
            }
            Button("Refresh library") { editing.refreshFragments() }
            ForEach(editing.fragments) { item in
                Button(item.name+(item.legacy ? " (legacy)" : "")) { editing.loadFragment(item) }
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
