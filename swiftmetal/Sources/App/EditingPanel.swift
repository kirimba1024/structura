import SwiftUI

struct EditingPanel: View {
    @ObservedObject var editing: EditingSession
    let session: EditorSession

    @State var tab = "Blocks"

    init(editing: EditingSession,session: EditorSession,tab: String? = nil) {
        self.editing = editing; self.session = session
        _tab = State(initialValue: ["Bounds","Place"].contains(tab ?? session.toolTab) ? "Blocks" : tab ?? session.toolTab)
    }

    var body: some View {
        VStack(alignment: .leading,spacing: 4) {
            DisclosureGroup(isExpanded: expanded("Blocks")) {
                if editing.selection != nil { blockSection.disabled(editing.selectedEntity != nil) }
                else { PanelNote("Select blocks to fill, replace or erase.") }
            } label: { ToolLabel("Blocks",.blocks) }
            DisclosureGroup(isExpanded: expanded("Objects")) {
                Button("Players…") { session.sheet = .players }.disabled(session.players.world == nil)
                ObjectSearchPanel(search: editing.search,editing: editing,session: session)
                if editing.selection != nil { objectSection }
            } label: { ToolLabel("Objects",.objects) }
            DisclosureGroup(isExpanded: expanded("History")) {
                HistoryPanel(editing: editing,expanded: true)
            } label: { ToolLabel("History",.history) }
            DisclosureGroup(isExpanded: expanded("Files")) {
                VStack(spacing: 4) {
                    Button("Import…") { editing.importStructure() }
                    Button("Export structure…") { editing.exportSelection() }.disabled(editing.selection == nil && editing.virtualStructure == nil)
                    Button("Export 3D model…") { editing.exportModel() }.disabled(editing.selection == nil && editing.virtualStructure == nil)
                    Button(editing.structure == nil ? "Save copy…" : "Save as…") { editing.saveCopy() }
                    Button("Backups…") { session.sheet = .backups }
                    fragments
                }.buttonStyle(PixelButtonStyle(expands: true)).disabled(editing.busy || editing.fileBusy)
            } label: { ToolLabel("Files",.files) }

        }.font(Appearance.body).frame(width: Appearance.panelWidth-16,alignment: .leading).padding(8)
            .background(Appearance.paper)
            .onChange(of: session.toolTab) { _,value in tab = value }
            .onChange(of: tab) { _,value in session.toolTab = value }
    }

    private func expanded(_ section: String) -> Binding<Bool> {
        Binding(get: { tab == section },set: { tab = $0 ? section : "" })
    }

