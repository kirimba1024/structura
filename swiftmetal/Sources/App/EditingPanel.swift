import SwiftUI

struct EditingPanel: View {
    @ObservedObject var editing: EditingSession
    private static let integer: NumberFormatter = {
        let value = NumberFormatter(); value.numberStyle = .decimal; value.usesGroupingSeparator = false
        value.minimum = -30_000_000; value.maximum = 30_000_000
        return value
    }()

    var body: some View {
        VStack(alignment: .leading,spacing: 8) {
            if let selection = editing.selection {
                Text(selection.description)
                Grid(alignment: .leading,horizontalSpacing: 4,verticalSpacing: 4) {
                    GridRow { Text(""); Text("X"); Text("Y"); Text("Z") }
                    corner(second: false)
                    corner(second: true)
                }.disabled(editing.busy)
                Picker("Shape",selection: $editing.shape) {
                    ForEach(SelectionShape.allCases,id: \.self) { Text($0.rawValue).tag($0) }
                }.disabled(editing.busy || editing.preview != nil)
                HStack(spacing: 4) {
                    Picker("Block",selection: $editing.materialIndex) {
                        ForEach(EditingSession.materials.indices,id: \.self) { Text(EditingSession.materials[$0].0).tag($0) }
                    }.labelsHidden().frame(width: 136).disabled(editing.busy || editing.preview != nil)
                    Button("Fill…") { editing.propose(erase: false) }.disabled(editing.busy)
                    Button("Erase…") { editing.propose(erase: true) }.disabled(editing.busy)
                }
            }
            if editing.selection != nil {
                DisclosureGroup("Block state…") {
                    HStack {
                        TextField("minecraft:stone",text: $editing.blockIdentifier).textFieldStyle(.roundedBorder)
                        Button("Pick") { editing.sampleBlock() }
                    }
                }.disabled(editing.busy || editing.preview != nil)
                HStack {
                    Picker("Replace",selection: $editing.replaceIndex) {
                        ForEach(EditingSession.materials.indices,id: \.self) { Text(EditingSession.materials[$0].0).tag($0) }
                    }
                    Button("Replace…") { editing.propose(erase: false,replace: true) }
                }.disabled(editing.busy || editing.preview != nil)
                DisclosureGroup("Selection and fill options…") {
                    HStack {
                        Button("Connected") { editing.selectConnected(planar: false) }
                        Button("Plane") { editing.selectConnected(planar: true) }
                        Picker("Axis",selection: $editing.transformAxis) {
                            ForEach(BlockAxis.allCases,id: \.self) { Text($0.rawValue).tag($0) }
                        }.labelsHidden().frame(width: 64)
                    }
                    if let count = editing.selectedCells?.count { Text("\(count.formatted()) selected cells") }
                    TextField("Only: stone | dirt & y=0..64",text: $editing.filterExpression).textFieldStyle(.roundedBorder)
                    Text("Conditions: air, solid, nbt, @property=value; ! excludes, & combines, | accepts either.")
                        .font(.system(size: 11)).fixedSize(horizontal: false,vertical: true)
                    TextField("Mix: 3*stone; 1*dirt",text: $editing.mixture).textFieldStyle(.roundedBorder)
                    HStack {
                        Picker("Mix",selection: $editing.gradient) {
                            ForEach(["Random","X","Y","Z"],id: \.self) { Text($0).tag($0) }
                        }
                        Text("Seed")
                        TextField("Seed",value: $editing.mixtureSeed,formatter: Self.integer).textFieldStyle(.roundedBorder).frame(width: 72)
                    }
                    HStack {
                        Text("Nudge")
                        ForEach(BlockAxis.allCases,id: \.self) { axis in
                            Button("\(axis.rawValue)−") { editing.nudge(axis,amount: -1) }
                            Button("+") { editing.nudge(axis,amount: 1) }
                        }
                    }
                }.disabled(editing.busy || editing.preview != nil)
                HStack {
                    Button("Copy") { editing.copy() }
                    Button("Move…") { editing.copy(move: true) }
                    Button("Paste…") { editing.paste() }.disabled(editing.clipboard == nil)
                }.disabled(editing.busy)
            }
            if editing.selection != nil {
                DisclosureGroup("Inspect and block NBT…") {
                    Button("Inspect corner A") { editing.inspectBlock() }
                    if !editing.inspectedState.isEmpty { Text(editing.inspectedState).textSelection(.enabled).fixedSize(horizontal: false,vertical: true) }
                    if editing.inspectedObject {
                        TextEditor(text: $editing.objectNBT).font(.system(size: 11,design: .monospaced)).frame(height: 180)
                        HStack {
                            Button("Preview NBT") { editing.proposeNBT() }
                            Button("Clear NBT…") { editing.proposeNBT(remove: true) }
                        }
                    }
                }.disabled(editing.busy || editing.preview != nil)
            }
            if let clipboard = editing.clipboard {
                DisclosureGroup("Clipboard · \(clipboard.size.x) × \(clipboard.size.y) × \(clipboard.size.z)") {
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
                        TextField("X",value: $editing.stepX,formatter: Self.integer).textFieldStyle(.roundedBorder)
                        TextField("Y",value: $editing.stepY,formatter: Self.integer).textFieldStyle(.roundedBorder)
                        TextField("Z",value: $editing.stepZ,formatter: Self.integer).textFieldStyle(.roundedBorder)
                    }.disabled(editing.preview != nil)
                    Text("Step X / Y / Z is the offset between copies. Move always transfers every selected block.")
                        .font(.system(size: 11)).fixedSize(horizontal: false,vertical: true)
                }.disabled(editing.busy)
            }
            if let preview = editing.preview,preview.clipboard != nil {
                Text("\(preview.label) to")
                HStack {
                    ForEach(0..<3) { axis in
                        TextField(["X","Y","Z"][axis],value: destination(axis),formatter: Self.integer).textFieldStyle(.roundedBorder)
                    }
                }.disabled(editing.busy)
            }
            if editing.preview != nil || editing.busy {
                HStack {
                    if !editing.busy { Button("Apply") { editing.apply() }.keyboardShortcut(.return,modifiers: []) }
                    Button("Cancel") { editing.cancel() }.disabled(!editing.canCancel)
                }
            }
            HStack(spacing: 8) {
                Button("Undo") { editing.undo() }.disabled(!editing.canUndo || editing.busy).keyboardShortcut("z",modifiers: .command)
                Button("Redo") { editing.redo() }.disabled(!editing.canRedo || editing.busy).keyboardShortcut("z",modifiers: [.command,.shift])
                if editing.selection != nil { Button("Clear") { editing.clear() }.disabled(editing.busy) }
            }
            Text(editing.message).fixedSize(horizontal: false,vertical: true)
            HStack {
                Button("Import…") { editing.importStructure() }
                Button("Export…") { editing.exportStructure() }.disabled(editing.clipboard == nil)
                Button(editing.structure == nil ? "Save copy…" : "Save as…") { editing.saveCopy() }
            }.disabled(editing.busy || editing.fileBusy)
            if !editing.fileMessage.isEmpty { Text(editing.fileMessage).fixedSize(horizontal: false,vertical: true) }
            Text("Edits are kept in a separate draft").font(.system(size: 11))
        }.font(.custom("Monocraft",size: 12)).frame(width: 328,alignment: .leading).padding(8)
            .background(Color(red: 0.94,green: 0.93,blue: 0.84).opacity(0.95))
    }

    private func destination(_ axis: Int) -> Binding<Int> {
        Binding {
            let p = editing.preview?.selection.lower ?? BlockPosition(x: 0,y: 0,z: 0)
            return [p.x,p.y,p.z][axis]
        } set: { value in
            guard let p = editing.preview?.selection.lower else { return }
            var xyz = [p.x,p.y,p.z]; xyz[axis] = value
            editing.movePreview(to: BlockPosition(x: xyz[0],y: xyz[1],z: xyz[2]))
        }
    }

    private func corner(second: Bool) -> some View {
        GridRow {
            Button(second ? "B" : "A") { editing.pickingSecond = second }.help("Pick this corner in the world")
            ForEach(0..<3) { axis in
                TextField("",value: coordinate(second: second,axis: axis),formatter: Self.integer)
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
            var xyz = [p.x,p.y,p.z]; xyz[axis] = value
            editing.setCorner(BlockPosition(x: xyz[0],y: xyz[1],z: xyz[2]),second: second)
        }
    }
}
