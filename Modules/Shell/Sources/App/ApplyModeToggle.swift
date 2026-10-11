import Editing
import SwiftUI

struct ApplyModeToggle: View {
    @Bindable var editing: EditingSession
    var body: some View {
        Toggle("Apply immediately",isOn: Binding(get: { editing.brushModel.applyImmediately },set: { editing.setApplyImmediately($0) }))
            .disabled(!editing.canChangeApplyMode)
            .help("Accept brush strokes, moves, rotations and placement when the gesture finishes. Explicit Preview actions still wait for Apply. This does not save files.")
    }
}