    private var blockSection: some View {
        VStack(alignment: .leading,spacing: 4) {
            HStack(spacing: 4) {
                if editing.blockIdentifier.isEmpty {
                    Picker("Block",selection: $editing.materialIndex) {
                        ForEach(EditingSession.materials.indices,id: \.self) { Text(EditingSession.materials[$0].0).tag($0) }
                    }.frame(width: 172).disabled(editing.busy || editing.preview != nil)
                } else {
                    Text("Block")
                    Text(ObjectNames.display(editing.blockIdentifier)).lineLimit(1).truncationMode(.tail).frame(width: 96,alignment: .leading)
                        .help(editing.blockIdentifier)
                    Button("×") { editing.blockIdentifier = "" }.help("Use the block list instead").disabled(editing.busy || editing.preview != nil)
                }
            }
            HStack(spacing: 4) {
                Button { editing.propose(erase: false) } label: { ToolLabel("Fill…",.fill) }
                Button { editing.propose(erase: true) } label: { ToolLabel("Erase…",.erase) }
            }.buttonStyle(PixelButtonStyle(expands: true)).disabled(editing.busy)
            HStack {
                Picker("Replace",selection: $editing.replaceIndex) {
                    ForEach(EditingSession.materials.indices,id: \.self) { Text(EditingSession.materials[$0].0).tag($0) }
                }
                Button { editing.propose(erase: false,replace: true) } label: { ToolLabel("Replace…",.replace) }
            }.disabled(editing.busy || editing.preview != nil)
            DisclosureGroup("Block state…") {
                HStack {
                    TextField("minecraft:stone",text: $editing.blockIdentifier).textFieldStyle(PixelTextFieldStyle())
                    Button("Pick") { editing.sampleBlock() }.help("Use the block at corner A; I or the middle button picks the block under the pointer")
                    Menu("Find") {
                        ForEach(editing.matchingMaterials,id: \.self) { name in Button(name.minecraftPath) { editing.chooseMaterial(name) } }
                    }
                }
                HStack {
                    if !editing.recentMaterials.isEmpty {
                        Menu("Recent") {
                            ForEach(editing.recentMaterials,id: \.self) { name in Button(name) { editing.chooseMaterial(name) } }
                        }
                    }
                    if !editing.usedMaterials.isEmpty {
                        Menu("Used here") {
                            ForEach(editing.usedMaterials,id: \.self) { name in Button(name.minecraftPath) { editing.chooseMaterial(name) } }
                        }.help("Blocks found by the last Analyze selection, most used first")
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
                    Button("Surface") { editing.selectSurface() }.help("The highest block of each column")
                    Button("Above") { editing.selectSurface(above: true) }.help("The empty cell above the highest block of each column")
                    Button("Exposed") { editing.selectExposed() }.help("Blocks with at least one side next to air")
                }
                if let count = editing.selectedCells?.count { Text("\(count.formatted()) selected cells") }
                HStack {
                    Stepper("Extrude: \(editing.extrudeDistance)",value: $editing.extrudeDistance,in: -128...128)
                    Button("Preview") { editing.proposeExtrude() }
                }
                PanelNote("Extrude repeats a one-block-thick selection along the chosen axis.")
                TextField("Only: stone | dirt & y=0..64",text: $editing.filterExpression).textFieldStyle(PixelTextFieldStyle())
                PanelNote("Conditions: air, solid, nbt, @property=value; ! excludes, & combines, | accepts either.")
                TextField("Mix: 3*stone; 1*dirt",text: $editing.mixture).textFieldStyle(PixelTextFieldStyle())
                HStack {
                    Picker("Mix",selection: $editing.gradient) {
                        ForEach(["Random","X","Y","Z"],id: \.self) { Text($0).tag($0) }
                    }
                    Text("Seed")
                    TextField("Seed",value: $editing.mixtureSeed,formatter: Formatter.blockCoordinate).textFieldStyle(PixelTextFieldStyle()).frame(width: 72)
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
            DisclosureGroup("Inspect and block NBT…",isExpanded: $editing.showsBlockInspector) {
                Button { editing.inspectBlock() } label: { ToolLabel("Inspect corner A",.inspect) }
                if !editing.inspectedState.isEmpty { Text(editing.inspectedState).textSelection(.enabled).fixedSize(horizontal: false,vertical: true) }
                if editing.inspectedObject {
                    NBTTreePanel(text: $editing.objectNBT,expanded: true)
                    InventoryPanel(text: $editing.objectNBT,dataVersion: editing.inspectedDataVersion,materials: editing.exportMaterials)
                    TextEditor(text: $editing.objectNBT).font(.system(size: 11,design: .monospaced)).frame(height: 180)
                    HStack {
                        Button("Preview NBT") { editing.proposeNBT() }
                        Button("Clear NBT…") { editing.proposeNBT(remove: true) }
                    }
                }
            }.disabled(editing.busy || editing.preview != nil)
            DisclosureGroup("Change NBT values…") {
                TextField("Path, e.g. Items[0].Count",text: $editing.nbtPath)
                TextField("Typed value, e.g. 64b",text: $editing.nbtValue)
                PanelNote("Updates existing paths in selected block objects and creatures. Keeps each NBT type.")
                Button("Preview NBT changes") { editing.proposeNBTBatch() }.disabled(editing.busy)
            }
            DisclosureGroup("Creatures and inventories…",isExpanded: $editing.showsCreatures) {
                Button("Find in selection") { editing.inspectEntities() }
                if !editing.entitySummary.isEmpty {
                    Text(editing.entitySummary).fixedSize(horizontal: false,vertical: true)
                    NBTTreePanel(text: $editing.entitiesNBT,expanded: true)
                    TextEditor(text: $editing.entitiesNBT).font(.system(size: 11,design: .monospaced)).frame(height: 180)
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
                ForEach(0..<3,id: \.self) { axis in
                    TextField(["X","Y","Z"][axis],value: anchor(axis),format: .number)
                }
            }
            Button("Refresh library") { editing.refreshFragments() }
            ForEach(editing.fragments) { item in
                Button(item.name+(item.legacy ? " (legacy)" : "")) { editing.loadFragment(item) }
            }
        }
    }

    private func anchor(_ axis: Int) -> Binding<Int> {
        Binding {
            let p = editing.clipboardAnchor
            return [p.x,p.y,p.z][axis]
        } set: { value in
            let p = editing.clipboardAnchor
            var xyz = [p.x,p.y,p.z]
            xyz[axis] = value
            editing.clipboardAnchor = BlockPosition(x: xyz[0],y: xyz[1],z: xyz[2])
        }
    }

}
