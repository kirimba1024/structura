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

extension DocumentSession {
    var usesPointerToolControls: Bool {
        !replacementShown && !pasteOptionsShown && toolWorkspace == nil && dataEditor == nil && commandContext != .jigsaw
    }

    var hidesToolControlsInFly: Bool {
        isFlying && usesPointerToolControls && editing?.preview?.isPlacement != true
    }

    var showsToolControls: Bool {
        sidePanelsShown && toolControlsShown && !hidesToolControlsInFly && (!usesPointerToolControls || selectedPointerTool != .select)
    }

    var activeToolControlsContext: String {
        if toolWorkspace == .history { return ToolSection.history.rawValue }
        if replacementShown { return "Replace" }
        if pasteOptionsShown { return "Paste options" }
        if let context = dataEditor { return "data.\(context.id)" }
        if commandContext == .jigsaw { return "Jigsaw" }
        if let section = toolWorkspace { return section.rawValue }
        return selectedPointerTool?.rawValue ?? "Select"
    }

    fileprivate func prepareToolControls(context: String) {
        guard toolControlsContext != context else { return }
        toolControlsContext = context
        toolControlsShown = true
    }

    func toggleToolControls() {
        let show = !sidePanelsShown || !toolControlsShown
        if show { revealSidePanels() }
        setToolControlsShown(show)
    }

    func setToolControlsShown(_ show: Bool) {
        toolControlsContext = activeToolControlsContext
        toolControlsShown = show
    }

    func closeToolControls() {
        if toolWorkspace == .history {
            closeTools()
        } else if replacementShown {
            replacementShown = false
        } else if pasteOptionsShown {
            pasteOptionsShown = false
        } else if dataEditor != nil {
            closeDataEditor()
        } else if toolWorkspace != nil {
            closeTools()
        } else {
            setToolControlsShown(false)
        }
    }
}

struct WorkspaceSceneNavigation: View {
    let session: DocumentSession
    var showsFrame = true
    var body: some View {
        Group {
            if showsFrame {
                IconActionButton(CommandIcon.frameSelection.symbol, title: "Frame selection · F", detail: "Fit the selected object in the scene.") {
                    session.frameSelection()
                }.workspaceToolFrame("control.frame")
            }
            IconActionButton(CommandIcon.zoomOut.symbol, title: "Zoom out", detail: "Move the camera farther from the structure.") {
                session.zoomStructure(factor: 1.25)
            }
            .accessibilityLabel("Zoom out").workspaceToolFrame("control.zoom-out")
            IconActionButton(CommandIcon.zoomIn.symbol, title: "Zoom in", detail: "Move the camera closer to the structure.") {
                session.zoomStructure(factor: 0.8)
            }
            .accessibilityLabel("Zoom in").workspaceToolFrame("control.zoom-in")
        }
    }
}

struct WorkspaceToolDock: View {
    static func panelX(anchorX: CGFloat, width: CGFloat, availableWidth: CGFloat) -> CGFloat {
        min(max(8, anchorX), max(8, availableWidth - width - 8))
    }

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
    var externalModel = false
    var selectionOverlay = false
    @State private var frames: [String: CGRect] = [:]
    @State private var dataPanelOrigin: CGPoint?
    @State private var diagnosticsPanelOrigin: CGPoint?
    @State private var projectionPanelOrigin: CGPoint?

    private let top: CGFloat = 8
    private var jigsaw: Bool { session.commandContext == .jigsaw }
    private var showsReplacement: Bool { session.replacementShown && session.toolWorkspace != .history }
    private var sceneTool: Bool { session.usesPointerToolControls }
    private var compactTool: Bool { sceneTool && (session.selectedPointerTool == .erase || editing.usesTerrainBrush) }
    private var key: String { session.activeToolControlsContext }
    private var anchor: String {
        if session.toolWorkspace == .history { return "anchor.History" }
        if showsReplacement || session.dataEditor != nil { return "anchor.Select" }
        if session.pasteOptionsShown { return "anchor.Paint" }
        switch session.toolWorkspace {
        case .changedFiles:
            return "overlay.tools"
        case .search, .wiki, .bounds:
            return "anchor." + key
        case nil:
            return "anchor." + (session.selectedPointerTool?.rawValue ?? "Select")
        default:
            return "anchor.Select"
        }
    }
    private var title: String {
        if session.dataEditor != nil { return "Data" }
        return key == "Select" ? "Selection" : key
    }
    private var hitFrames: [CGRect] {
        Self.visibleFrames(frames).filter { $0.key == "overlay.tools" || $0.key.hasPrefix("overlay.context") }.map(\.value)
    }

    private var floatingOrigin: Binding<CGPoint?>? {
        if session.dataEditor != nil { return $dataPanelOrigin }
        if session.toolWorkspace == .diagnostics { return $diagnosticsPanelOrigin }
        if session.toolWorkspace == .projections { return $projectionPanelOrigin }
        return nil
    }

