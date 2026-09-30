import SwiftUI

struct EditingPanel: View {
    @ObservedObject var editing: EditingSession
    let session: EditorSession

    var body: some View {
        VStack(alignment: .leading,spacing: 8) {
            tools
            if editing.selection != nil {
                Divider()
                selectionSection
                Divider()
                blockSection
                Divider()
                clipboardSection
            }
            Divider()
            ObjectSearchPanel(search: editing.search,editing: editing,session: session)
            if editing.selection != nil {
                objectSection
                analysisSection
            }
            fragments
            HistoryPanel(editing: editing)
            Divider()
            VStack(alignment: .leading,spacing: 4) {
                HStack {
                    Button("Import…") { editing.importStructure() }
                    Button("Export structure…") { editing.exportSelection() }.disabled(editing.selection == nil)
                }
                Button("Export 3D model…") { editing.exportModel() }.disabled(editing.selection == nil)
                HStack {
                    Button(editing.structure == nil ? "Save copy…" : "Save as…") { editing.saveCopy() }
                    Button("Backups…") { session.sheet = .backups }
                }
            }.disabled(editing.busy || editing.fileBusy)
        }.font(Appearance.body).frame(width: Appearance.panelWidth-16,alignment: .leading).padding(8)
            .background(Appearance.paper.opacity(0.95))
    }

    private var tools: some View {
        VStack(alignment: .leading,spacing: 8) {
            Picker("Tool",selection: $editing.pointerTool) {
                ForEach(PointerTool.allCases,id: \.self) { tool in
                    ToolLabel(tool.rawValue,tool == .select ? .select : tool == .paint ? .fill : .erase).tag(tool)
                }
            }.pickerStyle(.segmented).disabled(editing.busy || editing.preview != nil)
            if editing.pointerTool != .select {
                Stepper("Brush radius: \(editing.brushRadius)",value: $editing.brushRadius,in: 0...16).disabled(editing.strokeActive)
                Toggle("Round brush",isOn: $editing.roundBrush).disabled(editing.strokeActive)
                if editing.selection == nil {
                    TextField("Block: minecraft:stone",text: $editing.blockIdentifier).textFieldStyle(.roundedBorder)
                }
                PanelNote("Drag over blocks, release to preview, then Apply. One Undo reverses the whole stroke.")
            }
            if editing.selection == nil && editing.structure != nil {
                Button("Select whole structure") { editing.selectDocument() }.disabled(editing.busy)
            }
        }
    }

    @ViewBuilder private var selectionSection: some View {
        if let selection = editing.selection {
            HStack {
                Text(selection.description)
                Spacer()
                if editing.structure != nil { Button("All") { editing.selectDocument() }.disabled(editing.busy).help("Select the whole structure") }
                Button("Clear") { editing.clear() }.disabled(editing.busy)
            }
            Grid(alignment: .leading,horizontalSpacing: 4,verticalSpacing: 4) {
                GridRow { Text(""); Text("X"); Text("Y"); Text("Z") }
                corner(second: false)
                corner(second: true)
            }.disabled(editing.busy)
            HStack {
                Picker("Shape",selection: $editing.shape) {
                    ForEach(SelectionShape.allCases,id: \.self) { Text($0.rawValue).tag($0) }
                }
                if editing.shape.usesThickness {
                    Stepper("Layers: \(editing.thickness)",value: $editing.thickness,in: 1...16).fixedSize()
                        .help(editing.shape == .interior ? "Outer layers left out of the inside" : "Layers counted from the selection’s edge")
                }
            }.disabled(editing.busy || editing.preview != nil)
        }
    }

