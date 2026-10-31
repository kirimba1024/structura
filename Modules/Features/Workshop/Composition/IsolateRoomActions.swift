import Editing
import PixelUI
import SwiftUI

struct IsolateRoomActions: View {
    @Bindable var session: DocumentSession

    var body: some View {
        PixelActionGroup {
            IconActionButton("plus",title: "New structure",detail: "Start an empty Isolate room after resolving the current room's unsaved work.") { session.workshop.createEmptyIsolation(from: session) }
            IconActionButton("folder",title: "Open structure in Isolate",detail: "Open a structure file in this room. Existing unsaved work is resolved before replacement.") { session.workshop.openFile() }
            IconActionButton("square.grid.2x2",title: "Structure collection",detail: "Browse your structure folder and open a chosen file in Isolate.") { session.workshop.browseCollection() }
            IconActionButton("doc.on.clipboard",title: "Place room in source document",detail: "Prepare an independent copy in the return document. The room stays intact.",disabledReason: placementUnavailable) {
                Task {
                    do { try await session.workshop.placeInDocument() }
                    catch { session.issues.report(error.localizedDescription) }
                }
            }
        }.disabled(session.workshop.busy)
    }

    private var placementUnavailable: String? {
        guard let editing = session.workshop.isolationReturnDocument?.editing else { return "Open a destination document first" }
        if editing.preview != nil || editing.brushModel.strokeActive { return "Finish or cancel the destination's pending edit first" }
        return nil
    }
}
