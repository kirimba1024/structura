import AppKit
import Assets
import DataUI
import Document
import Maps
import MapsCore
import Meshing
import Observation
import PixelUI
import RenderStyle
import SwiftUI
import Voxel
import WorldModel

struct MapPointerContext: Equatable {
    private let owner: ObjectIdentifier
    private let workspace: UInt64
    private let shown: Bool
    private let mode: MapMode
    private let projection: OrthographicProjection
    private let slice: Int?
    private let turn: Int

    @MainActor init(_ session: DocumentSession) {
        let maps = session.maps
        owner = ObjectIdentifier(maps)
        workspace = session.workspaceRevision
        shown = maps.shown
        mode = maps.mode
        projection = maps.projection
        slice = maps.slice
        turn = maps.isometricTurn
    }
}

struct MapCanvas: View {
    @Bindable var session: DocumentSession
    let frame: MapFrame?
    let image: CGImage?
    let projection: OrthographicProjection
    var usesMetal = true
    var labelExclusions: [CGRect] = []
    var navigationControls: ((MapViewRegion, MapFrame?) -> AnyView)? = nil
    @Environment(\.displayScale) private var displayScale
    @State private var translation = CGSize.zero
    @State private var gpuFrame: (owner: ObjectIdentifier, frame: MapFrame)?
    @State private var pointer = MapCanvasPointer()
    @State private var detailsTargets: Set<Bool> = []
    private var detailsActive: Bool { !detailsTargets.isEmpty }

