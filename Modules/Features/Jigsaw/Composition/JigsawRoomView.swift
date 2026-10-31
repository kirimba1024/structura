import Editing
import Jigsaw
import PixelUI
import SwiftUI

struct JigsawRoomView: View {
    @Bindable var session: DocumentSession

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .topLeading) {
                JigsawGraphPanel(session: session, expanded: true)
                HStack(spacing: 4) {
                    IconActionButton(
                        "arrow.left", title: "Return to source",
                        detail: "Return to the previous document. The jigsaw project and its part keep their own edits."
                    ) { session.workshop.returnToDocument() }
                    Text("Jigsaw · " + (session.application.jigsaw.project?.title ?? "New project")).font(Appearance.note).lineLimit(1)
                        .padding(4).background(Appearance.paper)
                    Spacer(minLength: 0)
                    WorkspaceRoomControls(session: session)
                }.padding(.horizontal, 8).frame(height: WorkspaceDocumentContext.height).environment(\.pixelOverlayControls,true)
                if let editing = session.editing, session.sidePanelsShown {
                    WorkspaceToolDock(session: session,editing: editing,top: WorkspaceDocumentContext.height+8)
                }
            }.workspaceToolLayout(in: session)
        }
    }
}
