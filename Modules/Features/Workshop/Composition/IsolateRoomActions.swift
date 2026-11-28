import PixelUI
import SwiftUI

struct IsolateRoomActions: View {
    @Bindable var session: DocumentSession

    var body: some View {
        PixelActionGroup {
            IconActionButton(
                CommandIcon.newStructure.symbol, title: "New structure", detail: "Start an empty Isolate room after resolving the current room's unsaved work."
            ) {
                session.workshop.createEmptyIsolation(from: session)
            }
            IconActionButton(
                CommandIcon.openStructure.symbol, title: "Open structure in Isolate",
                detail: "Open a structure file in this room. Existing unsaved work is resolved before replacement."
            ) { session.workshop.openFile() }
            IconActionButton(
                CommandIcon.structures.symbol, title: "Structure collection", detail: "Browse your structure folder and open a chosen file in Isolate."
            ) {
                session.workshop.browseCollection()
            }
        }.disabled(session.workshop.busy)
    }
}
