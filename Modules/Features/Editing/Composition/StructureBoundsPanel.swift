import Editing
import PixelUI
import SwiftUI
import WorldModel

struct StructureBoundsPanel: View {
    @Bindable var editing: EditingSession

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let snapshot = editing.currentStructureBounds, let bounds = editing.structureBoundsEditor.bounds {
                row("Size", size: true, bounds: bounds, revision: snapshot.revision)
                row("From", size: false, bounds: bounds, revision: snapshot.revision)
                TextActionButton(
                    "Expand to selection", detail: "Include the selected region without moving or removing contents. Undo restores the previous size.",
                    disabledReason: editing.expandBoundsToSelectionUnavailable
                ) { editing.expandStructureBoundsToSelection() }
                Toggle("Trim contents", isOn: Binding(get: { editing.structureBoundsEditor.trimming }, set: { editing.structureBoundsEditor.setTrimming($0) }))
                    .hoverHint(
                        "Trim contents\nAllow the boundary to cross blocks and entities. Red areas are removed only when you choose Apply. Vehicles and passengers are removed together."
                    )
                if editing.structureBoundsEditor.removesContents {
                    PanelNote("Red areas will be removed. Undo restores contents and size together.").foregroundStyle(.red)
                } else {
                    PanelNote(
                        editing.structureBoundsEditor.trimming
                            ? "Drag a face handle. Review red areas, then Apply to trim."
                            : "Drag a handle or enter a size. Turn on Trim contents to cut through blocks or entities.")
                }
                if editing.structureBoundsEditor.draft != nil {
                    HStack(spacing: 4) {
                        TextActionButton("Apply", detail: "Accept this structure size and any red trimmed contents as one undoable action.", prominent: true) {
                            editing.applyStructureBounds()
                        }
                        TextActionButton("Cancel", detail: "Keep the current structure and size.") { editing.structureBoundsEditor.cancel() }
                    }
                }
            } else {
                PanelNote(editing.busy ? "Checking structure contents…" : editing.structureBoundsEditor.failure ?? "Structure bounds are unavailable.")
                if !editing.busy {
                    TextActionButton("Retry", detail: "Check the structure's current contents again.") { editing.prepareStructureBounds(retry: true) }
                }
            }
        }
        .disabled(editing.busy || editing.fileBusy)
        .onAppear { editing.prepareStructureBounds() }
        .onChange(of: editing.documentRevision) { _, _ in editing.prepareStructureBounds() }
        .onChange(of: editing.busy) { _, busy in if !busy { editing.prepareStructureBounds() } }
        .onChange(of: editing.fileBusy) { _, busy in if !busy { editing.prepareStructureBounds() } }
        .onDisappear {
            editing.structureBoundsEditor.cancel()
            editing.structureBoundsEditor.setTrimming(false)
        }
    }

    private func row(_ title: String, size: Bool, bounds: BlockSelection, revision: UInt64) -> some View {
        HStack(spacing: 4) {
            Text(title).font(Appearance.note).frame(width: 32, alignment: .leading)
            ForEach(BlockAxis.allCases, id: \.self) { axis in
                PixelCommittedIntegerField(
                    title + " " + axis.rawValue,
                    value: Binding(
                        get: { size ? bounds.dimensions[axis.index] : bounds.lower[axis] },
                        set: { value in
                            let low = size ? bounds.lower : bounds.lower.replacing(axis, with: value)
                            let high = bounds.upper.replacing(axis, with: size ? low[axis] + value - 1 : max(value, bounds.upper[axis]))
                            editing.proposeStructureBounds(BlockSelection(low, high), accepting: true)
                        }),
                    range: size
                        ? 1...min(
                            DocumentLimits.cells,
                            (axis == .y ? CoordinateLimits.height.upperBound - 1 : CoordinateLimits.horizontal.upperBound) - bounds.lower[axis] + 1)
                        : axis == .y ? CoordinateLimits.height.lowerBound...(CoordinateLimits.height.upperBound - 1) : CoordinateLimits.horizontal,
                    identity: { AnyHashable("\(ObjectIdentifier(editing))-\(revision)-\(size)-\(axis.rawValue)") }
                )
                .modifier(
                    PixelTextFieldAppearance(
                        axis: axis.index, title: title,
                        detail: "Whole blocks. Return accepts the boundary; Escape restores the current value. Contents stay at their coordinates."))
            }
            Text("blocks").font(Appearance.note)
        }
    }
}
