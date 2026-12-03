import Maps
import MapsCore
import Meshing
import PixelUI
import SwiftUI

struct MapPanel: View {
    @Bindable var session: DocumentSession
    var height = Appearance.mapWidth
    var width = Appearance.mapWidth
    @State private var expandFrame = CGRect.zero

    var body: some View {
        VStack(spacing: 0) {
            MapCanvas(
                session: session, frame: session.maps.frame, image: session.maps.image, projection: .top, labelExclusions: [expandFrame],
                navigationControls: { region, _ in AnyView(controls(region: region)) }
            )
            .frame(height: height)
            .coordinateSpace(name: "minimap")
        }.frame(width: width).background(Appearance.paper)
            .overlay(alignment: .bottom) { Rectangle().fill(Appearance.muted).frame(height: 1) }
            .overlay(alignment: .bottomLeading) {
                if let message = session.maps.pointFailure {
                    Text(message).font(Appearance.note).lineLimit(3).padding(6).background(Appearance.paper)
                        .hoverHint(message).allowsHitTesting(false)
                }
            }
    }

    private func controls(region: MapViewRegion) -> some View {
        PixelActionLayout {
            IconActionButton(
                "arrow.up.left.and.arrow.down.right", title: "Expand map · M",
                detail: "Open this document's map with its view and zoom. M or Esc returns to the scene."
            ) { session.toggleMap() }
            MapMiniNavigationControls(maps: session.maps, projection: .top, region: region)
        }.padding(4)
            .onGeometryChange(for: CGRect.self) {
                $0.frame(in: .named("minimap"))
            } action: {
                expandFrame = $0
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
    }
}

struct MapWorkspace: View {
    static let navigationHelp =
        "Drag or scroll with two fingers to pan. Pinch, use the mouse wheel, or ⌘-scroll to zoom. Double-click terrain to go there in 3D. Flat maps also accept double-clicks on visible markers. M or Esc returns to 3D."
    static let atlasNavigationHelp =
        "Drag to pan. Scroll or pinch to zoom. Double-click a saved area to move there and return to 3D. Visible areas get priority and gain detail as you zoom in. M or Esc returns to 3D. Reopening Atlas keeps progress and position. Refresh checks for new saved terrain. A checkerboard marks unknown coverage."
    @Bindable var session: DocumentSession
    var usesMetal = true
    @State private var statusFrame = CGRect.zero
    @State private var legendFrame = CGRect.zero
    @State private var controlsFrame = CGRect.zero
    @State private var controlFrames: [Int: CGRect] = [:]
    @State private var documentInfo = false

