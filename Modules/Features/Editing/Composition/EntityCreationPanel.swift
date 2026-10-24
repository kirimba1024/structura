import Editing
import DataUI
import PixelUI
import Meshing
import MapsCore
import Document
import SwiftUI

struct EntityCreationPanel: View {
    @Bindable var editing: EditingSession
    let session: DocumentSession
    @State private var creation = EntityCreation()
    @State private var position = SIMD3<Double>.zero
    @State private var expanded = false

    init(editing: EditingSession,session: DocumentSession,creation: EntityCreation = EntityCreation(),expanded: Bool = false) {
        self.editing = editing; self.session = session
        _creation = State(initialValue: creation)
        _expanded = State(initialValue: expanded)
    }

    var body: some View {
        DisclosureGroup("Add entity or dropped item…",isExpanded: $expanded) {
            VStack(alignment: .leading,spacing: 6) {
                PixelPicker(title: "Kind",selection: $creation.kind,values: EntityCreationKind.allCases)
                ResourcePicker(identifier: $creation.identifier,materials: editing.exportMaterials,kind: creation.kind == .item ? "item" : "entity")
                if creation.kind == .item { Stepper("Count: \(creation.count)",value: $creation.count,in: 1...127) }
                HStack(spacing: Appearance.grid) {
                    ForEach(0..<3,id: \.self) { axis in
                        TextField("",value: coordinate(axis),format: .number)
                            .modifier(PixelTextFieldAppearance(axis: axis,title: "Position",detail: "Set the new object's position in the active document. Structures use local coordinates; worlds use world coordinates. Decimal values are supported. The document changes only after the addition is accepted."))
                    }
                }
                HStack(spacing: Appearance.grid) {
                    IconActionButton("selection.pin.in.out",title: "Use selection",detail: "Fill the position from the selected region. This does not add or move an object.",disabledReason: editing.selection == nil ? "Select a block or region first" : nil) { useSelection() }.frame(width: Appearance.controlHeight)
                    IconActionButton("camera",title: "Use camera",detail: "Fill the position from the current camera. This does not add or move an object.") { position = session.camera.position }.frame(width: Appearance.controlHeight)
                }
                DisclosureGroup("Custom NBT…") {
                    TextEditor(text: $creation.nbt).font(.system(size: 12,design: .monospaced)).modifier(PixelTextEditorAppearance()).frame(height: 160)
                        .hoverHint("Custom NBT\nOptional compound, for example {Health:20f}. Preserve custom fields and passengers with fresh entity IDs. ID and position use the fields above.")
                }
                IconActionButton("plus",title: editing.brushModel.applyImmediately ? "Add entity" : "Preview addition",detail: "Add this object at the specified position. Use Custom NBT for fields required by a mod. Esc or Cancel discards a preview; Undo reverses an accepted addition.") { editing.createEntity(creation,at: position) }.frame(width: Appearance.controlHeight)
            }
        }.disabled(editing.busy || editing.fileBusy || editing.preview != nil)
            .onAppear { if editing.selection != nil { useSelection() } else { position = session.camera.position } }
            .onChange(of: creation.kind) { _,kind in creation.identifier = kind == .item ? "minecraft:diamond" : "minecraft:cow" }
    }

    private func coordinate(_ axis: Int) -> Binding<Double> {
        Binding(get: { position[axis] },set: { position[axis] = $0 })
    }

    private func useSelection() {
        guard let selection = editing.selection else { return }
        position = SIMD3(Double(selection.lower.x+selection.upper.x)/2+0.5,Double(selection.lower.y+1),Double(selection.lower.z+selection.upper.z)/2+0.5)
    }
}
