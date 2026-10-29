import Editing
import Document
import DataUI
import PixelUI
import WorldModel
import SwiftUI

struct WorkspaceToolbar: View {
    @Bindable var session: DocumentSession
    @Bindable var editing: EditingSession

    var body: some View {
        VStack(alignment: .leading,spacing: 4) {
            ToolbarFlow {
                sceneControls
                ActionBar(session: session)
                if !session.isLocalWorkspace,editing.structure == nil,!session.dimensions.isEmpty {
                    PixelPicker(title: "Dimension",selection: Binding(get: { session.dimensionID },set: { id in
                        if id != session.dimensionID,let dimension = session.dimensions.first(where: { $0.id == id }) { session.chooseShortcut(dimension.storage) }
                    }),values: session.dimensions.map(\.id),label: { id in session.dimensions.first(where: { $0.id == id })?.name ?? id })
                        .frame(width: 136).disabled(!session.canChangeEditorMode)
                        .hoverHint("Dimension\nSwitch between the world's available dimensions. Pending changes are reviewed before leaving.")
                }
                LoadingStatusBar(session: session)
                PerformanceMonitor(session: session)
                IssuesButton(log: session.issues) { session.sheet = .issues }
            }
        }.font(Appearance.note)
    }

    private var sceneControls: some View {
        HStack(spacing: 4) {
            if session.isWorkshop && !session.sidePanelsShown || editing.isolation != nil && !session.isLocalWorkspace {
                let title = session.returnDocumentTitle
                IconActionButton("arrow.uturn.backward",title: title,detail: session.returnDocumentDetail) { session.showWorld() }
            }
            if !session.isLocalWorkspace { SceneLightingControls(session: session) }
            SceneModeControls(session: session)
        }
    }

}

struct ToolbarFlow: Layout {
    var spacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize,subviews: Subviews,cache: inout ()) -> CGSize {
        let frames = frames(width: proposal.width ?? .greatestFiniteMagnitude,subviews: subviews)
        return CGSize(width: proposal.width ?? frames.map(\.maxX).max() ?? 0,height: frames.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect,proposal: ProposedViewSize,subviews: Subviews,cache: inout ()) {
        for (view,frame) in zip(subviews,frames(width: bounds.width,subviews: subviews)) {
            view.place(at: CGPoint(x: bounds.minX+frame.minX,y: bounds.minY+frame.minY),anchor: .topLeading,proposal: ProposedViewSize(frame.size))
        }
    }

    private func frames(width: CGFloat,subviews: Subviews) -> [CGRect] {
        var x: CGFloat = 0,y: CGFloat = 0,rowHeight: CGFloat = 0
        return subviews.map { view in
            let size = view.sizeThatFits(.unspecified)
            if x > 0,x+size.width > width { x = 0; y += rowHeight+spacing; rowHeight = 0 }
            let frame = CGRect(x: x,y: y,width: size.width,height: size.height)
            x += size.width+spacing; rowHeight = max(rowHeight,size.height)
            return frame
        }
    }
}
