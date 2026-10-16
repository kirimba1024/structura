import Editing
import SwiftUI

struct ApplyModeToggle: View {
    @Bindable var editing: EditingSession
    var body: some View {
        Toggle(editing.structure == nil ? "Apply immediately" : "Preview each edit",isOn: Binding(get: { editing.structure == nil ? editing.brushModel.applyImmediately : !editing.brushModel.applyImmediately },set: { editing.setApplyImmediately(editing.structure == nil ? $0 : !$0) }))
            .disabled(!editing.canChangeApplyMode)
            .help(editing.structure == nil ? "Accept brush strokes, moves, rotations and placement when the gesture finishes. Explicit Preview actions still wait for Apply. This does not save files." : "Show a preview before each edit. Turn off to build directly; one completed gesture is one Undo. Save writes the file.")
    }
}
