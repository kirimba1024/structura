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
                HStack(spacing: 6) {
                    ForEach(0..<3,id: \.self) { axis in
                        VStack(alignment: .leading,spacing: 2) {
                            Text(["X","Y","Z"][axis])
                            TextField("Position",value: coordinate(axis),format: .number).modifier(PixelTextFieldAppearance())
                        }
                    }
                }
                HStack {
                    Button("Use selection") { useSelection() }.disabled(editing.selection == nil)
                    Button("Use camera") { position = session.camera.position }
                }
                DisclosureGroup("Custom NBT…") {
                    TextEditor(text: $creation.nbt).font(.system(size: 12,design: .monospaced)).frame(height: 160)
                        .hoverHint("Custom NBT\nOptional compound, for example {Health:20f}. Preserve custom fields and passengers with fresh entity IDs. ID and position use the fields above.")
                }
                Button(editing.brushModel.applyImmediately ? "Add" : "Preview addition") { editing.createEntity(creation,at: position) }
                    .hoverHint("Add entity\nUse Custom NBT for fields required by a mod. Esc or Cancel discards the preview; Undo reverses an accepted addition.")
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
