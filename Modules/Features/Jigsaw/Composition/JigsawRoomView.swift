import Editing
import Jigsaw
import PixelUI
import SwiftUI

struct JigsawRoomView: View {
    @Bindable var session: DocumentSession

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                HStack(spacing: 4) {
                    IconActionButton(
                        "arrow.uturn.backward", title: "Return to source",
                        detail: "Return to the previous document. The jigsaw project and its part keep their own edits."
                    ) { session.workshop.returnToDocument() }
                    Text("Jigsaw · " + (session.application.jigsaw.project?.id ?? "New project")).font(Appearance.note).lineLimit(1)
                    Spacer(minLength: 0)
                }.padding(.horizontal, 8).frame(height: WorkspaceDocumentContext.height)
                if let editing = session.editing {
                    PointerTools(editing: editing, session: session).buttons.padding(.horizontal, Appearance.panelPadding).padding(.vertical, 4)
                }
                JigsawPanel(session: session)
            }.frame(width: Appearance.panelWidth).background(Appearance.paper)
            JigsawGraphPanel(session: session, expanded: true)
        }
    }
}