    var body: some View {
        GeometryReader { geometry in
            let native = session.nativeToolAnchors
            let anchorX = if let native { native[anchor] ?? native["toolbar"] } else { frames[anchor]?.minX }
            let panelWidth = min(Appearance.panelWidth, max(1, geometry.size.width - 16))
            let panelY = native == nil ? (frames["overlay.tools"]?.maxY ?? top + Appearance.controlHeight + 8) + 4 : top
            let panelAvailable = max(80, geometry.size.height - panelY - 8)
            let panelHeight = sceneTool && session.paintCatalogShown ? panelAvailable : min(440, panelAvailable)
            ZStack(alignment: .topLeading) {
                if native == nil { fallbackToolbar.offset(x: 8, y: top) }
                if session.showsToolControls {
                    if let floatingOrigin {
                        WorkspaceFloatingPanel(
                            title: title, frameName: "overlay.context", viewport: geometry.size, preferredWidth: panelWidth,
                            maximumHeight: session.dataEditor?.tab.fitsContent == false ? nil : 440,
                            origin: floatingOrigin
                        ) {
                            closeButton
                        } content: { size in
                            panelContents(height: size.height)
                        }.environment(\.pixelOverlayControls, false)
                    } else if let anchorX {
                        let x = Self.panelX(anchorX: anchorX, width: panelWidth, availableWidth: geometry.size.width)
                        panel(height: panelHeight)
                            .frame(width: compactTool ? nil : panelWidth).fixedSize(horizontal: compactTool, vertical: true)
                            .background(Appearance.paper).border(Appearance.muted).contentShape(Rectangle())
                            .workspaceToolFrame("overlay.context")
                            .workspaceToolFrame(sceneTool ? "layout.context" : nil)
                            .offset(x: x, y: panelY)
                    }
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .contentShape(WorkspaceToolHitShape(rectangles: hitFrames))
        .environment(\.pixelOverlayControls, true).environment(\.workspaceToolRailActive, true)
        .onWorkspaceToolFramesChange { if frames != $0 { frames = $0 } }
        .onChange(of: key, initial: true) { _, value in session.prepareToolControls(context: value) }
    }

    private var fallbackToolbar: some View {
        let toolbar = WorkspaceToolbar(session: session, editing: editing)
        return HStack(spacing: 8) {
            toolbar.control(.tools)
            toolbar.control(.sections)
        }
        .padding(4).background(Appearance.paper).border(Appearance.muted)
        .environment(\.pixelOverlayControls, false).workspaceToolFrame("overlay.tools")
    }

    private var closeButton: some View {
        IconActionButton(
            CommandIcon.cancel.symbol, title: "Close " + title.lowercased() + " controls",
            detail: key == "Paste options" ? "Discard unapplied options." : "Return space to the scene."
        ) {
            session.closeToolControls()
        }
    }

    @ViewBuilder private func panel(height: CGFloat) -> some View {
        if sceneTool {
            panelContents(height: height)
                .environment(\.pixelOverlayControls, true).environment(\.workspaceToolFrameScope, "overlay.context.")
        } else {
            VStack(spacing: 0) {
                let customHeader = showsReplacement || session.toolWorkspace == .wiki
                if !customHeader {
                    HStack(spacing: 4) {
                        Text(title).font(Appearance.note).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                        if session.toolWorkspace == .history {
                            HistoryActionCount(count: editing.statusModel.history.recordedActions.count)
                        }
                        closeButton
                    }.padding(Appearance.panelPadding)
                }
                panelContents(height: customHeader ? height : max(44, height - 44))
            }.environment(\.pixelOverlayControls, false).environment(\.workspaceToolRailActive, true)
        }
    }

    @ViewBuilder private func panelContents(height: CGFloat) -> some View {
        if session.toolWorkspace == .history {
            ToolWorkspace(session: session, editing: editing, section: .history, maximumHeight: height).frame(maxHeight: height)
        } else if showsReplacement {
            ReplaceSelectionPanel(session: session, editing: editing, maximumHeight: height)
        } else if session.pasteOptionsShown {
            PasteOptionsPanel(session: session, editing: editing, maximumHeight: height)
        } else if let context = session.dataEditor {
            DataWorkspace(session: session, editing: editing, players: session.players, context: context, maximumHeight: height)
                .id(context.id).frame(maxHeight: height)
        } else if jigsaw {
            JigsawPanel(session: session, maximumHeight: height).frame(maxHeight: height)
        } else if let section = session.toolWorkspace {
            ToolWorkspace(session: session, editing: editing, section: section, maximumHeight: height).frame(maxHeight: height)
        } else if session.selectedPointerTool == .erase {
            ContentSizedScrollView(maximumHeight: height) {
                PointerTools(editing: editing, session: session).fixedSize(horizontal: true, vertical: false).padding(8)
            }
        } else if session.selectedPointerTool == .terrain {
            ContentSizedScrollView(maximumHeight: height) {
                TerrainBrushPanel(editing: editing).fixedSize(horizontal: true, vertical: false).padding(8)
            }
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
