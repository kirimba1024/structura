import DataUI
import Document
import Editing
import Maps
import MapsCore
import Meshing
import PixelUI
import SwiftUI
import Voxel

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
    @State private var selectionDetailsOrigin: CGPoint?

    var body: some View {
        GeometryReader { geometry in
            let compassSize = WorkspaceOverlays.compassSize
            let hasSelection = WorkspaceSelectionOverlay.hasSelection(in: session, editing: editing)
            let selectionAvailable =
                hasSelection && session.sidePanelsShown && session.showsScene && !session.maps.shown && !session.atlasShown && session.toolWorkspace != .bounds
            let selectionShown = selectionAvailable && !session.paintCatalogShown
            let layout = WorkspaceSelectionLayout(size: geometry.size, rightInset: 0, compactGroup: editing.selectedGroup != nil)
            ZStack {
                if session.lookMode, !session.isLocalWorkspace { Crosshair().allowsHitTesting(false) }
                SceneTargetLabels(session: session, editing: editing)
                VStack(alignment: .center, spacing: 4) {
                    WorkspaceCompass(session: session).frame(width: compassSize, height: compassSize)
                    CameraCoordinates(session: session).frame(width: WorkspaceSelectionLayout.hudWidth)
                    TargetMiniInspector(session: session, inspection: session.inspection, preview: session.inspection.preview)
                        .workspaceToolFrame("overlay.target")
                }
                .frame(width: WorkspaceSelectionLayout.hudWidth)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .padding(.trailing, 8).padding(.top, 8)
                if selectionShown {
                    WorkspaceSelectionOverlay(session: session, editing: editing, projections: editing.projections, modelSize: layout.model.size)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .offset(x: layout.model.minX, y: layout.model.minY)
                }
                WorkspaceToolDock(session: session, editing: editing, selectionOverlay: hasSelection)
                    .hoverHintsEnabled(!session.maps.shown && !session.atlasShown)
                WorkspaceSelectionActions(session: session, editing: editing)
                if selectionAvailable, session.selectionInspectorPage != .model {
                    WorkspaceSelectionDetails(
                        session: session, editing: editing, viewport: geometry.size, origin: $selectionDetailsOrigin
                    )
                    .allowsHitTesting(!session.isFlying)
                }
                let previewFeedback = editing.scenePreviewFeedback
                let framingMessage = session.framingMessage
                if previewFeedback != nil || framingMessage != nil {
                    VStack(spacing: 2) {
                        if let framingMessage { Text(framingMessage) }
                        if let previewFeedback { Text(previewFeedback) }
                    }.font(Appearance.note).lineLimit(2).padding(6).background(Appearance.paper)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        .padding(.leading, session.scenePanelWidth + 8).padding(.trailing, 8).padding(.bottom, 44)
                        .allowsHitTesting(false)
                }
            }.clipped().workspaceToolLayout(in: session)

        }
    }

}

struct SceneModeControls: View {
    @Bindable var session: DocumentSession
    var acceptsAction: () -> Bool = { true }
    var body: some View { PixelActionGroup { controls } }
    @ViewBuilder var controls: some View {
        Group {
            IconActionButton(
                CommandIcon.sidePanels.symbol, title: session.sidePanelsShown ? "Hide side panels · ⌘\\" : "Show side panels · ⌘\\",
                detail: session.isLocalWorkspace
                    ? "Use the full room width, or restore the local inspector. The camera and pending input stay in place."
                    : "Use the full scene width, or restore the inspector and maps. The camera and pending input stay in place.",
                selected: !session.sidePanelsShown
            ) { if acceptsAction() { session.toggleSidePanels() } }.frame(width: 28)
        }
    }
}

struct MapCrossSection: View {
    static let imageHeight = Appearance.mapWidth / 2
    static var height: CGFloat { imageHeight }
    @Bindable var session: DocumentSession
    @ObservedObject var plane: MapPlaneSession
    var imageHeight: CGFloat = Self.imageHeight
    var width: CGFloat = Appearance.mapWidth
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
            navigationControls: { region, frame in AnyView(controls(region: region, frame: frame)) }
        )
        .frame(height: imageHeight)
        .frame(width: width).coordinateSpace(name: coordinateSpace)
    }

    private func controls(region: MapViewRegion, frame: MapFrame?) -> some View {
        HStack(spacing: 4) {
            let direction = plane.projection
            let current = Int(floor(session.camera.position[direction.depthAxis]))
            let coordinate = frame?.geometry?.plane ?? current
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
                    Text(plane.projects ? "P" : "S").font(Appearance.font(Appearance.inlineIconSize))
                }.buttonStyle(PixelButtonStyle(expands: true, horizontalPadding: 0, bordered: false))
                    .frame(width: Appearance.controlHeight, height: Appearance.controlHeight)
                    .hoverHint(
                        plane.projects
                            ? "Projection · P\nShow the first surface toward \(direction == .north ? "+Z" : "−X"). Click for a one-block slice."
                            : "Slice · S\nShow one block of depth at this coordinate. Click for a surface projection."
                    )
                    .accessibilityLabel(plane.projects ? "Projection" : "Slice")
            }
            control("navigation") {
                MapMiniNavigationControls(maps: session.maps, projection: direction, region: region)
            }
        }.font(Appearance.note).padding(4)
    }
}
