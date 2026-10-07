import SwiftUI

struct ActionBar: View {
    @Bindable var editing: EditingSession
    @Bindable var placing: PlacementSession
    var session: EditorSession?

    init(editing: EditingSession,session: EditorSession? = nil) { self.editing = editing; placing = editing.placement; self.session = session }

    var body: some View {
        VStack(alignment: .leading,spacing: 4) {
            HStack(spacing: 4) {
                if let session,session.scenePlayer.selected != nil,editing.brushModel.pointerTool == .select {
                    Button("Cancel") { session.entityTransform.cancel(in: session) }.disabled(!session.entityTransform.hasPlayerPreview)
                    Button("Apply") { Task { await session.entityTransform.applyPlayer(in: session) } }.disabled(!session.entityTransform.hasPlayerPreview)
                    Button("Save player") { Task { await session.entityTransform.savePlayer(in: session) } }.disabled(session.players.busy).frame(width: 120)
                } else {
                let primary = EditorCommand.primary(in: editing)
                Button(primary.title) { primary.perform(in: editing) }
                    .disabled(!primary.enabled(in: editing)).help(temporary ? cancelTitle : "Undo the last action")
                    .frame(maxWidth: .infinity)
                ForEach([EditorCommand.redo,.apply,.save],id: \.self) { command in
                    Button(command.title) { command.perform(in: editing) }
                        .disabled(!command.enabled(in: editing)).frame(maxWidth: .infinity)
                }
                }
            }.buttonStyle(PixelButtonStyle(expands: true)).frame(height: Appearance.controlHeight)
            Text(status).font(Appearance.note).lineLimit(2).truncationMode(.tail)
                .fixedSize(horizontal: false,vertical: true)
                .frame(maxWidth: .infinity,minHeight: 28,maxHeight: 28,alignment: .topLeading).help(status)
        }.font(Appearance.body).frame(width: Appearance.panelWidth-16,height: Appearance.actionHeight)
    }

    private var temporary: Bool { editing.preview != nil || editing.brushModel.strokeActive || editing.isStamping }
    private var status: String {
        if let session,session.scenePlayer.selected != nil,editing.brushModel.pointerTool == .select {
            return session.entityTransform.hasPlayerPreview ? "Player preview · Apply or Cancel" : [session.players.status,"Save player writes this profile"].filter { !$0.isEmpty }.joined(separator: " · ")
        }
        return [editing.statusModel.isDirty ? "Unsaved changes" : "Saved",editing.previewDetail,editing.statusModel.fileMessage,editing.statusModel.message]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private var cancelTitle: String {
        if editing.brushModel.strokeActive { return "Cancel stroke" }
        if editing.preview?.isPlacement == true { return "Cancel placement" }
        return editing.preview == nil ? "Cancel" : "Cancel preview"
    }

    var placement: some View {
        VStack(alignment: .leading,spacing: 4) {
            Toggle("Apply immediately",isOn: $editing[dynamicMember: \.brushModel.applyImmediately]).disabled(editing.busy || editing.brushModel.strokeActive)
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
                    Text("Duplicate").font(Appearance.body)
                    Spacer()
                    Button("Done") { editing.placement.stopStamping(); editing.statusModel.message = "Duplication stopped" }
                }
                Stepper("Spacing: \(placing.spacing)",value: $placing.spacing,in: 1...512)
                PanelNote(editing.brushModel.applyImmediately ? "Click or drag to place copies. Undo reverses each copy." : "Click to preview a copy, then Apply or Cancel.")
            } else {
                Toggle("Follow cursor",isOn: $placing.followsCursor)
                PanelNote(editing.brushModel.applyImmediately ? "Click to apply the placement. Undo reverses it." : "Click to fix the preview, then Apply. Esc or Cancel discards it.")
                HStack {
                    Text("To")
                    ForEach(BlockAxis.allCases,id: \.self) { axis in
                        if editing.preview?.placement?.clipboard.isEntityOnly == true {
                            TextField(axis.rawValue,value: entityDestination(axis),format: .number.precision(.fractionLength(0...3))).modifier(PixelTextFieldAppearance())
                        } else {
                            TextField(axis.rawValue,value: destination(axis),formatter: Formatter.blockCoordinate).modifier(PixelTextFieldAppearance())
                        }
                    }
                }.disabled(editing.busy)
            }
        }
    }

    private func entityDestination(_ axis: BlockAxis) -> Binding<Double> {
        Binding { editing.preview?.placement?.position[axis.index] ?? 0 } set: { value in
            guard var point = editing.preview?.placement?.position else { return }
            point[axis.index] = value
            editing.moveEntityPreview(to: point)
        }
    }

    private func destination(_ axis: BlockAxis) -> Binding<Int> {
        Binding {
            let p = editing.preview?.selection.lower ?? BlockPosition.zero
            return p[axis]
        } set: { value in
            guard let p = editing.preview?.selection.lower else { return }
            editing.movePreview(to: p.replacing(axis,with: value))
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
