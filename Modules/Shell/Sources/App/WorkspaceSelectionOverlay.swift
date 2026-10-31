import Analysis
import Editing
import PixelUI
import SwiftUI

@MainActor struct WorkspaceSelectionLayout {
    let hudWidth: CGFloat
    let model: CGRect
    let toolbarWidth: CGFloat

    init(size: CGSize,rightInset: CGFloat,selectionShown: Bool) {
        let right = max(8,size.width-rightInset-8)
        hudWidth = min(240,max(112,right-8))
        let toolbarAllowance = ActionBar.width+Appearance.controlHeight*4+Appearance.grid*4
        let width = min(240,max(36,right-8-hudWidth-16-toolbarAllowance))
        model = CGRect(x: right-hudWidth-8-width,y: 8,width: width,height: min(180,max(96,width*0.85)))
        toolbarWidth = max(1,selectionShown ? model.minX-16 : right-112-16)
    }
}

struct WorkspaceSelectionOverlay: View {
    @Bindable var session: DocumentSession
    @Bindable var editing: EditingSession
    @ObservedObject var projections: ProjectionSession
    let modelSize: CGSize

    static func hasSelection(in session: DocumentSession,editing: EditingSession) -> Bool {
        editing.selectionRequest != nil || editing.virtualStructure != nil || session.scenePlayer.selected != nil
    }

    static func showsTransforms(in session: DocumentSession,editing: EditingSession) -> Bool {
        editing.virtualStructure == nil && !editing.isStamping &&
            (session.selectedPointerTool == .select && (editing.selection != nil || session.scenePlayer.selected != nil) || editing.preview?.isPlacement == true)
    }

    var body: some View {
        VStack(alignment: .leading,spacing: Appearance.grid) {
            ZStack {
                if projections.model != nil {
                    SelectionModelView(session: session,projections: projections,allowsRotation: !session.isFlying,transparentBackground: true)
                }
                if projections.running { ProgressView().controlSize(.small).accessibilityLabel("Preparing selected model") }
                else if projections.failure != nil || projections.model == nil {
                    Text(projections.failure ?? projections.status).font(Appearance.note).foregroundStyle(projections.failure == nil ? Appearance.ink : Color.red)
                        .fixedSize(horizontal: false,vertical: true).padding(8).background(Appearance.paper.opacity(0.9))
                }
            }.frame(width: modelSize.width,height: modelSize.height)
                .background {
                    Rectangle().fill(LinearGradient(colors: [Color(white: 0.88).opacity(0.60),Color(white: 0.10).opacity(0.52)],
                        startPoint: .topLeading,endPoint: .bottomTrailing))
                        .mask(RadialGradient(stops: [.init(color: .white,location: 0.82),.init(color: .clear,location: 1)],
                            center: .center,startRadius: 0,endRadius: max(modelSize.width,modelSize.height)*0.7))
                }.clipped().accessibilityLabel("Selected object model")
                .workspaceToolFrame("overlay.selection.model")
                .hoverHint(projections.status)
                .overlay(alignment: .topLeading) {
                    if !session.isIsolatedWorkspace {
                        SelectionCopyToIsolateButton(editing: editing,session: session,showsTitle: modelSize.width >= 132)
                            .workspaceToolFrame("isolate-copy").padding(4)
                    }
                }
            if Self.showsTransforms(in: session,editing: editing) {
                SelectionTransformHeader(editing: editing,session: session).disabled(session.isFlying)
            }
        }.frame(width: modelSize.width,alignment: .leading)
            .environment(\.pixelOverlayControls,true).environment(\.workspaceToolFrameScope,"overlay.selection.controls.")
            .onAppear { projections.mode = .model }
    }
}
