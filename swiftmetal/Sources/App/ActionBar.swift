import SwiftUI

struct ActionBar: View {
    @ObservedObject var editing: EditingSession
    @ObservedObject var placing: PlacementSession

    init(editing: EditingSession) { self.editing = editing; placing = editing.placement }

    var body: some View {
        VStack(alignment: .leading,spacing: 4) {
            HStack(spacing: 4) {
                Button(temporary || editing.busy ? "Cancel" : "Undo") {
                    if temporary || editing.busy { editing.cancel() } else { editing.undo() }
                }.disabled(temporary || editing.busy ? !editing.canCancel : !editing.canUndo || editing.placement.reading)
                    .help(temporary ? cancelTitle : "Undo the last action")
                    .frame(maxWidth: .infinity)
                Button("Redo") { editing.redo() }.disabled(temporary || editing.busy || editing.placement.reading || !editing.canRedo)
                    .frame(maxWidth: .infinity)
                Button("Apply") { editing.apply() }.disabled(editing.preview == nil || editing.strokeActive || editing.busy)
                    .frame(maxWidth: .infinity)
                Button("Save") { editing.save() }
                    .disabled(editing.busy || editing.fileBusy).frame(maxWidth: .infinity)
            }.buttonStyle(PixelButtonStyle(expands: true)).frame(height: Appearance.controlHeight)
            ScrollView {
                Text(([editing.isDirty ? "Unsaved changes" : "Saved",editing.previewDetail,editing.fileMessage] + (editing.preview != nil || editing.isStamping || editing.busy ? [editing.message] : [])).filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(Appearance.note).frame(maxWidth: .infinity,alignment: .leading).fixedSize(horizontal: false,vertical: true)
            }.frame(height: 24)
        }.font(Appearance.body).frame(width: Appearance.panelWidth-16,height: Appearance.actionHeight)
    }

    private var temporary: Bool { editing.preview != nil || editing.strokeActive }

    private var cancelTitle: String {
        if editing.strokeActive { return "Cancel stroke" }
        if editing.preview?.isPlacement == true { return "Cancel placement" }
        return editing.preview == nil ? "Cancel" : "Cancel preview"
    }

    var placement: some View {
        VStack(alignment: .leading,spacing: 4) {
            if editing.preview?.isPlacement == true || editing.isStamping {
                HStack(spacing: 12) {
                    Text("Place")
                    Toggle("Blocks",isOn: Binding(get: { editing.preview?.placement?.blocks ?? editing.placement.blocks },set: { editing.setPlacement(blocks: $0) }))
                        .disabled(editing.busy || !editing.placement.creatures).help("Blocks, including chests and other block data")
                    Toggle("Creatures",isOn: Binding(get: { editing.preview?.placement?.creatures ?? editing.placement.creatures },set: { editing.setPlacement(creatures: $0) }))
                        .disabled(editing.busy || !editing.placement.blocks).help("Creatures with their riders")
                }
            }
            if editing.isStamping {
                HStack {
                    Text("Stamp").font(Appearance.body)
                    Spacer()
                    Button("Done") { editing.stopStamping(); editing.message = "Stamp stopped" }
                }
                Stepper("Spacing: \(placing.spacing)",value: $placing.spacing,in: 1...512)
                PanelNote("Click or drag to stamp immediately. Undo reverses each copy.")
            } else {
                Toggle("Follow cursor",isOn: $placing.followsCursor)
                PanelNote("Click to fix the preview, then Apply. Drag an axis or enter coordinates to adjust it.")
                HStack {
                    Text("To")
                    ForEach(0..<3,id: \.self) { axis in
                        TextField(["X","Y","Z"][axis],value: destination(axis),formatter: Formatter.blockCoordinate).textFieldStyle(PixelTextFieldStyle())
                    }
                }.disabled(editing.busy)
            }
        }
    }

    private func destination(_ axis: Int) -> Binding<Int> {
        Binding {
            let p = editing.preview?.selection.lower ?? BlockPosition(x: 0,y: 0,z: 0)
            return [p.x,p.y,p.z][axis]
        } set: { value in
            guard let p = editing.preview?.selection.lower else { return }
            var xyz = [p.x,p.y,p.z]
            xyz[axis] = value
            editing.movePreview(to: BlockPosition(x: xyz[0],y: xyz[1],z: xyz[2]))
        }
    }
}

extension Formatter {
    @MainActor static let blockCoordinate: NumberFormatter = {
        let value = NumberFormatter()
        value.numberStyle = .decimal; value.usesGroupingSeparator = false
        value.minimum = -30_000_000; value.maximum = 30_000_000
        return value
    }()
}