    var body: some View {
        VStack(spacing: 0) {
            map
                .overlay(alignment: .bottom) { Rectangle().fill(Appearance.muted).frame(height: 1) }
                .overlay(alignment: .top) {
                    VStack(spacing: Appearance.grid) {
                        PixelActionLayout {
                            modes.onGeometryChange(for: CGRect.self) {
                                $0.frame(in: .named("map workspace"))
                            } action: {
                                controlFrames[0] = $0
                            }
                            if !session.atlasShown, session.maps.mode == .surface {
                                surfaceControls.onGeometryChange(for: CGRect.self) {
                                    $0.frame(in: .named("map workspace"))
                                } action: {
                                    controlFrames[7] = $0
                                }
                                .onDisappear { controlFrames[7] = nil }
                            }
                            navigation.onGeometryChange(for: CGRect.self) {
                                $0.frame(in: .named("map workspace"))
                            } action: {
                                controlFrames[2] = $0
                            }
                            if !session.atlasShown {
                                entityControls.onGeometryChange(for: CGRect.self) {
                                    $0.frame(in: .named("map workspace"))
                                } action: {
                                    controlFrames[1] = $0
                                }
                                .onDisappear { controlFrames[1] = nil }
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, 108)
                        if !session.atlasShown {
                            ZStack(alignment: .topLeading) {
                                if session.maps.mode == .slice || session.maps.mode == .projection {
                                    PixelActionGroup { planeControls }.fixedSize()
                                        .onGeometryChange(for: CGRect.self) {
                                            $0.frame(in: .named("map workspace"))
                                        } action: {
                                            controlFrames[3] = $0
                                        }
                                        .onDisappear { controlFrames[3] = nil }
                                        .frame(maxWidth: .infinity)
                                } else {
                                    PixelActionGroup { displayControls }.fixedSize()
                                        .onGeometryChange(for: CGRect.self) {
                                            $0.frame(in: .named("map workspace"))
                                        } action: {
                                            controlFrames[4] = $0
                                        }
                                        .onDisappear { controlFrames[4] = nil }
                                        .frame(maxWidth: .infinity)
                                }
                                if session.maps.mode != .isometric, !session.maps.entityFilter.isAll {
                                    MapEntityFilterPanel.activeFilters(in: session)
                                        .onGeometryChange(for: CGRect.self) {
                                            $0.frame(in: .named("map workspace"))
                                        } action: {
                                            controlFrames[6] = $0
                                        }
                                        .onDisappear { controlFrames[6] = nil }
                                }
                            }
                        }
                    }.frame(maxWidth: .infinity).buttonStyle(PixelButtonStyle(expands: true)).environment(\.pixelOverlayControls, true).padding(.horizontal, 8)
                        .padding(.vertical, 8)
                        .onGeometryChange(for: CGRect.self) {
                            $0.frame(in: .named("map workspace"))
                        } action: {
                            controlsFrame = $0
                        }
                }
                .overlay(alignment: .topTrailing) {
                    PixelActionGroup {
                        if !session.atlasShown {
                            PixelIconToggle(
                                CommandIcon.grid.symbol, title: "Grid", detail: "Show chunk boundaries across the map.",
                                isOn: Binding(get: { session.maps.chunkGrid }, set: { session.maps.chunkGrid = $0 }))
                        }
                        if let editing = session.editing {
                            IconActionButton(
                                "info.circle", title: "Document information",
                                detail: session.documentContextTitle + "\n" + (session.atlasShown ? Self.atlasNavigationHelp : Self.navigationHelp)
                            ) { documentInfo.toggle() }
                            .hintPopover(isPresented: $documentInfo, arrowEdge: .bottom) {
                                VStack(alignment: .leading, spacing: 0) {
                                    WorkspaceDocumentContext(session: session, editing: editing).details
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text("Map navigation").font(Appearance.body)
                                        Text(session.atlasShown ? Self.atlasNavigationHelp : Self.navigationHelp).font(Appearance.note).fixedSize(
                                            horizontal: false, vertical: true)
                                    }.padding(12).frame(width: 320, alignment: .leading)
                                }.background(Appearance.paper)
                            }
                        }
                        IconActionButton(
                            CommandIcon.cancel.symbol, title: "Close map · M / Esc", detail: "Return to the 3D editor. The map keeps its position and zoom."
                        ) {
                            session.toggleMap()
                        }
                    }.fixedSize().environment(\.pixelOverlayControls, true).padding(8)
                        .onGeometryChange(for: CGRect.self) {
                            $0.frame(in: .named("map workspace"))
                        } action: {
                            controlFrames[5] = $0
                        }
                }
        }.font(Appearance.body).frame(maxWidth: .infinity, maxHeight: .infinity).coordinateSpace(name: "map workspace")
    }

    @ViewBuilder private var planeControls: some View {
        if session.maps.mode == .slice || session.maps.mode == .projection {
            PixelPicker(
                title: "Plane",
                selection: Binding(
                    get: { session.maps.mode == .slice ? session.maps.planeSelection : session.maps.projection }, set: { session.maps.selectProjection($0) }),
                values: session.maps.planeDirections, label: { session.maps.mode == .slice ? ["X", "Y", "Z"][$0.depthAxis] : $0.viewLabel }
            )
            .frame(width: 114)
            IconActionButton(
                CommandIcon.sliceOtherSide.symbol, title: "View other side of slice",
                detail: "Show the opposite faces of the same plane. The axis, coordinate, position and zoom stay unchanged.",
                selected: session.maps.mode == .slice && session.maps.projection != session.maps.planeSelection,
                disabledReason: session.maps.mode == .slice ? nil : "Choose Slice to view the other side of a single plane"
            ) { session.maps.flipSlice() }
            HStack(spacing: Appearance.grid) {
                PixelIntegerStepper(
                    "Map plane", value: Binding(get: { session.maps.effectivePlane }, set: { session.maps.setPlane($0) }), range: session.maps.planeRange,
                    axis: session.maps.projection.depthAxis,
                    detail: "Set this projection's coordinate in whole blocks. Follow camera returns to the camera's coordinate."
                ).frame(width: 116)
                Text("blocks").font(Appearance.note)
            }.fixedSize(horizontal: true, vertical: false)
            IconActionButton(
                CommandIcon.mapFollowPlane.symbol, title: "Follow camera",
                detail: "Follow the camera coordinate. Side projections start there; Slice shows only that plane.",
                selected: session.maps.slice == nil,
                disabledReason: session.maps.slice == nil ? "The plane already follows the camera." : nil
            ) { session.maps.setPlane(nil) }
        }
    }

