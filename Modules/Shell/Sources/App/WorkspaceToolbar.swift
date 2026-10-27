import Editing
import Document
import DataUI
import PixelUI
import WorldModel
import SwiftUI

struct WorkspaceToolbar: View {
    @Bindable var session: DocumentSession
    @Bindable var editing: EditingSession
    @State private var selectionShown = false

    var body: some View {
        VStack(alignment: .leading,spacing: 4) {
            ToolbarFlow {
                sceneControls
                ActionBar(session: session)
                HStack(spacing: 4) {
                    IconActionButton("cube.transparent",title: "Selection and document status",detail: statusText+"\n"+inputHint) { selectionShown.toggle() }
                        .hintPopover(isPresented: $selectionShown,arrowEdge: .bottom) {
                            VStack(alignment: .leading,spacing: 8) {
                                Text(session.selectionIdentity?.help ?? "No selected object")
                                Text(statusText)
                                if let notice = editing.saveNotice,notice != statusText { Text(notice) }
                                Text(hoverHint); Text(inputHint)
                            }.font(Appearance.note).padding(12).frame(width: 304).background(Appearance.paper)
                        }
                }
                LoadingStatusBar(session: session)
                PerformanceMonitor(session: session)
                IssuesButton(log: session.issues) { session.sheet = .issues }
            }
            if let message = notice {
                Text(message).modifier(SceneReadoutAppearance()).lineLimit(3)
                    .hoverHint(message).accessibilityLabel(message)
            }
        }.font(Appearance.note)
    }

    private var notice: String? { editing.statusModel.actionError ?? editing.saveNotice }

    private var sceneControls: some View {
        HStack(spacing: 4) {
            if session.isWorkshop && !session.sidePanelsShown || editing.isolation != nil {
                let title = session.returnDocumentTitle
                IconActionButton("arrow.uturn.backward",title: title,detail: session.returnDocumentDetail) { session.showWorld() }
            }
            SceneLightingControls(session: session)
            SceneModeControls(session: session)
            IconActionButton("puzzlepiece.extension", title: "Jigsaw project", detail: "Capture structure parts, edit connectors and pools, and export Minecraft world generation data.", selected: session.application.jigsaw.shown) { session.showJigsaw() }
        }
    }

    var statusText: String {
        if editing.preview != nil,let reason = EditorCommand.apply.disabledReason(in: session) { return "Cannot apply: "+reason }
        if let message = notice ?? editing.statusModel.savedMessage { return message }
        if let section = session.toolWorkspace { return section.rawValue }
        if session.dataEditor != nil { return session.selectionIdentity?.title ?? "Data" }
        if editing.preview != nil { return editing.previewDetail }
        if editing.isStamping { return editing.placementName }
        if session.selectedPointerTool == .paint {
            return session.paletteTab == .blocks ? ObjectNames.display(editing.materialModel.blockIdentifier) : session.paletteTab.rawValue
        }
        return editing.selectionSummary
    }

    private var inputHint: String {
        if session.input.prefersLook { return "Fly · WASD: move · E/Q: up/down · Tab: edit" }
        if let prompt = session.palettePrompt { return prompt+" from the palette" }
        if editing.isStamping {
            return editing.brushModel.applyImmediately ? "Click to place a copy · ⌘Z: undo" : "Click to preview a copy · Apply to place"
        }
        if let preview = editing.preview {
            if preview.isPlacement,editing.placement.followsCursor {
                return editing.brushModel.applyImmediately ? "Click to place · Esc: cancel" : "Click to fix placement · Apply to accept"
            }
            return "Preview · Apply to accept · Esc: cancel"
        }
        switch session.selectedPointerTool ?? .select {
        case .select: return "Edit · Click to select · Shift-click to extend"
        case .paint:
            let action = editing.brushAction
            return editing.brushModel.applyImmediately ? "Click or drag to \(action) · ⌘Z: undo" : "Click or drag to preview · Apply to \(action)"
        case .erase: return editing.brushModel.applyImmediately ? "Edit · Click or drag to erase · ⌘Z: undo" : "Edit · Click to preview · Apply to erase"
        }
    }

    private var hoverHint: String {
        if let prompt = session.palettePrompt { return prompt+" from the palette" }
        if session.cursorMode,session.selectedPointerTool == .paint,!editing.usesTerrainBrush,let point = session.hoverBlock {
            return "\(editing.brushModel.placeBlocks ? "Place" : "Replace with") \(ObjectNames.display(editing.materialModel.blockIdentifier)) · \(point.x), \(point.y), \(point.z)"
        }
        return session.cursorMode && !session.hoverLabel.isEmpty ? session.hoverLabel : inputHint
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