    private var presentedFrame: MapFrame? {
        guard let frame, compatible(frame) else { return nil }
        guard usesMetal else { return frame }
        guard let gpuFrame, gpuFrame.owner == ObjectIdentifier(session.maps),
            MapPresentation(gpuFrame.frame) == MapPresentation(frame)
        else { return nil }
        return gpuFrame.frame
    }

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let maps = session.maps
            let input = MapPointerContext(session)
            let camera = session.cameraPresentation
            let dragOffset = SIMD2<Double>(translation.width / size.width, translation.height / size.height)
            let region = visibleRegion(size, camera: camera, dragOffset: dragOffset)
            let sourceFrame = frame.flatMap { compatible($0) ? $0 : nil }
            let gpu = usesMetal && sourceFrame != nil
            let background = Self.background(MapPresentation.backgroundShade(for: projection))
            let exclusions = labelExclusions
            let markers = presentedFrame.map { visibleMarkers($0, region: region, size: size) } ?? []
            let hovered = pointer.entity(in: markers)
            let huds = statusCards(markers, hovered: hovered, size: size)
            let inputExclusions = exclusions + huds.map(\.rect)
            Canvas { context, _ in
                if !gpu, let image, let frame = sourceFrame {
                    draw(image, frame: frame, region: region, size: size, context: &context)
                }
                if session.maps.chunkGrid { drawGrid(region, size: size, context: &context) }
                drawMarkers(
                    region, size: size, camera: camera, frame: presentedFrame, markers: markers, hovered: hovered, hiddenNames: huds.map(\.entity),
                    context: &context)
            }.overlay(alignment: .topLeading) {
                ZStack(alignment: .topLeading) {
                    ForEach(huds, id: \.selected) { hud in
                        EntityStatusCard(
                            status: hud.status, materials: session.editing?.exportMaterials, selected: hud.selected, availableWidth: hud.rect.width,
                            presentation: .caption,
                            retainTarget: { active in
                                if active { detailsTargets.insert(hud.selected) } else { detailsTargets.remove(hud.selected) }
                            }
                        )
                        .frame(width: hud.rect.width, height: hud.rect.height, alignment: .topLeading).position(x: hud.rect.midX, y: hud.rect.midY)
                        .zIndex(hud.selected ? 1 : 0)
                    }
                    OrthographicCursorReadout(pointer: pointer, size: size) { cursorReadout(at: $0, size: size, region: region) }
                }.frame(width: size.width, height: size.height, alignment: .topLeading)
            }.background {
                if gpu, let frame = sourceFrame {
                    MapMetalLayer(frame: frame, region: region, reportIssue: { session.issues.report($0, code: "map.graphics") }) { value in
                        guard session.maps === maps else { return }
                        gpuFrame = (ObjectIdentifier(maps), value)
                    }
                    .allowsHitTesting(false)
                }
            }.frame(width: size.width, height: size.height).contentShape(Rectangle())
                .onChange(of: session.maps.shown ? Int(min(1536, max(512, min(size.width, size.height) * displayScale))) : 0, initial: true) { _, value in
                    if value > 0 { session.maps.setDetailResolution(value) }
                }
                .background(
                    MapScrollInput(
                        enabled: true, zoomOnly: !session.maps.shown,
                        click: { point, size, count, modifiers in
                            click(point, size: size, region: region, teleport: count > 1, extending: modifiers.contains(.shift), excluding: exclusions)
                        },
                        selection: { point, size, modifiers in
                            prepareClick(point, size: size, region: region, teleport: false, extending: modifiers.contains(.shift), excluding: exclusions)
                        }, exclusions: inputExclusions, cursor: hovered == nil ? .crosshair : .pointingHand,
                        isCurrent: { MapPointerContext(session) == input },
                        pan: { drag in
                            switch drag {
                            case .changed(let offset): translation = offset
                            case .ended(let offset):
                                maps.pan(offset, size: size, frame: presentedFrame, projection: projection)
                                translation = .zero
                            case .cancelled: translation = .zero
                            }
                        }
                    ) { motion, point, size in
                        session.maps.scroll(
                            motion, size: size, projection: projection, anchor: SIMD2(point.x / size.width, point.y / size.height), frame: presentedFrame,
                            dragOffset: dragOffset)
                    }
                )
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let point):
                        pointer.readout(at: inputExclusions.contains(where: { $0.contains(point) }) ? nil : point)
                        guard !detailsActive else { return }
                        if exclusions.contains(where: { $0.contains(point) }) {
                            pointer.clearMarker()
                        } else {
                            let target = MapMarkerLayout.hit(point, markers: markers)
                            if target != nil || !huds.contains(where: { $0.rect.insetBy(dx: -8, dy: -8).contains(point) }) {
                                pointer.moveMarker(to: point, target: target?.entity)
                            }
                        }
                    case .ended:
                        pointer.readout(at: nil)
                        if !detailsActive { pointer.clearMarker() }
                    }
                }
                .onChange(of: detailsActive) { _, value in if !value { pointer.clearMarker() } }
                .onChange(of: markers) { _, values in pointer.retarget(in: values) }
                .onChange(of: input) { _, _ in
                    translation = .zero
                    pointer.clear()
                }
                .onChange(of: ObjectIdentifier(session.maps)) { _, _ in gpuFrame = nil }
                .onDisappear { pointer.clear() }
                .overlay(alignment: .topLeading) {
                    if let navigationControls { navigationControls(region, presentedFrame).environment(\.pixelOverlayControls, true) }
                }
                .frame(width: geometry.size.width, height: geometry.size.height).background(background).clipped()
        }
    }

    private func compatible(_ frame: MapFrame) -> Bool {
        let source = MapPresentation(frame)
        return source.projection == projection && (!session.maps.shown || source.mode == session.maps.mode)
    }

    func cursorCoordinates(at point: CGPoint, size: CGSize, region: MapViewRegion) -> BlockPosition? {
        guard MapInteraction.contains(point, size: size), let frame = presentedFrame, acceptsPicking(frame),
            let unit = terrainCoordinates(at: point, size: size, region: region, frame: frame)
        else { return nil }
        return frame.exactPosition(x: unit.x, z: unit.y)
    }

    func cursorReadout(at point: CGPoint, size: CGSize, region: MapViewRegion) -> String? {
        if let position = cursorCoordinates(at: point, size: size, region: region) {
            return "X \(position.x)  Y \(position.y)  Z \(position.z)"
        }
        guard projection.depthAxis != 1, MapInteraction.contains(point, size: size), let frame = presentedFrame, acceptsPicking(frame) else { return nil }
        let rect = MapPresentation.rasterRect(for: frame, in: region, size: size)
        if let unit = rasterCoordinates(at: point, in: rect), frame.hasCoverage(x: unit.x, z: unit.y) { return nil }
        return "No map data here"
    }

    private func visibleRegion(_ size: CGSize, camera: CameraPresentation, dragOffset: SIMD2<Double>) -> MapViewRegion {
        let base =
            session.maps.shown
            ? session.maps.region(projection, size: size)
            : session.maps.miniRegion(at: camera.position, projection: projection, size: size, frame: presentedFrame)
        return MapViewRegion(
            center: base.panned(dragOffset), span: base.span, projection: projection, verticalSpan: base.verticalSpan)
    }

    private func draw(_ image: CGImage, frame: MapFrame, region: MapViewRegion, size: CGSize, context: inout GraphicsContext) {
        let rect = MapPresentation.rasterRect(for: frame, in: region, size: size)
        var known = frame.known == nil ? Path(rect) : Path()
        for area in frame.coverage {
            known.addRect(
                CGRect(
                    x: rect.minX + Double(area.x) * rect.width / Double(frame.width), y: rect.minY + Double(area.y) * rect.height / Double(frame.height),
                    width: Double(area.width) * rect.width / Double(frame.width), height: Double(area.height) * rect.height / Double(frame.height)))
        }
        context.fill(known, with: .color(Self.background(RenderMapEmptyShade)))
        var imageContext = context
        imageContext.clip(to: known)
        imageContext.draw(Image(decorative: image, scale: 1).interpolation(.none), in: rect)
    }

    private static func background(_ shade: Float) -> Color {
        Color(.sRGBLinear, red: Double(shade), green: Double(shade), blue: Double(shade), opacity: 1)
    }

    func click(_ point: CGPoint, size: CGSize, region: MapViewRegion, teleport: Bool, extending: Bool = false, excluding exclusions: [CGRect] = []) {
        prepareClick(point, size: size, region: region, teleport: teleport, extending: extending, excluding: exclusions)?()
    }

    func prepareClick(
        _ point: CGPoint, size: CGSize, region: MapViewRegion, teleport: Bool, extending: Bool = false, excluding exclusions: [CGRect] = []
    ) -> (@MainActor () -> Void)? {
        guard MapInteraction.contains(point, size: size), !exclusions.contains(where: { $0.contains(point) }) else { return nil }
        if teleport { session.maps.cancelPicking() }
        guard let frame = presentedFrame, acceptsPicking(frame) else { return nil }
        let action: @MainActor () -> Void
        if let hit = MapMarkerLayout.hit(point, markers: visibleMarkers(frame, region: region, size: size)) {
            action = { if teleport { session.teleportMapEntity(hit) } else { session.selectMapEntity(hit) } }
        } else {
            guard let unit = terrainCoordinates(at: point, size: size, region: region, frame: frame) else { return nil }
            let exact = frame.exactPosition(x: unit.x, z: unit.y)
            let world = region.position(SIMD2(point.x / size.width, point.y / size.height))
            guard let position = exact ?? BlockPosition.containingIfValid(world) else { return nil }
            action = {
                session.mapClick(position, teleport: teleport, exact: exact != nil, projection: projection, extending: extending, geometry: frame.geometry)
            }
        }
        if !teleport { session.maps.cancelPicking() }
        let input = MapPointerContext(session)
        return {
            guard MapPointerContext(session) == input, session.canMoveCameraFromMap, acceptsPicking(frame) else { return }
            action()
        }
    }

    private func acceptsPicking(_ frame: MapFrame) -> Bool {
        if !session.maps.shown, projection.depthAxis != 1, frame.geometry?.mode != .projection,
            frame.geometry?.plane != Int(floor(session.camera.position[projection.depthAxis]))
        {
            return false
        }
        return session.maps.acceptsPicking(in: frame)
    }

    private func terrainCoordinates(at point: CGPoint, size: CGSize, region: MapViewRegion, frame: MapFrame) -> SIMD2<Double>? {
        let rect = MapPresentation.rasterRect(for: frame, in: region, size: size)
        guard let unit = rasterCoordinates(at: point, in: rect) else { return nil }
        let texturePixelsPerCell = usesMetal ? Double(rect.width * displayScale) / Double(frame.width) : nil
        return frame.containsTerrain(x: unit.x, z: unit.y, texturePixelsPerCell: texturePixelsPerCell) ? unit : nil
    }

    private func rasterCoordinates(at point: CGPoint, in rect: CGRect) -> SIMD2<Double>? {
        guard rect.contains(point) else { return nil }
        return SIMD2(Double((point.x - rect.minX) / rect.width), Double((point.y - rect.minY) / rect.height))
    }

    private var selectedEntity: WorldEntity? { session.scenePlayer.selected == nil ? session.editing?.selectedEntity : session.scenePlayer.entity }

    func markerEntities(_ frame: MapFrame) -> [MapEntity] {
        let player = session.scenePlayer.entity.flatMap { entity -> MapEntity? in
            guard let player = session.scenePlayer.displayed else { return nil }
            return MapEntity(
                name: player.name, position: .init(x: Int(floor(entity.position.x)), y: Int(floor(entity.position.y)), z: Int(floor(entity.position.z))),
                entity: entity)
        }
        return session.maps.visibleEntities(frame, including: player)
    }

    private func usesIcons(_ region: MapViewRegion, size: CGSize) -> Bool {
        session.maps.creatures == .icons || session.maps.creatures == .auto && size.width / region.span >= 1.5
    }

    private func visibleMarkers(_ frame: MapFrame, region: MapViewRegion, size: CGSize) -> [MapMarkerLayout.Marker] {
        guard session.maps.creatures != .off else { return [] }
        return MapMarkerLayout.visible(
            markerEntities(frame), region: region, size: size, icons: usesIcons(region, size: size), images: session.maps.icons, selected: selectedEntity)
    }

    private func drawGrid(_ region: MapViewRegion, size: CGSize, context: inout GraphicsContext) {
        guard size.width / region.span * 16 >= 8 else { return }
        var path = Path()
        let a = region.position(.zero)
        let b = region.position(SIMD2(repeating: 1))
        for axis in [projection.horizontalAxis, projection.verticalAxis] {
            let lower = Int(floor(min(a[axis], b[axis]) / 16))
            let upper = Int(ceil(max(a[axis], b[axis]) / 16))
            guard upper - lower < 256 else { continue }
            for coordinate in lower...upper {
                var first = a
                var last = b
                first[axis] = Double(coordinate * 16)
                last[axis] = first[axis]
                let p = region.coordinates(first)
                let q = region.coordinates(last)
                path.move(to: CGPoint(x: p.x * size.width, y: p.y * size.height))
                path.addLine(to: CGPoint(x: q.x * size.width, y: q.y * size.height))
            }
        }
        context.stroke(path, with: .color(Appearance.ink.opacity(0.35)), lineWidth: 1)
    }

    struct StatusCard {
        let status: EntityStatus
        let entity: WorldEntity
        let selected: Bool
        let rect: CGRect
        let nameRect: CGRect
    }

    func statusCards(_ markers: [MapMarkerLayout.Marker], hovered: WorldEntity?, size: CGSize) -> [StatusCard] {
        guard session.maps.creatures != .off else { return [] }
        let selected = selectedEntity
        var result: [StatusCard] = []
        for candidate in [selected, hovered].compactMap({ $0 }) {
            guard !result.contains(where: { MapMarkerLayout.same($0.entity, candidate) }),
                let marker = markers.first(where: { MapMarkerLayout.same($0.entity.entity, candidate) }), let entity = marker.entity.entity
            else { continue }
            let active = MapMarkerLayout.same(entity, selected)
            let current = active ? selected ?? entity : entity
            let name = current.id != "minecraft:player" && current.data["CustomName"]?.text != nil ? ObjectNames.label(current) : marker.entity.name
            let status = session.preparedEntityStatus(current, name: name, surface: presentedFrame)
            let placement = EntityStatusPlacement(anchor: MapMarkerLayout.nameAnchor(at: marker.point), status: status, availableWidth: size.width)
            result.append(StatusCard(status: status, entity: current, selected: active, rect: placement.rect, nameRect: placement.nameRect))
        }
        return result
    }

    private func drawMarkers(
        _ region: MapViewRegion, size: CGSize, camera: CameraPresentation, frame: MapFrame?, markers: [MapMarkerLayout.Marker], hovered: WorldEntity?,
        hiddenNames: [WorldEntity], context: inout GraphicsContext
    ) {
        let selectedEntity = self.selectedEntity
        if session.maps.creatures != .off, let frame, compatible(frame) {
            MapMarkerLayout.drawNames(
                markers, all: session.maps.names, selected: selectedEntity, hovered: hovered, hiddenNames: hiddenNames, width: size.width, context: &context)
            for marker in markers {
                let p = marker.point
                let selected = MapMarkerLayout.same(marker.entity.entity, selectedEntity)
                let active = MapMarkerLayout.same(marker.entity.entity, hovered)
                let below = MapMarkerLayout.heightBelowSurface(marker.entity, frame: frame).map { $0 > 0 } == true
                var iconContext = context
                if below { iconContext.opacity = 0.55 }
                if selected || active {
                    let outline = Path(CGRect(x: p.x - 14, y: p.y - 14, width: 28, height: 28))
                    context.stroke(outline, with: .color(.black), lineWidth: 4)
                    context.stroke(outline, with: .color(selected ? .yellow : .cyan), lineWidth: 2)
                }
                if let image = marker.image {
                    iconContext.draw(Image(decorative: image, scale: 1).interpolation(.none), in: marker.rect)
                } else {
                    let dot = Path(marker.rect)
                    iconContext.fill(dot, with: .color(.orange))
                    iconContext.stroke(dot, with: .color(Appearance.ink), lineWidth: 1)
                }
            }
        }
        let p = region.coordinates(camera.position)
        let pointerPoint = SIMD2(min(0.97, max(0.03, p.x)), min(0.94, max(0.06, p.y)))
        if projection.depthAxis != 1, p.y < 0 || p.y > 1 {
            let text = context.resolve(Text("Y \(Int(floor(camera.position.y)))").font(Appearance.note).foregroundStyle(.white))
            let measured = text.measure(in: CGSize(width: max(1, size.width - 8), height: 30))
            let point = CGPoint(x: pointerPoint.x * size.width, y: pointerPoint.y * size.height)
            let rect = MapMarkerLayout.labelRect(at: point, textSize: measured, below: p.y < 0)
            context.fill(Path(rect), with: .color(.black.opacity(0.8)))
            context.draw(text, in: rect.insetBy(dx: 4, dy: 2))
        }
        var pointer = context
        pointer.translateBy(x: pointerPoint.x * size.width, y: pointerPoint.y * size.height)
        let direction = MapInteraction.cameraDirection(camera.forward, projection: projection)
        pointer.rotate(by: .radians(atan2(direction.x, -direction.y)))
        var arrow = Path()
        arrow.move(to: CGPoint(x: 0, y: -7))
        arrow.addLine(to: CGPoint(x: 5, y: 5))
        arrow.addLine(to: CGPoint(x: 0, y: 2))
        arrow.addLine(to: CGPoint(x: -5, y: 5))
        arrow.closeSubpath()
        pointer.fill(arrow, with: .color(.red))
        if let marker = session.maps.marker {
            let p = region.coordinates(marker.vector + 0.5)
            context.draw(Text("+").font(.system(size: 18, weight: .bold)).foregroundStyle(.yellow), at: CGPoint(x: p.x * size.width, y: p.y * size.height))
        }
    }

}

