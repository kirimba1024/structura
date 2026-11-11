import DataUI
import Document
import Editing
import Maps
import MapsCore
import Meshing
import PixelUI
import SwiftUI
import Voxel

extension DocumentSession {
    var sceneRightPanelWidth: CGFloat { sidePanelsShown ? Appearance.panelWidth : 0 }
}

struct WorkspaceOverlays: View {
    static let compassSize: CGFloat = 112
    @Bindable var session: DocumentSession
    @Bindable var editing: EditingSession

    var body: some View {
        ZStack {
            ViewportHost(session: session)
            WorkspaceSceneControls(session: session, editing: editing)
        }
        .onChange(of: WorkspaceSelectionOverlay.hasSelection(in: session, editing: editing), initial: true) { _, _ in updateProjectionVisibility() }
        .onChange(of: session.sidePanelsShown) { _, _ in updateProjectionVisibility() }
        .onChange(of: session.paintCatalogShown) { _, _ in updateProjectionVisibility() }
        .onChange(of: session.selectionInspectorPage) { _, _ in updateProjectionVisibility() }
    }

    private func updateProjectionVisibility() {
        editing.projections.shown =
            session.sidePanelsShown && WorkspaceSelectionOverlay.hasSelection(in: session, editing: editing)
            && (!session.paintCatalogShown || session.selectionInspectorPage != .model)
    }
}

struct WorkspaceSceneControls: View {
    @Bindable var session: DocumentSession
    @Bindable var editing: EditingSession
    @State private var toolbarHeight: CGFloat = 36

    var body: some View {
        GeometryReader { geometry in
            let compassSize = WorkspaceOverlays.compassSize
            let hasSelection = WorkspaceSelectionOverlay.hasSelection(in: session, editing: editing)
            let selectionShown =
                hasSelection && !session.paintCatalogShown && session.sidePanelsShown && session.showsScene && !session.maps.shown && !session.atlasShown
            let layout = WorkspaceSelectionLayout(size: geometry.size, rightInset: session.sceneRightPanelWidth, selectionShown: selectionShown)
            let selectionArea = selectionShown ? layout.model : nil
            ZStack {
                if session.lookMode, !session.isLocalWorkspace { Crosshair().allowsHitTesting(false) }
                SceneTargetLabels(session: session, editing: editing)
                JigsawConnectorOverlay(session: session, editing: editing)
                HStack(alignment: .top, spacing: 0) {
                    Spacer(minLength: 0)
                    if session.editsJigsawPart, session.application.jigsaw.shown {
                        JigsawGraphPanel(session: session).frame(width: Appearance.panelWidth, height: geometry.size.height)
                    } else {
                        WorkspaceMaps(session: session, height: geometry.size.height)
                    }
                }.opacity(session.sidePanelsShown ? 1 : 0)
                    .hoverHintsEnabled(session.sidePanelsShown && !session.maps.shown && !session.atlasShown)
                    .allowsHitTesting(session.sidePanelsShown).accessibilityHidden(!session.sidePanelsShown)
                VStack(alignment: .center, spacing: 4) {
                    WorkspaceCompass(session: session).frame(width: compassSize, height: compassSize)
                        .overlay(alignment: .trailing) {
                            TerrainLoadingColumn(session: session)
                                .offset(x: ((WorkspaceSelectionLayout.hudWidth - compassSize) / 2 + 8 + TerrainLoadingColumn.width) / 2)
                        }
                    CameraCoordinates(session: session).frame(width: WorkspaceSelectionLayout.hudWidth)
                    TargetMiniInspector(session: session, inspection: session.inspection, preview: session.inspection.preview)
                        .workspaceToolFrame("overlay.target")
                }
                .frame(width: WorkspaceSelectionLayout.hudWidth)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .padding(.trailing, session.sceneRightPanelWidth + 8).padding(.top, 8)
                if selectionShown {
                    WorkspaceSelectionOverlay(session: session, editing: editing, projections: editing.projections, modelSize: layout.model.size)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .offset(x: layout.model.minX, y: layout.model.minY)
                }
                WorkspaceToolbar(session: session, editing: editing)
                    .frame(width: layout.toolbarWidth, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self) {
                        $0.size.height
                    } action: {
                        toolbarHeight = $0
                    }
                    .workspaceToolFrame("overlay.toolbar")
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(.leading, session.scenePanelWidth + 8).padding(.top, 8)
                if session.sidePanelsShown {
                    WorkspaceToolDock(session: session, editing: editing, top: toolbarHeight + 16, selectionOverlay: hasSelection, selectionArea: selectionArea)
                        .hoverHintsEnabled(!session.maps.shown && !session.atlasShown)
                }
                if let message = session.framingMessage {
                    Text(message).font(Appearance.note).padding(6).background(Appearance.paper)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        .padding(.leading, session.scenePanelWidth + 8).padding(.trailing, session.sceneRightPanelWidth + 8).padding(.bottom, 44)
                        .allowsHitTesting(false)
                }
            }.clipped().workspaceToolLayout(in: session)

        }
    }

}