    private var blockSection: some View {
        VStack(alignment: .leading,spacing: 8) {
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
            HStack {
                Button { editing.propose(erase: false) } label: { ToolLabel("Fill…",.fill) }
                Button { editing.propose(erase: true) } label: { ToolLabel("Erase…",.erase) }
            }.disabled(editing.busy)
            HStack {
                Picker("Replace",selection: $editing.replaceIndex) {
                    ForEach(EditingSession.materials.indices,id: \.self) { Text(EditingSession.materials[$0].0).tag($0) }
                }
                Button { editing.propose(erase: false,replace: true) } label: { ToolLabel("Replace…",.replace) }
            }.disabled(editing.busy || editing.preview != nil)
            DisclosureGroup("Block state…") {
                HStack {
                    TextField("minecraft:stone",text: $editing.blockIdentifier).textFieldStyle(.roundedBorder)
                    Button("Pick") { editing.sampleBlock() }.help("Use the block at corner A; I or the middle button picks the block under the pointer")
                    Menu("Find") {
                        ForEach(editing.matchingMaterials,id: \.self) { name in Button(name.replacingOccurrences(of: "minecraft:",with: "")) { editing.chooseMaterial(name) } }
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
                            ForEach(editing.usedMaterials,id: \.self) { name in Button(name.replacingOccurrences(of: "minecraft:",with: "")) { editing.chooseMaterial(name) } }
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
                TextField("Only: stone | dirt & y=0..64",text: $editing.filterExpression).textFieldStyle(.roundedBorder)
                PanelNote("Conditions: air, solid, nbt, @property=value; ! excludes, & combines, | accepts either.")
                TextField("Mix: 3*stone; 1*dirt",text: $editing.mixture).textFieldStyle(.roundedBorder)
                HStack {
                    Picker("Mix",selection: $editing.gradient) {
                        ForEach(["Random","X","Y","Z"],id: \.self) { Text($0).tag($0) }
                    }
                    Text("Seed")
                    TextField("Seed",value: $editing.mixtureSeed,formatter: Formatter.blockCoordinate).textFieldStyle(.roundedBorder).frame(width: 72)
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

    private var clipboardSection: some View {
        VStack(alignment: .leading,spacing: 8) {
            HStack(spacing: 6) {
                Button { editing.copy() } label: { ToolLabel("Copy",.copy) }
                Button { editing.copy(move: true) } label: { ToolLabel("Move…",.move) }
                Button("Take") { editing.copy(move: true,take: true) }.help("Move with the preview following the pointer")
                Button { editing.paste() } label: { ToolLabel("Paste…",.paste) }.disabled(editing.clipboard == nil)
            }.disabled(editing.busy)
            if let clipboard = editing.clipboard {
                DisclosureGroup("Clipboard · \(clipboard.size.x) × \(clipboard.size.y) × \(clipboard.size.z)") {
                    if clipboard.dataVersion < 3955 { Button("Upgrade to Java 1.21.1") { editing.upgradeClipboard() }.disabled(editing.fileBusy) }
                    HStack {
                        Picker("Axis",selection: $editing.transformAxis) {
                            ForEach(BlockAxis.allCases,id: \.self) { Text($0.rawValue).tag($0) }
                        }.frame(width: 104)
                        Button("Rotate 90°") { editing.transform(mirror: false) }
                        Button("Mirror") { editing.transform(mirror: true) }
                    }
                    Toggle("Include air",isOn: $editing.includeAir).disabled(editing.preview != nil)
                    Toggle("Keep placing after Apply",isOn: $editing.keepPlacing)
                    Stepper("Copies: \(editing.repeatCount)",value: $editing.repeatCount,in: 1...64).disabled(editing.preview != nil)
                    HStack {
                        Text("Step")
                        TextField("X",value: $editing.stepX,formatter: Formatter.blockCoordinate).textFieldStyle(.roundedBorder)
                        TextField("Y",value: $editing.stepY,formatter: Formatter.blockCoordinate).textFieldStyle(.roundedBorder)
                        TextField("Z",value: $editing.stepZ,formatter: Formatter.blockCoordinate).textFieldStyle(.roundedBorder)
                    }.disabled(editing.preview != nil)
                    PanelNote("Step X / Y / Z is the offset between copies. Move always transfers every selected block.")
                    Button("Export clipboard…") { editing.exportStructure() }.disabled(editing.fileBusy)
                }.disabled(editing.busy)
            }
        }
    }

    private var objectSection: some View {
        VStack(alignment: .leading,spacing: 8) {
            DisclosureGroup("Inspect and block NBT…",isExpanded: $editing.showsBlockInspector) {
                Button { editing.inspectBlock() } label: { ToolLabel("Inspect corner A",.inspect) }
                if !editing.inspectedState.isEmpty { Text(editing.inspectedState).textSelection(.enabled).fixedSize(horizontal: false,vertical: true) }
                if editing.inspectedObject {
                    NBTTreePanel(text: $editing.objectNBT,expanded: true)
                    InventoryPanel(text: $editing.objectNBT,dataVersion: editing.inspectedDataVersion)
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

    private var analysisSection: some View {
        DisclosureGroup("Analyze and clean up…") {
            Button("Analyze selection") { editing.analyzeSelection() }
            Button("Largest part…") { editing.proposePreparation(largest: true) }
            Button("Remove small parts…") { editing.filterSmallParts() }.help("Remove parts smaller than 8 blocks; diagonal neighbors connect")
            Button("Prepare placement…") { editing.proposePreparation(largest: false) }
            Button("Copy placement-ready") { editing.preparePlacementClipboard(trimOnly: false) }
            Button("Copy trimmed") { editing.preparePlacementClipboard(trimOnly: true) }
            if !editing.analysisSummary.isEmpty { Text(editing.analysisSummary).fixedSize(horizontal: false,vertical: true) }
            Stepper("Shape radius: \(editing.morphologyRadius)",value: $editing.morphologyRadius,in: 1...32)
            HStack {
                Button("Expand…") { editing.proposeMorphology(dilate: true) }
                Button("Shrink…") { editing.proposeMorphology(dilate: false) }
            }
            PanelNote("Shapes use six face neighbors inside the selection.")
        }.disabled(editing.busy || editing.fileBusy || editing.preview != nil)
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

    private func corner(second: Bool) -> some View {
        GridRow {
            Button(second ? "B" : "A") { editing.pickingSecond = second }.help("Pick this corner in the world")
            ForEach(0..<3,id: \.self) { axis in
                TextField("",value: coordinate(second: second,axis: axis),formatter: Formatter.blockCoordinate)
                    .textFieldStyle(.roundedBorder).frame(width: 88)
            }
        }
    }

    private func coordinate(second: Bool,axis: Int) -> Binding<Int> {
        Binding {
            let p = (second ? editing.cornerB : editing.cornerA) ?? editing.cornerA ?? BlockPosition(x: 0,y: 0,z: 0)
            return [p.x,p.y,p.z][axis]
        } set: { value in
            let p = (second ? editing.cornerB : editing.cornerA) ?? editing.cornerA ?? BlockPosition(x: 0,y: 0,z: 0)
            var xyz = [p.x,p.y,p.z]
            xyz[axis] = value
            editing.setCorner(BlockPosition(x: xyz[0],y: xyz[1],z: xyz[2]),second: second)
        }
    }
}