@Observable @MainActor final class MapCanvasPointer {
    @ObservationIgnored private var markerPoint: CGPoint?
    private(set) var coordinatePoint: CGPoint?
    private var markerEntity: WorldEntity?

    func entity(in markers: [MapMarkerLayout.Marker]) -> WorldEntity? {
        let current = markerEntity
        let resolved = markerPoint.flatMap { MapMarkerLayout.hit($0, markers: markers)?.entity }
        return resolved == current ? current : resolved
    }

    func moveMarker(to point: CGPoint, target: WorldEntity?) {
        markerPoint = point
        if markerEntity != target { markerEntity = target }
    }

    func retarget(in markers: [MapMarkerLayout.Marker]) {
        if let markerPoint { moveMarker(to: markerPoint, target: MapMarkerLayout.hit(markerPoint, markers: markers)?.entity) }
    }

    func readout(at point: CGPoint?) {
        if coordinatePoint != point { coordinatePoint = point }
    }

    func clearMarker() {
        markerPoint = nil
        if markerEntity != nil { markerEntity = nil }
    }

    func clear() {
        clearMarker()
        readout(at: nil)
    }
}

private struct OrthographicCursorReadout: View {
    let pointer: MapCanvasPointer
    let size: CGSize
    let textAt: (CGPoint) -> String?

