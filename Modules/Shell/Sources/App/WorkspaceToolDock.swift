import DataUI
import Editing
import PixelUI
import SwiftUI

private struct WorkspaceToolRailKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var workspaceToolRailActive: Bool {
        get { self[WorkspaceToolRailKey.self] }
        set { self[WorkspaceToolRailKey.self] = newValue }
    }
}

struct WorkspaceInlineToolModes<Content: View>: View {
    @Environment(\.workspaceToolRailActive) private var toolRailActive
    @ViewBuilder var content: () -> Content
    var body: some View {
        if !toolRailActive { content() }
    }
}

private struct WorkspaceToolHitShape: Shape {
    var rectangles: [CGRect]
    func path(in rect: CGRect) -> Path {
        Path { path in
            for rectangle in rectangles { path.addRect(rectangle.intersection(rect)) }
        }
    }
}

extension View {
    @MainActor func workspaceToolLayout(in session: DocumentSession) -> some View {
        coordinateSpace(name: WorkspaceToolFramesKey.coordinateSpace)
            .onWorkspaceToolFramesChange { frames in
                let overlays = WorkspaceToolDock.visibleFrames(frames).filter { $0.key.hasPrefix("overlay.") && !$0.value.isEmpty }
                if session.sceneOverlayFrames != overlays { session.sceneOverlayFrames = overlays }
            }
            .onDisappear { session.sceneOverlayFrames = [:] }
    }
}

struct WorkspaceCancelAction: View {
    @Bindable var session: DocumentSession
    @Bindable var editing: EditingSession

    var body: some View {
        IconActionButton(
            "xmark", title: "Clear selection or close tool · Esc",
            detail: "Cancel the preview first, then close the active tool or clear the selected object. Accepted edits stay in the document.",
            enabled: !editing.busy
        ) {
            if editing.preview != nil || session.entityTransform.hasPlayerPreview {
                EditorCommand.cancel.perform(in: session)
            } else if session.selectedPointerTool != .select {
                if session.isIsolatedWorkspace { session.chooseIsolateTool(.select) } else { session.choosePointerTool(.select) }
            } else {
                session.clearSelection()
            }
        }.accessibilityLabel("Clear selection or close tool")
    }
}

extension DocumentSession {
    var activeToolControlsContext: String {
        if let context = dataEditor { return "data.\(context.id)" }
        if workshop.isJigsawRoom, !editsJigsawPart { return "Jigsaw Project" }
        if let section = toolWorkspace { return section.rawValue }
        return editing?.usesTerrainBrush == true && selectedPointerTool == .paint ? "Terrain" : selectedPointerTool?.rawValue ?? "Select"
    }

    fileprivate func prepareToolControls(context: String, initiallyShown: Bool) {
        guard toolControlsContext != context else { return }
        toolControlsContext = context
        toolControlsShown = initiallyShown
    }

    func toggleToolControls() { toolControlsShown.toggle() }

    func closeToolControls() {
        if dataEditor != nil { closeDataEditor() } else if toolWorkspace != nil { closeTools() } else { toolControlsShown = false }
    }
}

struct WorkspaceSceneNavigation: View {
    let session: DocumentSession
    var showsFrame = true
    var body: some View {
        Group {
            if showsFrame {
                IconActionButton("camera.viewfinder", title: "Frame selection · F", detail: "Fit the selected object in the scene.") {
                    session.frameSelection()
                }.workspaceToolFrame("control.frame")
            }
            IconActionButton("minus.magnifyingglass", title: "Zoom out", detail: "Move the camera farther from the structure.") {
                session.zoomStructure(factor: 1.25)
            }
            .accessibilityLabel("Zoom out").workspaceToolFrame("control.zoom-out")
            IconActionButton("plus.magnifyingglass", title: "Zoom in", detail: "Move the camera closer to the structure.") {
                session.zoomStructure(factor: 0.8)
            }
            .accessibilityLabel("Zoom in").workspaceToolFrame("control.zoom-in")
        }
    }
}

struct WorkspaceToolDock: View {
    static let railWidth: CGFloat = 36
    static let gap: CGFloat = 4
    nonisolated static func visibleFrames(_ frames: [String: CGRect]) -> [String: CGRect] {
        let clips = frames.filter { $0.key.hasPrefix("layout.context") }
        return frames.reduce(into: [:]) { result, item in
            var rect = item.value
            for (name, clip) in clips where item.key.hasPrefix("overlay." + String(name.dropFirst("layout.".count)) + ".") {
                rect = rect.intersection(clip)
            }
            if !rect.isNull, !rect.isEmpty { result[item.key] = rect }
        }
    }

    @Bindable var session: DocumentSession
    @Bindable var editing: EditingSession
    var top: CGFloat = 52
    var externalModel = false
    var selectionOverlay = false
    var selectionArea: CGRect? = nil
    @State private var frames: [String: CGRect] = [:]

