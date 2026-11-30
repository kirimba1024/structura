import Document
import Editing
import PixelUI
import SwiftUI
import WorldModel

struct EntityGroupPanel: View {
    @Bindable var editing: EditingSession
    let session: DocumentSession
    var target: SelectionInspectorTarget? = nil
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let group = editing.selectedGroup {
                if !compact {
                    Text("\(group.entities.count) selected entities").font(Appearance.body)
                    PanelNote("Move or delete these objects together. Vehicles include their passengers. Other entities and blocks stay unchanged.")
                }
                HStack(spacing: 4) {
                    ForEach(0..<3) { axis in
                        PixelIntegerField(
                            "Group position", value: coordinate(axis),
                            range: axis == 1 ? CoordinateLimits.height.lowerBound...(CoordinateLimits.height.upperBound - 1) : CoordinateLimits.horizontal,
                            axis: axis,
                            detail: "Move the group's minimum position in whole blocks. Relative positions and data are preserved. Return finishes one move."
                        )
                        .onSubmit { if isCurrent { editing.finishEntityGroupMove() } }
                    }
                    Text("blocks").font(Appearance.note)
                }.disabled(reason: editing.groupMoveUnavailable)
                PixelActionGroup {
                    IconActionButton(CommandIcon.frameSelection.symbol, title: "Frame entity group", detail: "Move the camera to see the selected group.") {
                        session.frameSelection()
                    }
                    IconActionButton(
                        CommandIcon.delete.symbol, title: "Delete selected entities", detail: "Delete exactly this group as one undoable action.",
                        disabledReason: EditorCommand.delete.disabledReason(in: session)
                    ) { EditorCommand.delete.perform(in: session) }
                    IconActionButton(
                        "xmark", title: "Deselect entity group", detail: "Clear this selection without changing the document.",
                        disabledReason: editing.preview != nil ? "Apply or cancel the current preview first" : nil
                    ) { session.clearSelection() }
                }
            }
        }.disabled(reason: editing.busy || editing.fileBusy ? "Wait for the current operation to finish" : !isCurrent ? "The selected group has changed" : nil)
    }

    private var isCurrent: Bool { target == nil || target == session.selectionActionsTarget }

    private func coordinate(_ axis: Int) -> Binding<Int> {
        Binding(
            get: { (editing.groupMovePosition ?? editing.displayedGroup?.bounds.lower)?[BlockAxis.allCases[axis]] ?? 0 },
            set: { value in
                guard isCurrent else { return }
                guard let point = editing.groupMovePosition ?? editing.displayedGroup?.bounds.lower else { return }
                editing.moveEntityGroup(to: point.replacing(BlockAxis.allCases[axis], with: value))
            })
    }
}