struct SceneModeControls: View {
    @Bindable var session: DocumentSession
    var body: some View { PixelActionGroup { controls } }
    @ViewBuilder var controls: some View {
        Group {
            IconActionButton(
                "sidebar.left", title: session.sidePanelsShown ? "Hide side panels · ⌘\\" : "Show side panels · ⌘\\",
                detail: session.isLocalWorkspace
                    ? "Use the full room width, or restore the local inspector. The camera and pending input stay in place."
                    : "Use the full scene width, or restore the inspector and maps. The camera and pending input stay in place.",
                selected: !session.sidePanelsShown
            ) { session.toggleSidePanels() }.frame(width: 28)
        }
    }
}

struct MapCrossSection: View {
    static let imageHeight = Appearance.mapWidth / 2
    static var height: CGFloat { imageHeight }
    @Bindable var session: DocumentSession
    @ObservedObject var plane: MapPlaneSession
    var imageHeight: CGFloat = Self.imageHeight
    @State private var controlFrames: [String: CGRect] = [:]

    private var coordinateSpace: String { "cross-section.\(plane.projection)" }

    private func control<Content: View>(_ id: String, @ViewBuilder content: () -> Content) -> some View {
        let space = coordinateSpace
        return content().onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named(space)) }) { rect in
            if controlFrames[id] != rect { controlFrames[id] = rect }
        }
    }

    var body: some View {
        MapCanvas(
            session: session, frame: plane.frame, image: plane.image, projection: plane.projection,
            labelExclusions: controlFrames.keys.sorted().compactMap { controlFrames[$0] },
            navigationControls: { region in AnyView(controls(region: region)) }
        )
        .frame(height: imageHeight)
        .frame(width: Appearance.mapWidth).coordinateSpace(name: coordinateSpace)
    }

    private func controls(region: MapViewRegion) -> some View {
        HStack(spacing: 4) {
            let direction = plane.projection
            let current = Int(floor(session.camera.position[direction.depthAxis]))
            let coordinate = plane.frame?.geometry?.plane ?? current
            control("coordinate") {
                Text("\(direction == .north ? "XY · Z" : "ZY · X") \(coordinate)")
                    .font(.system(size: 13, weight: .bold, design: .monospaced)).foregroundStyle(.white).modifier(SceneOutline())
                    .lineLimit(1).fixedSize().padding(.horizontal, 4).frame(height: Appearance.controlHeight)
            }
            Spacer(minLength: 0)
            control("projection") {
                Button {
                    session.maps.projectCrossSection(direction, enabled: !plane.projects, region: region)
                } label: {
                    Text(plane.projects ? "P" : "S").frame(width: 20, height: 20)
                }.buttonStyle(PixelButtonStyle(horizontalPadding: 4)).frame(width: Appearance.controlHeight, height: Appearance.controlHeight)
                    .hoverHint(
                        plane.projects
                            ? "Projection · P\nShow the first surface toward \(direction == .north ? "+Z" : "−X"). Click for a one-block slice."
                            : "Slice · S\nShow one block of depth at this coordinate. Click for a surface projection."
                    )
                    .accessibilityLabel(plane.projects ? "Projection" : "Slice")
            }
            control("center") { MapCenterButton(maps: session.maps, projection: direction) }
            control("zoom-out") {
                IconActionButton(
                    "minus.magnifyingglass", title: "Zoom map out",
                    detail: "Show a wider area in this cross-section. Camera and document contents stay unchanged.",
                    disabledReason: session.maps.canZoomCrossSection(direction, factor: 0.5) ? nil : "The whole cross-section is already in view."
                ) { session.maps.zoomCrossSection(direction, factor: 0.5, region: region) }
            }
            control("zoom-in") {
                IconActionButton(
                    "plus.magnifyingglass", title: "Zoom map in",
                    detail: "Show more detail in this cross-section. Camera and document contents stay unchanged.",
                    disabledReason: session.maps.canZoomCrossSection(direction, factor: 2) ? nil : "This is the closest zoom."
                ) { session.maps.zoomCrossSection(direction, factor: 2, region: region) }
            }
        }.font(Appearance.note).padding(4)
    }
}