    private var hasSelection: Bool { editing.selection != nil || editing.virtualStructure != nil || session.scenePlayer.selected != nil }
    private var jigsaw: Bool { session.workshop.isJigsawRoom && !session.editsJigsawPart }
    private var sceneTool: Bool { session.toolWorkspace == nil && session.dataEditor == nil && !jigsaw && !session.isFlying }
    private var secondaryShown: Bool {
        sceneTool
            && (session.selectedPointerTool != .select || hasSelection || editing.clipboard != nil || editing.structure != nil || editing.preview != nil
                || session.entityTransform.hasPlayerPreview)
    }
    private var secondaryWidth: CGFloat { session.selectedPointerTool == .select && hasSelection ? 68 : Self.railWidth }
    private var key: String { session.activeToolControlsContext }
    private var anchor: String {
        if session.dataEditor != nil { return "Select" }
        if let section = session.toolWorkspace {
            return section.rawValue
        }
        return key
    }
    private var title: String {
        if session.dataEditor != nil { return "Data" }
        return key == "Select" ? "Selection" : key
    }
    private var hitFrames: [CGRect] {
        Self.visibleFrames(frames).filter { $0.key.hasPrefix("anchor.") || $0.key.hasPrefix("control.") || $0.key.hasPrefix("overlay.context") }.map(\.value)
    }