    private var surfaceControls: some View {
        PixelActionGroup {
            if session.maps.projection.depthAxis == 1 {
                PixelPicker(
                    title: "Map style", selection: Binding(get: { session.maps.colorStyle.coloring }, set: { session.maps.colorStyle.coloring = $0 }),
                    values: MapColoring.allCases, label: { $0.title }, icon: .materialLayers
                )
            }
            PixelIconToggle(
                CommandIcon.contours.symbol, title: "Contours", detail: "Show height contours every 8 blocks.",
                isOn: Binding(get: { session.maps.colorStyle.contours }, set: { session.maps.colorStyle.contours = $0 })
            )
            .disabled(session.maps.projection.depthAxis != 1)
        }.fixedSize()
    }

    @ViewBuilder private var displayControls: some View {
        if session.maps.mode == .isometric {
            IconActionButton(
                CommandIcon.rotateLeft.symbol, title: "Rotate map left",
                detail: "Turn the isometric map 90 degrees left. The camera and document stay unchanged."
            ) { session.maps.isometricTurn = (session.maps.isometricTurn + 3) % 4 }
            IconActionButton(
                CommandIcon.rotate.symbol, title: "Rotate map right", detail: "Turn the isometric map 90 degrees right. The camera and document stay unchanged."
            ) { session.maps.isometricTurn = (session.maps.isometricTurn + 1) % 4 }
        }
    }

    private var entityControls: some View {
        PixelActionGroup {
            MapEntityFilterPanel(session: session)
            PixelIconToggle(
                CommandIcon.entityNames.symbol, title: "Entity names",
                detail: "Show background entity names. Hovered and selected entities keep their names when this is off.",
                isOn: Binding(get: { session.maps.names }, set: { session.maps.names = $0 }))
            PixelPicker(
                title: "Entities", selection: Binding(get: { session.maps.creatures }, set: { session.maps.creatures = $0 }), values: CreatureMarkers.allCases,
                label: { $0.title })
        }.disabled(reason: session.maps.mode == .isometric ? "Choose a flat map to show entities" : nil)
    }

