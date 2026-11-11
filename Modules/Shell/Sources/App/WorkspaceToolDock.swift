import DataUI
import Document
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
    var activeToolControlsContext: String {
        if replacementShown { return "Replace" }
        if copyOptionsShown { return "Copy options" }
        if let context = dataEditor { return "data.\(context.id)" }
        if commandContext == .jigsaw { return "Jigsaw" }
        if let section = toolWorkspace { return section.rawValue }
        return editing?.usesTerrainBrush == true && selectedPointerTool == .paint ? "Terrain" : selectedPointerTool?.rawValue ?? "Select"
    }

    fileprivate func prepareToolControls(context: String) {
        guard toolControlsContext != context else { return }
        toolControlsContext = context
        toolControlsShown = true
    }

    func toggleToolControls() { toolControlsShown.toggle() }

    func closeToolControls() {
        if replacementShown {
            replacementShown = false
        } else if copyOptionsShown {
            copyOptionsShown = false
        } else if dataEditor != nil {
            closeDataEditor()
        } else if toolWorkspace != nil {
            closeTools()
        } else {
            toolControlsShown = false
        }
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

    private var jigsaw: Bool { session.commandContext == .jigsaw }
    private var sceneTool: Bool {
        !session.replacementShown && !session.copyOptionsShown && session.toolWorkspace == nil && session.dataEditor == nil && !jigsaw && !session.isFlying
    }
    private var compactTool: Bool { sceneTool && (session.selectedPointerTool == .erase || editing.usesTerrainBrush) }
    private var key: String { session.activeToolControlsContext }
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
            let contextX = 8 + Self.railWidth + Self.gap
            let panelY = top
            let panelAvailable = max(80, geometry.size.height - panelY - 8)
            let fillsHeight = session.toolWorkspace == .history || session.dataEditor?.tab.fitsContent == false
            let panelHeight = fillsHeight ? panelAvailable : min(440, sceneTool && session.selectedPointerTool == .select ? panelAvailable : available)
            ZStack(alignment: .topLeading) {
                ContentSizedScrollView(maximumHeight: available) { rail }
                    .scrollIndicators(.hidden).frame(width: Self.railWidth)
                    .workspaceToolFrame("overlay.tools").offset(x: 8, y: top)
                if session.toolControlsShown && !session.isFlying && !(sceneTool && session.selectedPointerTool == .select) {
                    panel(height: panelHeight)
                        .frame(width: compactTool ? nil : Appearance.panelWidth).fixedSize(horizontal: compactTool, vertical: true)
                        .background(Appearance.paper).border(Appearance.muted).contentShape(Rectangle())
                        .workspaceToolFrame("overlay.context")
                        .workspaceToolFrame(sceneTool ? "layout.context" : nil)
                        .offset(
                            x: contextX,
                            y: panelY)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .contentShape(WorkspaceToolHitShape(rectangles: hitFrames))
        .environment(\.pixelOverlayControls, true).environment(\.workspaceToolRailActive, true)
        .onWorkspaceToolFramesChange { if frames != $0 { frames = $0 } }
        .onChange(of: key, initial: true) { _, value in session.prepareToolControls(context: value) }
    }

    private var rail: some View {
        VStack(spacing: Self.gap * 2) {
            IconActionButton(
                "airplane", title: "Fly · Tab",
                detail:
                    "Explore the scene with the mouse and WASD; E and Q move up and down. Tab returns to editing. Selection, camera and pending edits stay with their tool.",
                selected: session.isFlying, disabledReason: session.flyUnavailable
            ) {
                session.chooseFly()
            }.accessibilityLabel("Fly").accessibilityAddTraits(session.isFlying ? .isSelected : [])
                .workspaceToolFrame("anchor.Fly")
            PointerTools(editing: editing, session: session, columns: 1, activated: { session.toolControlsShown = true }, includesNavigation: false).buttons
                .environment(\.workspaceToolRailActive, false)
            VStack(spacing: Self.gap) {
                PointerTools(editing: editing, session: session, columns: 1, activated: { session.toolControlsShown = true }).navigationButtons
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
                            "puzzlepiece.extension", title: "Jigsaw project", detail: "Inspect this pack and configure its local generator.",
                            selected: session.toolControlsShown
                        ) {
                            session.toolControlsShown = true
                        }.workspaceToolFrame("anchor.Jigsaw")
                    }
                }
            }
        }.buttonStyle(PixelButtonStyle(expands: true))
    }

    @ViewBuilder private var sceneCommands: some View {
        if session.canOrbitScene, !externalModel {
            HStack(spacing: Appearance.grid) {
                if session.paintCatalogShown, session.paletteTab == .blocks, !editing.isStamping, editing.preview?.isPlacement != true {
                    if editing.materialModel.mixture.isEmpty {
                        let identifier = editing.materialModel.blockIdentifier
                        ResourceIcon(identifier, kind: "block", materials: editing.exportMaterials, side: Appearance.controlHeight)
                        Text(ObjectNames.display(identifier.components(separatedBy: "[")[0])).font(Appearance.note).lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading).hoverHint("Paint material\n" + identifier)
                    } else {
                        ActionIcon("square.grid.3x3.fill").frame(width: Appearance.controlHeight, height: Appearance.controlHeight)
                        Text("Material mixture").font(Appearance.note).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                            .hoverHint("Paint material mixture\n" + editing.materialModel.mixture)
                    }
                }
                if session.paintCatalogShown, session.paletteTab == .blocks, !editing.isStamping, editing.preview?.isPlacement != true,
                    !editing.materialModel.filterExpression.isEmpty
                {
                    IconActionButton(
                        "line.3.horizontal.decrease", title: "Clear Paint conditions",
                        detail: "Current condition: " + editing.materialModel.filterExpression + "\nClick to allow every destination block.", selected: true,
                        disabledReason: editing.busy || editing.preview != nil || editing.brushModel.strokeActive ? "Finish the current edit first" : nil
                    ) { editing.materialModel.filterExpression = "" }
                }
                PixelActionLayout { WorkspaceSceneNavigation(session: session) }.fixedSize()
            }
            .frame(maxWidth: .infinity).padding(.horizontal, Appearance.panelPadding).padding(.top, Appearance.panelPadding)
            .workspaceToolFrame("overlay.context.commands")
        }
    }

    private var closeButton: some View {
        IconActionButton(
            "xmark", title: "Close " + title.lowercased() + " controls",
            detail: "Return space to the scene. Accepted changes and pending input stay with their document."
        ) {
            session.closeToolControls()
        }
    }

    @ViewBuilder private func panel(height: CGFloat) -> some View {
        if sceneTool {
            VStack(alignment: .leading, spacing: 0) {
                sceneCommands
                panelContents(height: max(44, height - (frames["overlay.context.commands"]?.height ?? 0)))
            }.environment(\.pixelOverlayControls, true).environment(\.workspaceToolFrameScope, "overlay.context.")
        } else {
            VStack(spacing: 0) {
                HStack(spacing: 4) {
                    Text(title).font(Appearance.note).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                    if session.toolWorkspace == .history {
                        HistoryActionCount(count: editing.statusModel.history.entries.count)
                    }
                    closeButton
                }.padding(Appearance.panelPadding)
                panelContents(height: max(44, height - 44))
            }.environment(\.pixelOverlayControls, false).environment(\.workspaceToolRailActive, true)
        }
    }

    @ViewBuilder private func panelContents(height: CGFloat) -> some View {
        if session.replacementShown {
            ReplaceSelectionPanel(session: session, editing: editing, maximumHeight: height)
        } else if session.copyOptionsShown {
            CopyPlacementOptionsPanel(session: session, editing: editing, maximumHeight: height)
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
        } else if session.selectedPointerTool == .paint, editing.usesTerrainBrush {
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