    var body: some View {
        if let point = pointer.coordinatePoint, let text = textAt(point), let rect = MapCursorReadout.rect(in: size) {
            MapCursorReadout(text: text, rect: rect)
        }
    }
}

enum MapMarkerLayout {
    struct Marker: Equatable {
        let entity: MapEntity
        let point: CGPoint
        let image: CGImage?

        init(entity: MapEntity, point: CGPoint, image: CGImage? = nil) {
            self.entity = entity
            self.point = point
            self.image = image
        }

        var rect: CGRect {
            guard let image else { return CGRect(x: floor(point.x) - 2, y: floor(point.y) - 2, width: 5, height: 5) }
            let scale = 24 / Double(max(image.width, image.height))
            let width = Double(image.width) * scale
            let height = Double(image.height) * scale
            return CGRect(x: point.x - width / 2, y: point.y - height / 2, width: width, height: height)
        }

        var hitRect: CGRect { image == nil ? rect.insetBy(dx: -4.5, dy: -4.5) : rect }

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.point == rhs.point && lhs.hitRect == rhs.hitRect && lhs.entity.entity == rhs.entity.entity
        }
    }
    @MainActor static func drawNames(
        _ markers: [Marker], all: Bool, selected: WorldEntity?, hovered: WorldEntity?, hiddenNames: [WorldEntity], width: CGFloat,
        context: inout GraphicsContext
    ) {
        var labels = context
        labels.addFilter(.shadow(color: .black.opacity(0.95), radius: 1, x: 1, y: 1))
        let height = EntityStatusLayout.nameHeight
        let maxWidth = max(1, min(180, width))
        for marker in markers.reversed() where all || same(marker.entity.entity, selected) || same(marker.entity.entity, hovered) {
            guard !hiddenNames.contains(where: { same(marker.entity.entity, $0) }) else { continue }
            let text = labels.resolve(Text(marker.entity.name).font(Appearance.body).foregroundStyle(.white))
            let measured = text.measure(in: CGSize(width: maxWidth, height: height))
            let anchor = nameAnchor(at: marker.point)
            let width = min(maxWidth, ceil(measured.width) + 2)
            labels.draw(text, in: CGRect(x: anchor.x - width / 2, y: anchor.y - height, width: width, height: height))
        }
    }

    static func nameAnchor(at point: CGPoint) -> CGPoint { CGPoint(x: point.x, y: point.y - 18) }

    static func same(_ first: WorldEntity?, _ second: WorldEntity?) -> Bool {
        guard let first, let second else { return false }
        if let a = EntityIdentity(first.data), let b = EntityIdentity(second.data) { return a == b }
        return first == second
    }
    static func labelRect(at point: CGPoint, textSize: CGSize, below: Bool = false) -> CGRect {
        let width = textSize.width + 8
        let height = textSize.height + 4
        return CGRect(x: point.x - width / 2, y: below ? point.y + 16 : point.y - 16 - height, width: width, height: height)
    }
    static func heightBelowSurface(_ entity: MapEntity, frame: MapFrame) -> Int? {
        guard (frame.geometry?.mode ?? .surface) == .surface, (frame.geometry?.projection ?? .top).depthAxis == 1 else { return nil }
        let unit = frame.coordinates(entity.position)
        guard let surface = frame.terrainHeight(x: unit.x, z: unit.y) else { return nil }
        let feet = entity.entity?.position.y ?? Double(entity.position.y)
        guard feet.isFinite, feet >= Double(Int32.min), feet <= Double(Int32.max) else { return nil }
        return Int(floor(Double(surface) + 1 - feet))
    }
    static func hit(
        _ point: CGPoint, entities: [MapEntity], region: MapViewRegion, size: CGSize, icons: Bool, images: [String: CGImage] = [:],
        selected: WorldEntity? = nil
    ) -> MapEntity? {
        hit(point, markers: visible(entities, region: region, size: size, icons: icons, images: images, selected: selected))
    }
    static func hit(_ point: CGPoint, markers: [Marker]) -> MapEntity? {
        var nearest: MapEntity?
        var distance = CGFloat.infinity
        for marker in markers where marker.hitRect.contains(point) {
            let x = marker.point.x - point.x
            let y = marker.point.y - point.y
            let squared = x * x + y * y
            if squared < distance {
                nearest = marker.entity
                distance = squared
            }
        }
        return nearest
    }
    static func visible(
        _ entities: [MapEntity], region: MapViewRegion, size: CGSize, icons: Bool, images: [String: CGImage] = [:], selected: WorldEntity? = nil
    ) -> [Marker] {
        visible(entities, size: size, icons: icons, images: images, selected: selected) { entity in
            let unit = region.coordinates(entity.position.vector)
            guard unit.x >= 0, unit.x <= 1, unit.y >= 0, unit.y <= 1 else { return nil }
            return CGPoint(x: unit.x * size.width, y: unit.y * size.height)
        }
    }
    static func visible(
        _ entities: [MapEntity], size: CGSize, icons: Bool, images: [String: CGImage], selected: WorldEntity? = nil, project: (MapEntity) -> CGPoint?
    ) -> [Marker] {
        guard size.width > 0, size.height > 0, size.width.isFinite, size.height.isFinite else { return [] }
        let spacing = icons ? 24.0 : 8.0
        let columns = Int(ceil(size.width / spacing)) + 3
        let rows = Int(ceil(size.height / spacing)) + 3
        var occupied = [Int](repeating: -1, count: columns * rows)
        var result: [Marker] = []
        result.reserveCapacity(min(entities.count, columns * rows))
        func append(_ entity: MapEntity) {
            guard let point = project(entity), point.x.isFinite, point.y.isFinite,
                point.x >= 0, point.x <= size.width, point.y >= 0, point.y <= size.height
            else { return }
            let x = Int(floor(point.x / spacing)) + 1
            let y = Int(floor(point.y / spacing)) + 1
            for row in (y - 1)...(y + 1) {
                for column in (x - 1)...(x + 1) {
                    let index = occupied[column + row * columns]
                    if index >= 0 {
                        let previous = result[index].point
                        if abs(previous.x - point.x) < spacing, abs(previous.y - point.y) < spacing { return }
                    }
                }
            }
            occupied[x + y * columns] = result.count
            let image = icons ? entity.icon.flatMap { images[$0] } : nil
            result.append(Marker(entity: entity, point: point, image: image))
        }
        let selectedIndex = selected.flatMap { selected in entities.firstIndex { same($0.entity, selected) } }
        if let selectedIndex { append(entities[selectedIndex]) }
        for index in entities.indices where index != selectedIndex { append(entities[index]) }
        return result
    }
}
