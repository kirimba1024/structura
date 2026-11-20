import DataUI
import Document
import Editing
import Formats
import MapsCore
import Meshing
import Minecraft
import PixelUI
import SwiftUI
import WorldModel

struct EntityCreationPanel: View {
    @Bindable var editing: EditingSession
    let session: DocumentSession
    @State private var creation = EntityCreation()
    @State private var quantity = "1"
    @State private var position = SIMD3<Double>.zero
    @State private var expanded = false

    init(editing: EditingSession, session: DocumentSession, creation: EntityCreation = EntityCreation(), expanded: Bool = false) {
        self.editing = editing
        self.session = session
        _creation = State(initialValue: creation)
        _quantity = State(initialValue: String(creation.count))
        _expanded = State(initialValue: expanded)
    }

    var body: some View {
        DisclosureGroup("Add entity or dropped item", isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: Appearance.grid) {
                    PixelPicker(title: "Object kind", selection: $creation.kind, values: EntityCreationKind.allCases)
                    if creation.kind == .item {
                        Text("Quantity").font(Appearance.note)
                        TextField("", text: $quantity).modifier(PixelTextFieldAppearance())
                            .frame(width: 64).accessibilityLabel("Item count")
                            .hoverHint("Item count · 1…\(maximumCount)\n" + (countFailure ?? "Number of items in the dropped stack. Return adds the stack."))
                            .onSubmit(add)
                    }
                }
                ResourcePicker(identifier: $creation.identifier, materials: editing.exportMaterials, kind: creation.kind == .item ? "item" : "entity")
                HStack(spacing: Appearance.grid) {
                    ForEach(0..<3, id: \.self) { axis in
                        EditingCoordinateField(
                            title: "New object position", value: coordinate(axis), axis: BlockAxis.allCases[axis],
                            height: editing.height.minimum..<editing.height.maximum,
                            detail:
                                "Position in blocks inside the active document. Structures use local coordinates; worlds use world coordinates. Decimal values are supported. The document changes only after the addition is accepted."
                        )
                    }
                    Text("blocks").font(Appearance.note)
                }
                PixelActionGroup {
                    IconActionButton(
                        "plus", title: editing.brushModel.applyImmediately ? "Add object" : "Preview addition",
                        detail: "Add this object at the specified position. Custom NBT supplies additional fields. Undo reverses an accepted addition.",
                        disabledReason: countFailure, action: add)
                    IconActionButton(
                        "selection.pin.in.out", title: "Use selection",
                        detail: "Fill the position from the selected region. This does not add or move an object.",
                        disabledReason: editing.selection == nil ? "Select a block or region first" : nil
                    ) { useSelection() }.frame(width: Appearance.controlHeight)
                    IconActionButton("camera", title: "Use camera", detail: "Fill the position from the current camera. This does not add or move an object.") {
                        position = session.camera.position
                    }.frame(width: Appearance.controlHeight)
                }
                TextEditor(text: $creation.nbt).font(.system(size: 12, design: .monospaced)).modifier(PixelTextEditorAppearance()).frame(height: 80)
                    .accessibilityLabel("Custom NBT")
                    .hoverHint(
                        "Custom NBT\nOptional compound, for example {Health:20f}. Custom fields and passengers are preserved with fresh entity IDs. ID and position use the fields above."
                    )
            }
        }.disabled(
            reason: editing.busy || editing.fileBusy
                ? "Wait for the current operation to finish" : editing.preview != nil ? "Apply or cancel the current preview first" : nil
        )
        .onAppear { if editing.selection != nil { useSelection() } else { position = session.camera.position } }
        .onChange(of: creation.kind) { _, kind in creation.identifier = kind == .item ? "minecraft:diamond" : "minecraft:cow" }
    }

    private var maximumCount: Int {
        ItemStackSchema(
            dataVersion: editing.virtualStructure?.value.dataVersion ?? editing.structure?.clipboard.dataVersion ?? editing.worldDataVersion
                ?? MinecraftTarget.dataVersion
        ).maximumCount
    }

    private var countFailure: String? {
        guard creation.kind == .item else { return nil }
        guard let value = Int(quantity), (1...maximumCount).contains(value) else { return "Enter a whole number from 1 to \(maximumCount)." }
        return nil
    }

    private func add() {
        guard countFailure == nil else { return }
        var value = creation
        if creation.kind == .item {
            guard let count = Int(quantity) else { return }
            value.count = count
        }
        editing.createEntity(value, at: position)
    }

    private func coordinate(_ axis: Int) -> Binding<Double> {
        Binding(get: { position[axis] }, set: { position[axis] = $0 })
    }

    private func useSelection() {
        guard let selection = editing.selection else { return }
        position = SIMD3(
            Double(selection.lower.x + selection.upper.x) / 2 + 0.5, Double(selection.lower.y + 1), Double(selection.lower.z + selection.upper.z) / 2 + 0.5)
    }
}
