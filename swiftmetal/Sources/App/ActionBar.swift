import SwiftUI

struct ActionBar: View {
    @ObservedObject var editing: EditingSession

    var body: some View {
        VStack(alignment: .leading,spacing: 6) {
            if let preview = editing.preview {
                Text(preview.label).font(Appearance.font(13))
                if !editing.previewDetail.isEmpty { PanelNote(editing.previewDetail) }
                if preview.clipboard != nil { placement }
            }
            HStack(spacing: 8) {
                if temporary || editing.busy {
                    if !editing.busy {
                        Button("Apply") { editing.apply() }.disabled(editing.strokeActive).help("Return in the scene also applies")
                    }
                    Button(cancelTitle) { editing.cancel() }.disabled(!editing.canCancel).keyboardShortcut("z",modifiers: .command)
                } else {
                    Button("Undo") { editing.undo() }.disabled(!editing.canUndo).keyboardShortcut("z",modifiers: .command)
                    Button("Redo") { editing.redo() }.disabled(!editing.canRedo).keyboardShortcut("z",modifiers: [.command,.shift])
                }
                Spacer()
                Button("Save") { editing.save() }.keyboardShortcut("s",modifiers: .command).disabled(editing.busy || editing.fileBusy)
            }
            Text(editing.message).fixedSize(horizontal: false,vertical: true)
            if !editing.fileMessage.isEmpty { PanelNote(editing.fileMessage) }
            PanelNote(editing.isDirty ? "Unsaved edits · recovery draft kept" : "Saved · Undo history kept")
        }
        .font(Appearance.body).frame(width: Appearance.panelWidth-16,alignment: .leading).padding(8)
        .background(Appearance.paper.opacity(0.95))
    }

    private var temporary: Bool { editing.preview != nil || editing.strokeActive }

    private var cancelTitle: String {
        if editing.strokeActive { return "Cancel stroke" }
        if editing.preview?.clipboard != nil { return "Cancel placement" }
        return editing.preview == nil ? "Cancel" : "Cancel preview"
    }

    private var placement: some View {
        VStack(alignment: .leading,spacing: 4) {
            if editing.preview?.isPlacement == true {
                HStack(spacing: 12) {
                    Text("Place")
                    Toggle("Blocks",isOn: Binding(get: { editing.preview?.blocks ?? true },set: { editing.setPlacement(blocks: $0) }))
                        .disabled(editing.busy || editing.preview?.creatures == false).help("Blocks, including chests and other block data")
                    Toggle("Creatures",isOn: Binding(get: { editing.preview?.creatures ?? true },set: { editing.setPlacement(creatures: $0) }))
                        .disabled(editing.busy || editing.preview?.blocks == false).help("Creatures with their riders")
                }
            }
            Toggle("Follow cursor",isOn: $editing.followsCursor)
            PanelNote("Click the scene to place it; drag a colored axis to move along it.")
            HStack {
                Text("To")
                ForEach(0..<3,id: \.self) { axis in
                    TextField(["X","Y","Z"][axis],value: destination(axis),formatter: Formatter.blockCoordinate).textFieldStyle(.roundedBorder)
                }
            }.disabled(editing.busy)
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