    private var map: some View {
        Group {
            if session.atlasShown {
                WorldAtlasWorkspace(session: session, controlsHeight: controlsFrame.height)
            } else if session.maps.mode == .isometric {
                MapIsometricCanvas(session: session, inputExclusions: Array(controlFrames.values))
            } else {
                MapCanvas(
                    session: session, frame: session.maps.contents[session.maps.projection]?.frame,
                    image: session.maps.contents[session.maps.projection]?.image, projection: session.maps.projection, usesMetal: usesMetal,
                    labelExclusions: [statusFrame, legendFrame] + controlFrames.values
                )
                .overlay(alignment: .top) {
                    if let status = session.maps.status(session.maps.projection) {
                        Text(status).lineLimit(3).frame(maxWidth: 440)
                            .hoverHint(status)
                            .font(Appearance.note).padding(8).background(Appearance.paper).allowsHitTesting(false)
                            .onGeometryChange(for: CGRect.self) {
                                $0.frame(in: .named("map workspace"))
                            } action: {
                                statusFrame = $0
                            }
                            .onDisappear { statusFrame = .zero }
                            .padding(.top, controlsFrame.height)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if session.maps.mode == .surface, session.maps.colorStyle.coloring == .height {
                        HStack(spacing: 4) {
                            let height = session.maps.mapHeightRange
                            Text("Y \(height.minimum)")
                            LinearGradient(
                                colors: (0...3).map { index in
                                    let color = MapColorStyle.heightColor(height.minimum + (height.height - 1) * index / 3, in: height)
                                    return Color(red: Double(color.x) / 255, green: Double(color.y) / 255, blue: Double(color.z) / 255)
                                }, startPoint: .leading, endPoint: .trailing
                            ).frame(width: 64, height: 8)
                            Text("\(height.maximum-1)")
                        }.font(Appearance.note).padding(8).background(Appearance.paper)
                            .onGeometryChange(for: CGRect.self) {
                                $0.frame(in: .named("map workspace"))
                            } action: {
                                legendFrame = $0
                            }
                            .padding(.top, controlsFrame.height)
                            .onDisappear { legendFrame = .zero }
                    }
                }
            }
        }
    }

    private var modes: some View {
        PixelActionGroup {
            ForEach([MapMode.surface, .slice, .projection, .isometric], id: \.self) { mode in
                IconActionButton(
                    mode == .surface
                        ? CommandIcon.map.symbol
                        : mode == .slice ? CommandIcon.slice.symbol : mode == .projection ? CommandIcon.projection.symbol : CommandIcon.isometric.symbol,
                    title: mode.title,
                    detail: mode == .surface
                        ? "Show the top surface of the terrain."
                        : mode == .slice
                            ? "Show exactly one block layer. Choose its plane and coordinate below."
                            : mode == .projection
                                ? "Show the first visible block surface from the chosen plane. Change its coordinate to cut into the terrain."
                                : "Show an angled map. Drag to pan, zoom and double-click terrain to teleport.",
                    selected: !session.atlasShown && session.maps.mode == mode
                ) { session.selectLocalMap(mode) }
            }
            WorldAtlasButton(session: session)
        }
    }

    @ViewBuilder private var navigation: some View {
        if session.atlasShown {
            WorldAtlasNavigation(session: session)
        } else {
            PixelActionGroup {
                IconActionButton(
                    CommandIcon.zoomOut.symbol, title: "Zoom map out", detail: "Show twice as much map without moving the camera.",
                    disabledReason: session.maps.canZoom(0.5) ? nil : "The whole map area is already in view."
                ) {
                    session.maps.zoom(0.5)
                }
                IconActionButton(
                    CommandIcon.zoomIn.symbol, title: "Zoom map in", detail: "Show the map at twice the scale without moving the camera.",
                    disabledReason: session.maps.canZoom(2) ? nil : "This is the closest zoom."
                ) {
                    session.maps.zoom(2)
                }
                MapCenterButton(maps: session.maps)
                IconActionButton(
                    CommandIcon.frameSelection.symbol, title: "Fit local map", detail: "Show the current 32-chunk radius.",
                    disabledReason: session.maps.contents[session.maps.projection]?.frame == nil ? "Wait for this map projection to be ready." : nil
                ) { session.maps.fitWorld() }
            }
        }
    }

}

struct WorldAtlasButton: View {
    let session: DocumentSession
    var body: some View {
        IconActionButton(
            CommandIcon.worldAtlas.symbol, title: "World atlas",
            detail: "Show all saved terrain in this dimension. Progress, position and zoom are kept when changing map views.",
            selected: session.atlasShown, disabledReason: session.atlasDisabledReason
        ) { session.openAtlas() }
    }
}

struct MapMiniNavigationControls: View {
    let maps: MapSession
    let projection: OrthographicProjection
    let region: MapViewRegion

    var body: some View {
        HStack(spacing: 4) {
            MapCenterButton(maps: maps, projection: projection)
            IconActionButton(
                CommandIcon.zoomOut.symbol, title: "Zoom map out",
                detail: "Show a wider area in this mini-map. Camera and document contents stay unchanged.",
                disabledReason: maps.canZoomCrossSection(projection, factor: 0.5) ? nil : "The whole map area is already in view."
            ) { maps.zoomCrossSection(projection, factor: 0.5, region: region) }
            IconActionButton(
                CommandIcon.zoomIn.symbol, title: "Zoom map in",
                detail: "Show more detail in this mini-map. Camera and document contents stay unchanged.",
                disabledReason: maps.canZoomCrossSection(projection, factor: 2) ? nil : "This is the closest zoom."
            ) { maps.zoomCrossSection(projection, factor: 2, region: region) }
        }.fixedSize()
    }
}

struct MapCenterButton: View {
    let maps: MapSession
    var projection: OrthographicProjection? = nil

    var body: some View {
        IconActionButton(
            CommandIcon.mapCenter.symbol, title: "Center on current position",
            detail: "Put your current position (the red marker) at the center, keeping this map's zoom and view. The minimap follows your next movement."
        ) { maps.centerOnCamera(projection) }
        .accessibilityIdentifier("map.center.\(projection?.rawValue.lowercased() ?? "workspace")")
    }
}
