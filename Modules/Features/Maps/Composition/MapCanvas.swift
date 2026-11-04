import AppKit
import Assets
import DataUI
import Document
import Maps
import MapsCore
import Meshing
import PixelUI
import SwiftUI
import Voxel
import WorldModel

struct MapCanvas: View {
    @Bindable var session: DocumentSession
    let frame: MapFrame?
    let image: CGImage?
    let projection: MapProjection
    var usesMetal = true
    var labelExclusions: [CGRect] = []
    @Environment(\.displayScale) private var displayScale
    @GestureState private var magnification = 1.0
    @GestureState private var anchor = UnitPoint.center
    @GestureState private var translation = CGSize.zero
    @State private var gpuFrame: (owner: ObjectIdentifier, frame: MapFrame)?
    @State private var hoverPoint: CGPoint?
    @State private var cursorPoint: CGPoint?
    @State private var detailsTargets: Set<Bool> = []
    private var detailsActive: Bool { !detailsTargets.isEmpty }

    private var presentedFrame: MapFrame? {
        let candidate = usesMetal ? gpuFrame.flatMap { $0.owner == ObjectIdentifier(session.maps) ? $0.frame : nil } : frame
        return candidate.flatMap { compatible($0) ? $0 : nil }
    }

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let maps = session.maps
            let camera = session.cameraPresentation
            let region = visibleRegion(size, camera: camera)
            let gpu = usesMetal && frame.map(compatible) == true
            let exclusions = labelExclusions
            let markers =
                session.maps.creatures == .off
                ? []
                : presentedFrame.map {
                    MapMarkerLayout.visible(markerEntities($0), region: region, size: size, icons: usesIcons(region, size: size), selected: selectedEntity)
                } ?? []
            let hovered = hoverPoint.flatMap { MapMarkerLayout.hit($0, markers: markers, icons: usesIcons(region, size: size))?.entity }
            let readout = cursorReadout(size: size, region: region)
            let coordinateExclusions = readout.map { [$0.rect] } ?? []
            let huds = statusCards(markers, hovered: hovered, size: size, excluding: exclusions + coordinateExclusions)
            let inputExclusions = exclusions + huds.map(\.rect)
            Canvas { context, _ in
                if !gpu { context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Appearance.highlight)) }
                if !gpu, let image, let frame, compatible(frame) {
                    draw(image, frame: frame, region: region, size: size, context: &context)
                }
                if session.maps.chunkGrid { drawGrid(region, size: size, context: &context) }
                drawMarkers(
                    region, size: size, camera: camera, frame: presentedFrame, markers: markers, hovered: hovered, hiddenNames: huds.map(\.entity),
                    excluding: exclusions + coordinateExclusions + huds.map { $0.rect.insetBy(dx: -2, dy: -2) }, context: &context)
            }.overlay(alignment: .topLeading) {
                ZStack(alignment: .topLeading) {
                    ForEach(huds, id: \.selected) { hud in
                        EntityStatusCard(
                            status: hud.status, materials: session.editing?.exportMaterials, selected: hud.selected, availableWidth: hud.rect.width,
                            retainTarget: { active in
                                if active { detailsTargets.insert(hud.selected) } else { detailsTargets.remove(hud.selected) }
                            }
                        )
                        .frame(width: hud.rect.width, height: hud.rect.height, alignment: .topLeading).position(x: hud.rect.midX, y: hud.rect.midY)
                    }
                    if let readout {
                        Text(readout.text).font(.system(size: 11, design: .monospaced)).foregroundStyle(Appearance.ink).lineLimit(1).minimumScaleFactor(0.8)
                            .padding(.horizontal, 4).frame(width: readout.rect.width, height: readout.rect.height)
                            .background(Appearance.paper.opacity(0.94)).allowsHitTesting(false).accessibilityHidden(true)
                            .position(x: readout.rect.midX, y: readout.rect.midY)
                    }
                }.frame(width: size.width, height: size.height, alignment: .topLeading)
            }.background {
                if gpu, let frame {
                    MapMetalLayer(frame: frame, region: region, reportIssue: { session.issues.report($0, code: "map.graphics") }) { value in
                        guard session.maps === maps else { return }
                        gpuFrame = (ObjectIdentifier(maps), value)
                    }
                    .allowsHitTesting(false)
                } else {
                    Appearance.highlight
                }
            }.frame(width: size.width, height: size.height).contentShape(Rectangle())
                .onChange(of: session.maps.shown ? Int(min(1536, max(512, min(size.width, size.height) * displayScale))) : 0, initial: true) { _, value in
                    if value > 0 { session.maps.setDetailResolution(value) }
                }
                .background(
                    MapScrollInput(
                        enabled: true, zoomOnly: !session.maps.shown,
                        click: { point, size, count, _ in
                            click(point, size: size, region: region, teleport: count > 1, excluding: exclusions)
                        }, exclusions: inputExclusions, cursor: hovered == nil ? .crosshair : .pointingHand
                    ) { motion, point, size in
                        session.maps.scroll(
                            motion, size: size, projection: projection, anchor: SIMD2(point.x / size.width, point.y / size.height), frame: presentedFrame)
                    }
                )
                .simultaneousGesture(
                    DragGesture(minimumDistance: 4).updating($translation) { value, state, _ in
                        state = value.translation
                    }.onEnded { value in session.maps.pan(value.translation, size: size, frame: presentedFrame, projection: projection) }
                )
                .simultaneousGesture(
                    MagnifyGesture().updating($magnification) { value, state, _ in
                        let scale = Double(value.magnification)
                        if scale.isFinite, scale > 0 { state = min(64, max(0.015625, scale)) }
                    }.updating($anchor) { value, state, _ in state = value.startAnchor }.onEnded { value in
                        session.maps.scroll(
                            .zoom(Double(value.magnification)), size: size, projection: projection, anchor: SIMD2(value.startAnchor.x, value.startAnchor.y),
                            frame: presentedFrame)
                    }
                )
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let point):
                        cursorPoint = inputExclusions.contains(where: { $0.contains(point) }) ? nil : point
                        guard !detailsActive else { return }
                        if exclusions.contains(where: { $0.contains(point) }) {
                            hoverPoint = nil
                        } else if MapMarkerLayout.hit(point, markers: markers, icons: usesIcons(region, size: size)) != nil
                            || !huds.contains(where: { $0.rect.insetBy(dx: -8, dy: -8).contains(point) })
                        {
                            hoverPoint = point
                        }
                    case .ended:
                        cursorPoint = nil
                        if !detailsActive { hoverPoint = nil }
                    }
                }
                .onChange(of: detailsActive) { _, value in if !value { hoverPoint = nil } }
                .onChange(of: session.workspaceRevision) { _, _ in
                    hoverPoint = nil
                    cursorPoint = nil
                }
                .onChange(of: ObjectIdentifier(session.maps)) { _, _ in
                    gpuFrame = nil
                    hoverPoint = nil
                    cursorPoint = nil
                }
                .onDisappear {
                    hoverPoint = nil
                    cursorPoint = nil
                }
                .frame(width: geometry.size.width, height: geometry.size.height).background(Appearance.highlight).clipped()
        }
    }

    private func compatible(_ frame: MapFrame) -> Bool {
        let source = MapPresentation(frame)
        return source.projection == projection && (!session.maps.shown || source.mode == session.maps.mode)
    }

    func cursorCoordinates(at point: CGPoint, size: CGSize, region: MapViewRegion) -> BlockPosition? {
        guard MapInteraction.contains(point, size: size), let frame = presentedFrame, compatible(frame),
            let position = try? BlockPosition.containing(region.position(SIMD2(point.x / size.width, point.y / size.height)))
        else { return nil }
        let unit = frame.coordinates(position)
        guard frame.containsTerrain(x: unit.x, z: unit.y) else { return nil }
        return session.maps.exactPosition(in: frame, x: unit.x, z: unit.y)
    }

    private func cursorReadout(size: CGSize, region: MapViewRegion) -> (text: String, rect: CGRect)? {
        guard let cursorPoint, let position = cursorCoordinates(at: cursorPoint, size: size, region: region) else { return nil }
        let text = "X \(position.x)  Y \(position.y)  Z \(position.z)"
        let width = min(
            size.width - 8, ceil((text as NSString).size(withAttributes: [.font: NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)]).width) + 8)
        guard width > 0, size.height >= 24 else { return nil }
        return (
            text,
            CGRect(x: max(4, min(size.width - width - 4, cursorPoint.x + 8)), y: max(4, min(size.height - 22, cursorPoint.y + 14)), width: width, height: 18)
        )
    }

    private func visibleRegion(_ size: CGSize, camera: CameraPresentation) -> MapViewRegion {
        let point = SIMD2<Double>(anchor.x, anchor.y)
        let zoomed =
            session.maps.shown
            ? session.maps.zoomedRegion(projection, size: size, by: magnification, at: point).region
            : session.maps.zoomedMiniRegion(at: camera.position, projection: projection, size: size, by: magnification, at: point, frame: presentedFrame)
        return MapViewRegion(
            center: zoomed.panned(SIMD2(translation.width / size.width, translation.height / size.height)), span: zoomed.span, projection: projection,
            verticalSpan: zoomed.verticalSpan)
    }

    private func draw(_ image: CGImage, frame: MapFrame, region: MapViewRegion, size: CGSize, context: inout GraphicsContext) {
        let source = frame.region
        let p = region.coordinates(source.center)
        let width = Double(frame.geometry?.bounds.dimensions[projection.horizontalAxis] ?? frame.width) * size.width / region.span
        let height = Double(frame.geometry?.bounds.dimensions[projection.verticalAxis] ?? frame.height) * size.height / region.height
        let rect = CGRect(x: p.x * size.width - width / 2, y: p.y * size.height - height / 2, width: width, height: height)
        var known = Path()
        for area in frame.coverage {
            known.addRect(
                CGRect(
                    x: rect.minX + Double(area.x) * width / Double(frame.width), y: rect.minY + Double(area.y) * height / Double(frame.height),
                    width: Double(area.width) * width / Double(frame.width), height: Double(area.height) * height / Double(frame.height)))
        }
        context.fill(known, with: .color(Appearance.highlight))
        context.draw(Image(decorative: image, scale: 1).interpolation(.none), in: rect)
    }

    func click(_ point: CGPoint, size: CGSize, region: MapViewRegion, teleport: Bool, excluding exclusions: [CGRect] = []) {
        let frame = presentedFrame
        guard MapInteraction.contains(point, size: size), !exclusions.contains(where: { $0.contains(point) }) else { return }
        if !session.maps.shown, projection.depthAxis != 1,
            frame?.geometry?.mode != .projection,
            frame?.geometry?.plane != Int(floor(session.camera.position[projection.depthAxis]))
        {
            return
        }
        if session.maps.creatures != .off, let frame, compatible(frame),
            let hit = MapMarkerLayout.hit(
                point, entities: markerEntities(frame), region: region, size: size, icons: usesIcons(region, size: size), selected: selectedEntity)
        {
            if teleport { session.teleportMapEntity(hit) } else { session.selectMapEntity(hit) }
            return
        }
        let world = region.position(SIMD2(point.x / size.width, point.y / size.height))
        guard var position = try? BlockPosition.containing(world) else { return }
        guard let frame, compatible(frame) else { return }
        let unit = frame.coordinates(position)
        guard frame.containsTerrain(x: unit.x, z: unit.y) else { return }
        let known = session.maps.exactPosition(in: frame, x: unit.x, z: unit.y)
        if let known { position = known }
        let exact = known != nil
        session.mapClick(position, teleport: teleport, exact: exact, projection: projection)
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
        let target: CGRect
    }

    func statusCards(_ markers: [MapMarkerLayout.Marker], hovered: WorldEntity?, size: CGSize, excluding: [CGRect]) -> [StatusCard] {
        guard session.maps.creatures != .off else { return [] }
        let selected = selectedEntity
        let bounds = CGRect(origin: .zero, size: size)
        var result: [StatusCard] = []
        for candidate in [selected, hovered].compactMap({ $0 }) {
            guard !result.contains(where: { MapMarkerLayout.same($0.entity, candidate) }),
                let marker = markers.first(where: { MapMarkerLayout.same($0.entity.entity, candidate) }), let entity = marker.entity.entity
            else { continue }
            let active = MapMarkerLayout.same(entity, selected)
            let current = active ? selected ?? entity : entity
            let name = current.id != "minecraft:player" && current.data["CustomName"]?.text != nil ? ObjectNames.label(current) : marker.entity.name
            let status = session.preparedEntityStatus(current, name: name, surface: presentedFrame)
            let target = CGRect(x: marker.point.x - 14, y: marker.point.y - 14, width: 28, height: 28)
            let others = markers.filter { !MapMarkerLayout.same($0.entity.entity, entity) }
            func boxes(_ values: [MapMarkerLayout.Marker]) -> [CGRect] {
                values.map { CGRect(x: $0.point.x - 14, y: $0.point.y - 14, width: 28, height: 28) }
            }
            let occupied = excluding + result.map { $0.rect.insetBy(dx: -2, dy: -2) }
            let important = others.filter {
                MapMarkerLayout.same($0.entity.entity, selected) || MapMarkerLayout.same($0.entity.entity, hovered)
                    || $0.entity.entity?.id == "minecraft:player"
            }
            let rect =
                EntityStatusPlacement.frame(target: target, status: status, in: bounds, excluding: occupied + boxes(others), maximumGap: 32)
                ?? EntityStatusPlacement.frame(target: target, status: status, in: bounds, excluding: occupied + boxes(important), maximumGap: 32)
            if let rect { result.append(StatusCard(status: status, entity: current, selected: active, rect: rect, target: target)) }
        }
        return result
    }

    private func drawMarkers(
        _ region: MapViewRegion, size: CGSize, camera: CameraPresentation, frame: MapFrame?, markers: [MapMarkerLayout.Marker], hovered: WorldEntity?,
        hiddenNames: [WorldEntity], excluding exclusions: [CGRect], context: inout GraphicsContext
    ) {
        let selectedEntity = self.selectedEntity
        let images = session.maps.icons
        if session.maps.creatures != .off, let frame, compatible(frame) {
            let icons = usesIcons(region, size: size)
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
                if icons, let key = marker.entity.icon, let image = images[key] {
                    let scale = 24 / Double(max(image.width, image.height))
                    let width = Double(image.width) * scale
                    let height = Double(image.height) * scale
                    iconContext.draw(
                        Image(decorative: image, scale: 1).interpolation(.none),
                        in: CGRect(x: p.x - width / 2, y: p.y - height / 2, width: width, height: height))
                } else {
                    let dot = Path(CGRect(x: floor(p.x) - 2, y: floor(p.y) - 2, width: 5, height: 5))
                    iconContext.fill(dot, with: .color(.orange))
                    iconContext.stroke(dot, with: .color(Appearance.ink), lineWidth: 1)
                }
            }
            MapMarkerLayout.drawNames(
                markers, all: session.maps.names, selected: selectedEntity, hovered: hovered, hiddenNames: hiddenNames,
                size: size, icons: icons, excluding: exclusions, context: &context)
        }
        let p = region.coordinates(camera.position)
        let pointerPoint = SIMD2(min(0.97, max(0.03, p.x)), min(0.94, max(0.06, p.y)))
        if projection.depthAxis != 1, p.y < 0 || p.y > 1 {
            let text = context.resolve(Text("Y \(Int(floor(camera.position.y)))").font(Appearance.note).foregroundStyle(.white))
            let measured = text.measure(in: CGSize(width: max(1, size.width - 8), height: 30))
            let point = CGPoint(x: pointerPoint.x * size.width, y: pointerPoint.y * size.height)
            let rect = MapMarkerLayout.labelRect(at: point, textSize: measured, size: size, below: p.y < 0, excluding: exclusions)
            if !exclusions.contains(where: { $0.intersects(rect) }) {
                context.fill(Path(rect), with: .color(.black.opacity(0.8)))
                context.draw(text, in: rect.insetBy(dx: 4, dy: 2))
            }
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

enum MapMarkerLayout {
    struct Marker {
        let entity: MapEntity
        let point: CGPoint
    }
    @MainActor static func drawNames(
        _ markers: [Marker], all: Bool, selected: WorldEntity?, hovered: WorldEntity?, hiddenNames: [WorldEntity] = [], size: CGSize, icons: Bool = true,
        excluding exclusions: [CGRect], context: inout GraphicsContext
    ) {
        var visible = markers.filter { marker in
            !hiddenNames.contains(where: { same(marker.entity.entity, $0) })
                && (all || same(marker.entity.entity, selected) || same(marker.entity.entity, hovered))
        }
        for entity in [hovered, selected] {
            if let entity, let index = visible.firstIndex(where: { same($0.entity.entity, entity) }) {
                let marker = visible.remove(at: index)
                visible.insert(marker, at: 0)
            }
        }
        var layout = NameLayout(size: size)
        for rect in exclusions { layout.reserve(rect) }
        for marker in markers {
            let radius: CGFloat = icons || same(marker.entity.entity, selected) || same(marker.entity.entity, hovered) ? 14 : 4
            layout.reserve(CGRect(x: marker.point.x - radius, y: marker.point.y - radius, width: radius * 2, height: radius * 2))
        }
        var labels = context
        labels.addFilter(.shadow(color: .black.opacity(0.95), radius: 1, x: 1, y: 1))
        let important = markers.filter { same($0.entity.entity, selected) || same($0.entity.entity, hovered) }
            .map { CGRect(x: $0.point.x - 14, y: $0.point.y - 14, width: 28, height: 28) }
        var drawn: [CGRect] = []
        for marker in visible {
            let text = labels.resolve(Text(marker.entity.name).font(.system(size: 12, weight: .bold)).foregroundStyle(.white))
            let measured = text.measure(in: CGSize(width: max(1, min(240, size.width - 16)), height: 16))
            var placed = layout.place(at: marker.point, textSize: measured)
            if placed == nil, same(marker.entity.entity, selected) || same(marker.entity.entity, hovered) {
                let occupied = exclusions + important + drawn
                let candidate = labelRect(at: marker.point, textSize: measured, size: size, excluding: occupied)
                if !occupied.contains(where: { $0.intersects(candidate) }) {
                    placed = candidate
                    layout.reserve(candidate)
                }
            }
            guard let rect = placed else { continue }
            labels.draw(text, in: rect.insetBy(dx: 4, dy: 2))
            drawn.append(rect.insetBy(dx: -2, dy: -2))
        }
    }

    struct NameLayout {
        private let size: CGSize
        private let columns: Int
        private let rows: Int
        private var occupied: [Bool]

        init(size: CGSize) {
            self.size = size
            columns = max(1, Int(ceil(size.width / 8)))
            rows = max(1, Int(ceil(size.height / 8)))
            occupied = [Bool](repeating: false, count: columns * rows)
        }

        mutating func reserve(_ rect: CGRect) {
            guard let cells = cells(rect) else { return }
            for y in cells.1 { for x in cells.0 { occupied[x + y * columns] = true } }
        }

        mutating func place(at point: CGPoint, textSize: CGSize) -> CGRect? {
            let width = min(max(1, size.width - 16), textSize.width + 8)
            let height = textSize.height + 4
            guard size.height >= height + 16 else { return nil }
            let points = [
                CGPoint(x: point.x - width / 2, y: point.y - height - 24), CGPoint(x: point.x + 24, y: point.y - height / 2),
                CGPoint(x: point.x - width / 2, y: point.y + 24), CGPoint(x: point.x - width - 24, y: point.y - height / 2),
            ]
            for point in points {
                let rect = CGRect(
                    x: min(max(8, point.x), size.width - width - 8), y: min(max(8, point.y), size.height - height - 8), width: width, height: height)
                guard let cells = cells(rect), !cells.1.contains(where: { y in cells.0.contains { occupied[$0 + y * columns] } }) else { continue }
                reserve(rect.insetBy(dx: -2, dy: -2))
                return rect
            }
            return nil
        }

        private func cells(_ rect: CGRect) -> (Range<Int>, Range<Int>)? {
            let rect = rect.intersection(CGRect(origin: .zero, size: size))
            guard !rect.isNull, !rect.isEmpty else { return nil }
            return (
                max(0, Int(floor(rect.minX / 8)))..<min(columns, Int(ceil(rect.maxX / 8))),
                max(0, Int(floor(rect.minY / 8)))..<min(rows, Int(ceil(rect.maxY / 8)))
            )
        }
    }
    static func same(_ first: WorldEntity?, _ second: WorldEntity?) -> Bool {
        guard let first, let second else { return false }
        if let a = EntityIdentity(first.data), let b = EntityIdentity(second.data) { return a == b }
        return first == second
    }
    static func labelRect(at point: CGPoint, textSize: CGSize, size: CGSize, below: Bool = false, excluding exclusions: [CGRect] = []) -> CGRect {
        let width = min(max(1, size.width - 8), textSize.width + 8)
        let height = textSize.height + 4
        let x = min(max(4, point.x - width / 2), max(4, size.width - width - 4))
        let y = below || point.y - 16 - height < 4 ? point.y + 16 : point.y - 16 - height
        func rect(_ x: CGFloat, _ y: CGFloat) -> CGRect {
            CGRect(x: min(max(4, x), max(4, size.width - width - 4)), y: min(max(4, y), max(4, size.height - height - 4)), width: width, height: height)
        }
        let preferred = rect(x, y)
        var candidates = [
            preferred, rect(x, point.y + 16), rect(x, point.y - 16 - height), rect(point.x + 16, point.y - height / 2),
            rect(point.x - 16 - width, point.y - height / 2),
        ]
        for area in exclusions {
            candidates += [rect(x, area.maxY + 4), rect(x, area.minY - height - 4), rect(area.minX - width - 4, y), rect(area.maxX + 4, y)]
        }
        return candidates.first { candidate in !exclusions.contains { $0.intersects(candidate) } } ?? preferred
    }
    static func heightBelowSurface(_ entity: MapEntity, frame: MapFrame) -> Int? {
        guard (frame.geometry?.mode ?? .surface) == .surface, (frame.geometry?.projection ?? .top).depthAxis == 1 else { return nil }
        let unit = frame.coordinates(entity.position)
        guard let surface = frame.terrainHeight(x: unit.x, z: unit.y) else { return nil }
        let feet = entity.entity?.position.y ?? Double(entity.position.y)
        guard feet.isFinite, feet >= Double(Int32.min), feet <= Double(Int32.max) else { return nil }
        return Int(floor(Double(surface) + 1 - feet))
    }
    static func hit(_ point: CGPoint, entities: [MapEntity], region: MapViewRegion, size: CGSize, icons: Bool, selected: WorldEntity? = nil) -> MapEntity? {
        hit(point, markers: visible(entities, region: region, size: size, icons: icons, selected: selected), icons: icons)
    }
    static func hit(_ point: CGPoint, markers: [Marker], icons: Bool) -> MapEntity? {
        let radius = icons ? 12.0 : 7.0
        return
            markers
            .filter { abs($0.point.x - point.x) <= radius && abs($0.point.y - point.y) <= radius }
            .min { hypot($0.point.x - point.x, $0.point.y - point.y) < hypot($1.point.x - point.x, $1.point.y - point.y) }?.entity
    }
    static func visible(_ entities: [MapEntity], region: MapViewRegion, size: CGSize, icons: Bool, selected: WorldEntity? = nil) -> [Marker] {
        visible(entities, size: size, icons: icons, selected: selected) { entity in
            let unit = region.coordinates(entity.position.vector)
            guard unit.x >= 0, unit.x <= 1, unit.y >= 0, unit.y <= 1 else { return nil }
            return CGPoint(x: unit.x * size.width, y: unit.y * size.height)
        }
    }
    static func visible(_ entities: [MapEntity], size: CGSize, icons: Bool, selected: WorldEntity? = nil, project: (MapEntity) -> CGPoint?) -> [Marker] {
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
            result.append(Marker(entity: entity, point: point))
        }
        let selectedIndex = selected.flatMap { selected in entities.firstIndex { same($0.entity, selected) } }
        if let selectedIndex { append(entities[selectedIndex]) }
        for index in entities.indices where index != selectedIndex { append(entities[index]) }
        return result
    }
}
