import Editing
import Jigsaw
import PixelUI
import SwiftUI

struct JigsawRoomView: View {
    @Bindable var session: DocumentSession

    private var showsTools: Bool {
        session.sidePanelsShown && !session.application.jigsaw.showsStart && session.editing != nil
    }

    private var leadingInset: CGFloat {
        guard showsTools else { return 0 }
        return 8 + WorkspaceToolDock.railWidth + WorkspaceToolDock.gap
            + (session.toolControlsShown && !session.isFlying ? Appearance.panelWidth + WorkspaceToolDock.gap : 0)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            JigsawGraphPanel(session: session, expanded: true)
                .padding(.leading, leadingInset).padding(.top, WorkspaceDocumentContext.height)
            HStack(spacing: 4) {
                IconActionButton(
                    "arrow.left", title: "Return to source",
                    detail: "Return to the previous document. The jigsaw project and its part keep their own edits."
                ) { session.workshop.returnToDocument() }
                Text("Jigsaw · " + (session.application.jigsaw.project?.title ?? "New project")).font(Appearance.note).lineLimit(1)
                    .padding(4).background(Appearance.paper)
                Spacer(minLength: 0)
                WorkspaceRoomControls(session: session)
            }.padding(.horizontal, 8).frame(height: WorkspaceDocumentContext.height).environment(\.pixelOverlayControls, true)
            if showsTools, let editing = session.editing {
                WorkspaceToolDock(session: session, editing: editing, top: WorkspaceDocumentContext.height + 8)
            }
        }.background(Appearance.paper).workspaceToolLayout(in: session)
    }
}