    var body: some View {
        GeometryReader { geometry in
            let available = max(80, geometry.size.height - top - 8)
            let anchorY = jigsaw || session.toolWorkspace == .history ? top : (frames["anchor." + anchor]?.minY ?? top)
            let contextX = 8 + Self.railWidth + Self.gap + (secondaryShown ? secondaryWidth + Self.gap : 0)
            let obstruction = selectionArea.flatMap {
                $0.intersects(CGRect(x: contextX, y: 0, width: Appearance.panelWidth, height: geometry.size.height)) ? $0 : nil
            }
            let panelY = max(anchorY, obstruction.map { $0.maxY + Self.gap } ?? anchorY)
            let panelHeight = min(440, sceneTool && session.selectedPointerTool == .select ? max(80, geometry.size.height - panelY - 8) : available)
            ZStack(alignment: .topLeading) {
                ContentSizedScrollView(maximumHeight: available) { rail }
                    .scrollIndicators(.hidden).frame(width: Self.railWidth)
                    .workspaceToolFrame("overlay.tools").offset(x: 8, y: top)
                if secondaryShown {
                    secondary.frame(width: secondaryWidth).fixedSize(horizontal: false, vertical: true)
                        .workspaceToolFrame("overlay.actions")
                        .offset(
                            x: 8 + Self.railWidth + Self.gap,
                            y: fitted(anchorY, height: frames["overlay.actions"]?.height ?? 296, available: geometry.size.height))
                }
                if session.toolControlsShown && !session.isFlying {
                    panel(height: panelHeight)
                        .frame(width: Appearance.panelWidth).fixedSize(horizontal: false, vertical: true)
                        .background(sceneTool ? Color.clear : Appearance.paper).border(sceneTool ? Color.clear : Appearance.muted)
                        .workspaceToolFrame(sceneTool ? "layout.context" : "overlay.context")
                        .offset(
                            x: contextX,
                            y: fitted(
                                panelY, height: min(panelHeight, frames[sceneTool ? "layout.context" : "overlay.context"]?.height ?? panelHeight),
                                available: geometry.size.height))
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .contentShape(WorkspaceToolHitShape(rectangles: hitFrames))
        .environment(\.pixelOverlayControls, true).environment(\.workspaceToolRailActive, true)
        .onWorkspaceToolFramesChange { if frames != $0 { frames = $0 } }
        .onChange(of: key, initial: true) { _, value in
            session.prepareToolControls(
                context: value, initiallyShown: session.toolWorkspace != nil || session.dataEditor != nil || jigsaw || session.selectedPointerTool != .select)
        }
    }

    private func fitted(_ requested: CGFloat, height: CGFloat, available: CGFloat) -> CGFloat {
        max(top, min(requested, available - height - 8))
    }

    private var rail: some View {
        VStack(spacing: Self.gap) {
            IconActionButton(
                "airplane", title: "Fly · Tab",
                detail:
                    "Explore the scene with the mouse and WASD; E and Q move up and down. Tab returns to editing. Selection, camera and pending edits stay with their tool.",
                selected: session.isFlying, disabledReason: session.flyUnavailable
            ) {
                session.chooseFly()
            }.accessibilityLabel("Fly").accessibilityAddTraits(session.isFlying ? .isSelected : [])
                .workspaceToolFrame("anchor.Fly")
            PointerTools(editing: editing, session: session, columns: 1, activated: session.toggleToolControls).buttons
                .environment(\.workspaceToolRailActive, false)
            PixelActionGroup(columns: 1) {
                IconActionButton(
                    "clock.arrow.circlepath", title: "History", detail: "Review the document's accepted actions and Undo or Redo.",
                    enabled: session.canNavigateWorkspace, selected: session.toolWorkspace == .history
                ) {
                    session.openTools(.history)
                    session.toolControlsShown = true
                }.workspaceToolFrame("anchor.History")
                IconActionButton(
                    "folder", title: "Files", detail: "Inspect the document's files and available exports.",
                    enabled: session.canNavigateWorkspace, selected: session.toolWorkspace == .files
                ) {
                    session.openTools(.files)
                    session.toolControlsShown = true
                }.workspaceToolFrame("anchor.Files")
                if jigsaw {
                    IconActionButton(
                        "puzzlepiece.extension", title: "Jigsaw project", detail: "Show the current project's parts and generation settings.",
                        selected: session.toolControlsShown
                    ) {
                        session.toggleToolControls()
                    }.workspaceToolFrame("anchor.Jigsaw Project")
                }
            }
        }.buttonStyle(PixelButtonStyle(expands: true))
    }

    private var secondary: some View {
        VStack(spacing: Self.gap) {
            PixelActionGroup(columns: secondaryWidth > Self.railWidth ? 2 : 1) {
                ApplyModeToggle(editing: editing, session: session, includesApply: false)
                    .workspaceToolFrame("control.apply-mode")
                ApplyModeToggle(editing: editing, session: session).apply
                    .workspaceToolFrame("control.apply")
                WorkspaceCancelAction(session: session, editing: editing)
                    .workspaceToolFrame("control.cancel")
                IconActionButton(
                    "slider.horizontal.3", title: title + " options",
                    detail: "Show or hide the compact controls for this tool. The active tool and its pending input stay in place.",
                    selected: session.toolControlsShown
                ) {
                    session.toggleToolControls()
                }.workspaceToolFrame("control.options")
            }
            if session.selectedPointerTool == .select, hasSelection {
                SelectionActions(editing: editing, session: session, columns: 2)
            } else if session.selectedPointerTool == .select, editing.clipboard != nil {
                PixelActionGroup(columns: 1) {
                    IconActionButton("doc.on.clipboard", title: "Paste · ⌘V", detail: "Place a reusable copy of the clipboard contents in the scene.") {
                        session.pasteClipboard()
                    }.workspaceToolFrame("control.paste")
                }
            }
            if session.canOrbitScene, !externalModel {
                PixelActionGroup(columns: secondaryWidth > Self.railWidth ? 2 : 1) {
                    WorkspaceSceneNavigation(session: session, showsFrame: session.selectedPointerTool != .select || !hasSelection)
                }
            }
        }
    }

    @ViewBuilder private func panel(height: CGFloat) -> some View {
        if sceneTool {
            panelContents(height: height).environment(\.pixelOverlayControls, true).environment(\.workspaceToolFrameScope, "overlay.context.")
        } else {
            VStack(spacing: 0) {
                HStack(spacing: 4) {
                    Text(title).font(Appearance.note).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                    if session.toolWorkspace == .history {
                        HistoryActionCount(count: editing.statusModel.history.entries.count)
                    }
                    IconActionButton(
                        "xmark", title: "Close " + title.lowercased() + " controls",
                        detail: "Return space to the scene. Accepted changes and pending input stay with their document."
                    ) {
                        session.closeToolControls()
                    }
                }.padding(.horizontal, 8).frame(height: 36)
                panelContents(height: max(44, height - 36))
            }.environment(\.pixelOverlayControls, false)
        }
    }

    @ViewBuilder private func panelContents(height: CGFloat) -> some View {
        if let context = session.dataEditor {
            DataWorkspace(session: session, editing: editing, players: session.players, context: context).id(context.id).frame(height: height)
        } else if jigsaw {
            JigsawPanel(session: session).frame(height: height)
        } else if let section = session.toolWorkspace {
            ToolWorkspace(session: session, editing: editing, section: section, maximumHeight: height).frame(maxHeight: height)
        } else if session.selectedPointerTool == .erase {
            ContentSizedScrollView(maximumHeight: height) { PointerTools(editing: editing, session: session).padding(8) }
        } else if session.selectedPointerTool == .paint, editing.usesTerrainBrush {
            ContentSizedScrollView(maximumHeight: height) { TerrainBrushPanel(editing: editing).padding(8) }
        } else {
            VStack(spacing: 0) {
                if session.isIsolatedWorkspace { IsolateRoomActions(session: session).padding(8) }
                WorkspaceInspector(
                    session: session, editing: editing, height: max(44, height - (session.isIsolatedWorkspace ? 52 : 0)), showsDocumentContext: false,
                    externalModel: externalModel || selectionOverlay, selectionOverlay: selectionOverlay)
            }.frame(maxHeight: height)
        }
    }
}
