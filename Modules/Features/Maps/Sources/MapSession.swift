import Assets
import Concurrency
import CoreGraphics
import Document
import Foundation
import MapsCore
import Meshing
import Minecraft
import Observation
import Streaming
import WorldModel
import simd

package enum CreatureMarkers: String, CaseIterable, Codable, Sendable {
    case auto = "Auto"
    case icons = "Icons"
    case dots = "Dots"
    case off = "Off"
    package var title: String {
        switch self {
        case .auto: "Auto"
        case .icons: "Icons"
        case .dots: "Dots"
        case .off: "Off"
        }
    }
}

@Observable @MainActor package final class MapSession {
    package struct Content {
        package let frame: MapFrame
        package let image: CGImage?
        package init(frame: MapFrame, image: CGImage?) {
            self.frame = frame
            self.image = image
        }
    }
    package var radius = 8.0
    package var projection: OrthographicProjection = .top
    package var mode: MapMode = .surface {
        didSet {
            if mode != oldValue, shown { updateLocalMap() }
        }
    }
    package var pinnedCenter: SIMD3<Double>?
    package var slice: Int?
    package var miniCenters: [OrthographicProjection: SIMD3<Double>] = [:]
    package var miniSpans: [OrthographicProjection: Double] = [:]
    var miniFollowOffsets: [OrthographicProjection: SIMD3<Double>] = [:]
    package var isometricTurn = 0
    package var entityFilter = MapEntityFilter()
    package var colorStyle = MapColorStyle() {
        didSet {
            guard oldValue != colorStyle else { return }
            imageRenderer.update(colorStyle)
            local.updateStyle(colorStyle)
            storeSettings()
        }
    }
    package var chunkGrid = false { didSet { storeSettings() } }
    private let imageRenderer = MapImageRenderer()
    package var marker: BlockPosition?
    package private(set) var pointFailure: String?
    package var focused: OrthographicProjection?
    package private(set) var contents: [OrthographicProjection: Content] = [:]
    private var displayedContent: Content?
    package var image: CGImage? { displayedContent?.image }
    package var frame: MapFrame? { displayedContent?.frame }
    package var surfaceFrame: MapFrame? {
        let frame = contents[.top]?.frame
        return frame.flatMap { ($0.geometry?.mode ?? .surface) == .surface ? $0 : nil } ?? miniContent?.frame
    }
    private let local = LocalMapSession()
    package var crossSections: [MapPlaneSession] { local.planes }
    package private(set) var icons: [String: CGImage] = [:]
    private var overview: MapOverview?
    private var worldMap: WorldMap?
    private var mapCenter: ColumnAddress?
    private var mapHeight: Int?
    private var epoch: UInt64 = 0
    private var documentRevision: UInt64 = 0
    private var document: WorldDocument?
    private var structureBounds: BlockSelection?
    private let requests = LatestTask()
    private let picking = LatestTask()
    private let pointPool = WorkPool(name: "Map point", count: 1, priority: .interactive)
    private var worldHeight = WorldHeight.overworld
    private var cameraPosition = SIMD3<Double>.zero
    private var store: WorldStore?
    private var sideVisible = false
    private let persist: @MainActor (MapSettings) -> Void
    private var mapTicket: UInt64 = 0
    private var miniContent: Content?
    private var detailResolution = 1024

    package var shown = false {
        didSet {
            if shown, !oldValue { focused = projection }
            if shown != oldValue { updateLocalMap() }
        }
    }
    package var creatures: CreatureMarkers { didSet { storeSettings() } }
    package var names: Bool { didSet { storeSettings() } }

    package init(settings: MapSettings = MapSettings(), persist: @escaping @MainActor (MapSettings) -> Void = { _ in }) {
        self.persist = persist
        radius = settings.radius
        projection = settings.projection
        mode = settings.mode
        creatures = settings.creatures
        colorStyle = settings.colors
        chunkGrid = settings.grid
        names = settings.names ?? true
        imageRenderer.update(colorStyle)
        local.updateStyle(colorStyle)
    }

    private func storeSettings() {
        persist(MapSettings(radius: radius, projection: projection, mode: mode, creatures: creatures, colors: colorStyle, grid: chunkGrid, names: names))
    }

    package func connect(
        store: WorldStore, materials: MaterialLibrary, height: WorldHeight, document: WorldDocument, bounds: BlockSelection?,
        preservingView: Bool = false, reportIssue: @escaping @MainActor @Sendable (MapIssue) -> Void = { _ in }
    ) async {
        if worldMap != nil {
            epoch &+= 1
            requests.cancel()
            imageRenderer.reset()
            let previous = worldMap
            let local = local.retire()
            await previous?.finish()
            await local.value
            contents = [:]
            miniContent = nil
            displayedContent = nil
            icons = [:]
            mapCenter = nil
            mapHeight = nil
        }
        cancelPicking()
        self.document = document
        self.store = store
        if !preservingView {
            mode = .surface
            projection = .top
            slice = nil
            entityFilter = MapEntityFilter()
            pinnedCenter = bounds.map { ($0.lower.vector + $0.upper.vector) / 2 }
        }
        worldHeight = height
        structureBounds = bounds
        let epoch = epoch
        let view = await document.snapshot()
        guard self.epoch == epoch else { return }
        documentRevision = view.revision
        let projections = MapProjectionCache()
        let map = WorldMap(store: store, materials: materials, height: height, localPresentation: true, projections: projections) { [weak self] value in
            guard let self, self.shown, self.epoch == epoch, value.revision <= self.mapTicket, value.documentRevision == self.documentRevision else { return }
            self.imageRenderer.render(value, key: value.geometry?.projection ?? .top, height: self.mapHeightRange) { [weak self] frame, image, pixels in
                guard let self, self.shown, self.epoch == epoch, frame.revision <= self.mapTicket, frame.documentRevision == self.documentRevision else {
                    return
                }
                self.receive(frame, image: image, pixels: pixels)
            }
        }
        worldMap = map
        overview = await local.connect(
            store: store, materials: materials, height: height, document: document, bounds: bounds, projections: projections,
            reportIssue: { [weak self] issue in
                guard let self, self.epoch == epoch else { return }
                reportIssue(issue)
            },
            changed: { [weak self] in
                self?.request(force: true)
            },
            receive: { [weak self] value, image, pixels in
                guard let self, self.epoch == epoch, value.documentRevision == documentRevision else { return }
                miniContent = Content(frame: value, image: image)
                if !shown { receive(value, image: image, pixels: pixels) }
            })
        if let overview { await map.useOverview(overview) }
    }

    private func receive(_ value: MapFrame, image: CGImage?, pixels: Data) {
        guard value.isComplete else { return }
        let direction = value.geometry?.projection ?? .top
        let content = Content(frame: value, image: image)
        contents[direction] = content
        let mini = !shown && direction == .top && (value.geometry?.mode ?? .surface) == .surface
        if mini { miniContent = content }
        if shown ? direction == projection : mini {
            displayedContent = content
        }
        for (key, icon) in value.icons where icons[key] == nil {
            icons[key] = PixelImage.rgba(Data(icon.pixels), width: icon.width, height: icon.height)
        }
    }

    package func documentChanged(_ change: DocumentChange) async {
        guard change.revision >= documentRevision else { return }
        documentRevision = change.revision
        structureBounds = change.view.extent ?? change.view.initialExtent
        if let overview { await overview.store.updateCartography(view: change.view, affected: change.affected) }
    }

    package func returnToScene() {
        displayedContent = miniContent
        if let miniContent { contents[.top] = miniContent }
    }

    package func retire() -> Task<Void, Never> {
        epoch &+= 1
        imageRenderer.reset()
        cancelPicking()
        requests.cancel()
        let local = local.retire()
        let map = worldMap
        let overview = overview
        worldMap = nil
        self.overview = nil
        document = nil
        store = nil
        documentRevision = 0
        structureBounds = nil
        mapTicket &+= 1
        mapCenter = nil
        mapHeight = nil
        pinnedCenter = nil
        miniCenters = [:]
        miniSpans = [:]
        miniFollowOffsets = [:]
        marker = nil
        slice = nil
        displayedContent = nil
        miniContent = nil
        contents = [:]
        icons = [:]
        focused = nil
        return Task {
            await map?.finish()
            await local.value
            await overview?.stop()
        }
    }

    package func stop() async {
        epoch &+= 1
        imageRenderer.reset()
        cancelPicking()
        requests.cancel()
        await local.finish()
        await worldMap?.stop()

        await overview?.stop()
    }

    package func finish() async {
        await worldMap?.finish()
        await local.finish()
    }
    package func isUpdating(_ projection: OrthographicProjection) -> Bool {
        guard let frame = contents[projection]?.frame else { return true }
        return !frame.isComplete || (mode != .surface && frame.revision != mapTicket)
    }

    package func status(_ projection: OrthographicProjection) -> String? {
        if let pointFailure { return pointFailure }
        let plane = effectivePlane
        let title = mode == .surface ? mode.title : "\(mode == .cave ? "Caves" : mode.title) · \(["X","Y","Z"][projection.depthAxis]) \(plane)"
        let frame = contents[projection]?.frame
        if isUpdating(projection) {
            let count = frame.map { " · \($0.loaded) / \($0.total) chunks" } ?? ""
            let previous =
                frame.flatMap { value -> String? in
                    guard let geometry = value.geometry, geometry.mode == mode, mode != .surface, geometry.plane != plane else { return nil }
                    return " · Showing \(["X","Y","Z"][projection.depthAxis]) \(geometry.plane)"
                } ?? ""
            return "Loading \(title)\(count)\(previous)"
        }
        if mode == .slice, let frame, frame.geometry?.depthRange(isCave: false).isEmpty != true {
            let covered = frame.coveredCellCount
            if covered == 0 { return "\(title) · No map data on this plane" }
            if covered < frame.width * frame.height { return "\(title) · Part of this plane has no map data" }
        }
        if mode != .surface, let frame, frame.depths?.contains(where: { $0 >= 0 }) == false {
            return "\(title) · \(mode == .slice ? "No blocks on this plane" : "No blocks in this area")"
        }
        return nil
    }

    package func acceptsPicking(in frame: MapFrame) -> Bool {
        guard frame.documentRevision == documentRevision else { return false }
        if shown { return frame.revision <= mapTicket }
        if let plane = crossSections.first(where: { $0.projection == frame.geometry?.projection }) { return plane.accepts(frame) }
        return frame.renderID == miniContent?.frame.renderID
    }

    package func exactPosition(in frame: MapFrame, x: Double, z: Double) -> BlockPosition? {
        guard acceptsPicking(in: frame) else { return nil }
        return frame.exactPosition(x: x, z: z)
    }

    package func cachedColumn(_ address: ColumnAddress) async -> ChunkColumn? {
        let epoch = epoch
        let column = await store?.cachedCartographyColumn(address)
        return self.epoch == epoch ? column : nil
    }

    package func cancelPicking() {
        picking.cancel()
        if pointFailure != nil { pointFailure = nil }
    }
    package func waitForPicking() async { await picking.wait() }

    @discardableResult
    package func resolvePoint(
        _ point: BlockPosition, projection: OrthographicProjection, geometry: MapGeometry? = nil,
        completion: @escaping @MainActor (Result<BlockPosition?, Error>) -> Void
    ) -> Bool {
        guard let document else { return false }
        if pointFailure != nil { pointFailure = nil }
        let query: MapPointQuery
        if let geometry {
            guard let fromFrame = MapPointQuery(point: point, frame: geometry) else {
                completion(.success(nil))
                return true
            }
            query = fromFrame
        } else {
            let mode: MapMode = shown ? mode : projection == .top ? .surface : .slice
            let center = shown ? pinnedCenter ?? cameraPosition : cameraPosition
            let plane = shown ? effectivePlane : Int(floor(center[projection.depthAxis]))
            let height = structureBounds.map { WorldHeight(minimum: $0.lower.y, height: $0.dimensions.y) } ?? worldHeight
            query = MapPointQuery(point: point, projection: projection, mode: mode, plane: plane, height: height)
        }
        let epoch = epoch
        let pool = pointPool
        let bounds = query.geometry.rasterDependencies
        picking.start { [weak self] ticket in
            guard let self else { return }
            let view = await document.snapshot()
            let dependencies = view.dependencies(in: bounds)
            var address = bounds.lower.column
            do {
                var point: BlockPosition?
                for segment in query.segments {
                    try Task.checkCancellation()
                    guard let current = segment.geometry.columns.first else { break }
                    address = current
                    guard let column = try await document.column(address, view: view) else { break }
                    let sample = try await pool.run { try segment.sample(column) }
                    guard sample.known else { break }
                    if let hit = sample.point {
                        point = hit
                        break
                    }
                }
                guard await document.matches(dependencies, in: bounds), self.epoch == epoch, picking.accepts(ticket) else { return }
                completion(.success(point))
            } catch is CancellationError {
            } catch {
                guard await document.matches(dependencies, in: bounds), self.epoch == epoch, picking.accepts(ticket) else { return }
                pointFailure = MapIssue(error, at: address)?.description ?? error.localizedDescription
                completion(.failure(error))
            }
        }
        return true
    }

    package func update(position: SIMD3<Double>, sideVisible: Bool, force: Bool = false) {
        if position != cameraPosition, !miniCenters.isEmpty { miniCenters = [:] }
        cameraPosition = position
        self.sideVisible = sideVisible
        updateLocalMap(force: force)
        request(force: force)
    }

    private func updateLocalMap(force: Bool = false) {
        let surfaceVisible = shown ? mode == .surface || mode == .isometric : sideVisible
        local.update(
            position: cameraPosition, height: mapHeightRange, bounds: structureBounds, visible: sideVisible, surfaceVisible: surfaceVisible, force: force)
    }

    private func request(force: Bool = false) {
        guard shown, let document else { return }
        let structureCenter = structureBounds.map { ($0.lower.vector + $0.upper.vector) / 2 }
        let surface = mode == .surface || mode == .isometric
        let position = surface ? structureCenter ?? cameraPosition : cameraPosition
        let center = ColumnAddress(x: Int(floor(position.x / 16)), z: Int(floor(position.z / 16)))
        let height = surface ? 0 : effectivePlane
        guard force || mapCenter != center || mapHeight != height, let worldMap else { return }
        mapCenter = center
        mapHeight = height
        mapTicket += 1
        let ticket = mapTicket
        let radius = min(radius, mode == .surface ? 1_875_000 : (LocalMapGeometry.span / 16 - 1) / 2)
        let slice = mode != .surface ? effectivePlane : nil
        let fixedPlane = self.slice
        let projection = projection
        let mode = surface ? .surface : mode
        storeSettings()
        let epoch = epoch
        let worldHeight = mapHeightRange
        let bounds = structureBounds
        let resolution = detailResolution
        requests.start { [self] request in
            let view = await document.snapshot()
            guard requests.accepts(request), self.epoch == epoch else { return }
            documentRevision = max(documentRevision, view.revision)
            let extent = view.extent ?? view.initialExtent ?? bounds
            let geometry =
                LocalMapGeometry.expanded(
                    at: position, height: worldHeight, bounds: extent, projection: projection, mode: mode, plane: slice, fixedPlane: fixedPlane)
                ?? MapGeometry.viewport(
                    center: position, radius: max(-0.375, radius), projection: projection, mode: mode, plane: slice, worldHeight: worldHeight,
                    documentBounds: extent, resolution: min(1536, max(512, resolution)))
            await worldMap.update(geometry: geometry, view: view, revision: ticket, includeMarkers: true)
        }
    }

    package var mapHeightRange: WorldHeight {
        structureBounds.map { WorldHeight(minimum: $0.lower.y, height: $0.dimensions.y) } ?? worldHeight
    }

    package var isStructureMap: Bool { structureBounds != nil }

    package func projectCrossSection(_ projection: OrthographicProjection, enabled: Bool, region: MapViewRegion) {
        guard region.projection == projection, let plane = crossSections.first(where: { $0.projection == projection }), plane.projects != enabled else {
            return
        }
        miniCenters[projection] = region.center
        miniSpans[projection] = boundedSpan(region.span, projection: projection, mini: true)
        miniFollowOffsets[projection] = region.center - cameraPosition
        plane.projects = enabled
        plane.update(LocalMapGeometry.plane(at: cameraPosition, height: mapHeightRange, projection: projection, projects: enabled), force: true)
    }

    func zoomExtent(_ projection: OrthographicProjection) -> Double {
        guard let bounds = structureBounds else { return LocalMapGeometry.span }
        return Double(max(bounds.dimensions[projection.horizontalAxis], bounds.dimensions[projection.verticalAxis]))
    }

    func boundedSpan(_ span: Double, projection: OrthographicProjection, mini: Bool = false) -> Double {
        MapInteraction.boundedSpan(span, extent: zoomExtent(projection), mini: mini)
    }

    package func zoomCrossSection(_ projection: OrthographicProjection, factor: Double, region: MapViewRegion) {
        guard region.projection == projection, factor.isFinite, factor > 0 else { return }
        let span = boundedSpan(region.span / factor, projection: projection, mini: true)
        guard span != region.span else { return }
        miniCenters[projection] = region.center
        miniSpans[projection] = span
        miniFollowOffsets[projection] = region.center - cameraPosition
    }

    package func canZoomCrossSection(_ projection: OrthographicProjection, factor: Double) -> Bool {
        let span = miniSpan(projection)
        return boundedSpan(span / factor, projection: projection, mini: true) != span
    }

    package func region(_ projection: OrthographicProjection) -> MapViewRegion {
        let span = boundedSpan((radius * 2 + 1) * 16, projection: projection)
        if mode == .isometric { return MapViewRegion(center: pinnedCenter ?? cameraPosition, span: span, projection: .top) }
        if projection.depthAxis != 1, mode == .slice || mode == .projection {
            if let pinnedCenter { return MapViewRegion(center: pinnedCenter, span: span, projection: projection) }
            return MapPlaneSession.region(
                at: pinnedCenter ?? cameraPosition, height: mapHeightRange, projection: projection,
                span: span)
        }
        var center = pinnedCenter ?? cameraPosition
        if pinnedCenter == nil, mode == .surface, let bounds = contents[projection]?.frame.geometry?.bounds {
            for axis in [projection.horizontalAxis, projection.verticalAxis] {
                let lower = bounds.lower.vector[axis]
                let upper = bounds.upper.vector[axis] + 1
                center[axis] = span >= upper - lower ? (lower + upper) / 2 : min(upper - span / 2, max(lower + span / 2, center[axis]))
            }
        }
        return MapViewRegion(center: center, span: span, projection: projection)
    }

    package func region(_ projection: OrthographicProjection, size: CGSize) -> MapViewRegion {
        let base = region(projection)
        let side = min(size.width, size.height)
        guard side.isFinite, side > 0, size.width.isFinite, size.height.isFinite else { return base }
        return MapViewRegion(center: base.center, span: base.span * size.width / side, projection: projection, verticalSpan: base.height * size.height / side)
    }

    package func scroll(
        _ motion: MapScrollMotion, size: CGSize, projection: OrthographicProjection, anchor: SIMD2<Double>, frame: MapFrame? = nil,
        dragOffset: SIMD2<Double> = .zero
    ) {
        guard MapInteraction.valid(point: CGPoint(x: anchor.x, y: anchor.y), size: size),
            (0...1).contains(anchor.x), (0...1).contains(anchor.y)
        else { return }
        if !shown {
            navigateMini(motion, at: cameraPosition, projection: projection, size: size, anchor: anchor, frame: frame, dragOffset: dragOffset)
            return
        }
        if mode == .isometric {
            let region = isometricRegion(size: size)
            switch motion {
            case .pan(let pixels):
                guard pixels.x.isFinite, pixels.y.isFinite else { return }
                pinnedCenter = region.panned(SIMD2(pixels.x / size.width, pixels.y / size.height))
            case .zoom(let scale):
                guard scale.isFinite, scale > 0 else { return }
                let next = zoomedIsometricRegion(size: size, by: scale, at: anchor - dragOffset)
                guard next.span != region.span else { return }
                radius = (next.span / 16 - 1) / 2
                pinnedCenter = next.center
            }
            return
        }
        let region = self.region(projection, size: size)
        switch motion {
        case .pan(let pixels):
            guard pixels.x.isFinite, pixels.y.isFinite else { return }
            pinnedCenter = simd_clamp(
                region.panned(SIMD2(pixels.x / size.width, pixels.y / size.height)),
                SIMD3(repeating: Double(WorldLimits.horizontal.lowerBound)), SIMD3(repeating: Double(WorldLimits.horizontal.upperBound)))
        case .zoom(let scale):
            guard scale.isFinite, scale > 0 else { return }
            let next = zoomedRegion(projection, size: size, by: scale, at: anchor - dragOffset)
            guard next.region.span != region.span else { return }
            radius = (next.span / 16 - 1) / 2
            pinnedCenter = next.region.center
        }
    }

    package func zoomedRegion(_ projection: OrthographicProjection, size: CGSize, by scale: Double, at anchor: SIMD2<Double>) -> (
        region: MapViewRegion, span: Double
    ) {
        let base = region(projection)
        let region = region(projection, size: size)
        guard scale.isFinite, scale > 0, scale != 1 else { return (region, base.span) }
        let expansion = region.span / base.span
        let span = boundedSpan(base.span / scale, projection: projection)
        return (region.zoomed(by: base.span / span, at: anchor, minimumSpan: MapViewRegion.minimumSpan * expansion), span)
    }

    package func zoomedIsometricRegion(size: CGSize, by scale: Double, at anchor: SIMD2<Double>) -> IsometricMapRegion {
        let region = isometricRegion(size: size)
        guard scale.isFinite, scale > 0, scale != 1 else { return region }
        return region.zoomed(by: region.span / boundedSpan(region.span / scale, projection: .top), at: anchor)
    }

    package func pan(_ translation: CGSize, size: CGSize, frame: MapFrame? = nil, projection: OrthographicProjection? = nil) {
        guard MapInteraction.valid(point: CGPoint(x: translation.width, y: translation.height), size: size) else { return }
        let direction = projection ?? frame?.geometry?.projection ?? self.projection
        if shown, mode == .isometric {
            scroll(.pan(SIMD2(translation.width, translation.height)), size: size, projection: direction, anchor: SIMD2(repeating: 0.5))
            return
        }
        if !shown {
            navigateMini(
                .pan(SIMD2(translation.width, translation.height)), at: cameraPosition, projection: direction, size: size, anchor: SIMD2(repeating: 0.5),
                frame: frame)
            return
        }
        let region = self.region(direction, size: size)
        let center = region.panned(SIMD2(translation.width / size.width, translation.height / size.height))
        pinnedCenter = simd_clamp(
            center, SIMD3(repeating: Double(WorldLimits.horizontal.lowerBound)), SIMD3(repeating: Double(WorldLimits.horizontal.upperBound)))
    }

    package func centerOnCamera(_ projection: OrthographicProjection? = nil) {
        if let projection {
            miniCenters.removeValue(forKey: projection)
            miniFollowOffsets[projection] = .zero
        } else {
            pinnedCenter = cameraPosition
        }
    }

    package func isometricRegion(size: CGSize) -> IsometricMapRegion {
        IsometricMapRegion(
            center: pinnedCenter ?? cameraPosition, span: boundedSpan((radius * 2 + 1) * 16, projection: .top), turn: isometricTurn,
            aspect: size.width / max(1, size.height))
    }

    package func fitWorld() {
        guard let frame = contents[projection]?.frame, let bounds = frame.geometry?.bounds else { return }
        pinnedCenter = frame.region.center
        let span = Double(max(bounds.dimensions[projection.horizontalAxis], bounds.dimensions[projection.verticalAxis]))
        radius = (span / 16 - 1) / 2
    }

    package func zoom(_ magnification: Double, projection: OrthographicProjection? = nil, anchor: SIMD2<Double> = SIMD2(repeating: 0.5)) {
        guard shown, magnification.isFinite, magnification > 0 else { return }
        scroll(.zoom(magnification), size: CGSize(width: 1, height: 1), projection: projection ?? self.projection, anchor: anchor)
    }

    package func canZoom(_ magnification: Double) -> Bool {
        guard magnification.isFinite, magnification > 0 else { return false }
        let direction: OrthographicProjection = mode == .isometric ? .top : projection
        let span = region(direction).span
        return boundedSpan(span / magnification, projection: direction) != span
    }

    package func focus(_ projection: OrthographicProjection?) {
        if let projection, projection != .top {
            mode = .projection
            self.projection = projection
        }
        focused = self.projection
        displayedContent = contents[self.projection]
        request(force: true)
    }

    package func selectProjection(_ direction: OrthographicProjection) {
        guard direction != projection, mode == .slice || mode == .projection else { return }
        let center = direction.depthAxis == projection.depthAxis ? region(projection).center : nil
        if direction.depthAxis != projection.depthAxis { slice = nil }
        projection = direction
        focused = direction
        pinnedCenter = center
        cancelPicking()
        request(force: true)
    }

    package var planeDirections: [OrthographicProjection] { mode == .slice ? [.east, .top, .north] : OrthographicProjection.allCases }
    package var planeSelection: OrthographicProjection { planeDirections.first { $0.depthAxis == projection.depthAxis } ?? projection }

    package func flipSlice() {
        guard mode == .slice, let opposite = OrthographicProjection.allCases.first(where: { $0.depthAxis == projection.depthAxis && $0 != projection }) else {
            return
        }
        projection = opposite
        focused = opposite
        cancelPicking()
        request(force: true)
    }

    package var effectivePlane: Int { slice ?? Int(floor(cameraPosition[projection.depthAxis])) }

    package var planeRange: ClosedRange<Int> {
        projection.depthAxis == 1 ? WorldLimits.height.lowerBound...(WorldLimits.height.upperBound - 1) : WorldLimits.horizontal
    }

    package func setPlane(_ value: Int?) {
        let range = planeRange
        slice = value.map { max(range.lowerBound, min(range.upperBound, $0)) }
        cancelPicking()
        request(force: true)
    }

    package func chooseMode(_ mode: MapMode) {
        cancelPicking()
        let previous = self.mode
        let center = previous == .slice || previous == .projection ? region(projection).center : nil
        self.mode = mode
        if mode == .slice || mode == .projection {
            if previous != .slice && previous != .projection {
                projection = .north
                radius = (miniSpan(crossSections[0].projection) / 16 - 1) / 2
                slice = nil
            }
            pinnedCenter = center
        } else {
            if mode != .surface { pinnedCenter = cameraPosition }
            projection = .top
        }
        focused = projection
        request(force: true)
    }

    package func visibleEntities(_ frame: MapFrame, including extra: MapEntity? = nil) -> [MapEntity] {
        let entities: [MapEntity]
        if let extra, frame.geometry?.containsMarker(at: extra.position) ?? true {
            entities = [extra] + frame.entities
        } else {
            entities = frame.entities
        }
        guard shown, !entityFilter.isAll else { return entities }
        return entities.filter { entityFilter.matches($0.entity?.id) }
    }

    package func setDetailResolution(_ value: Int) {
        let value = min(1536, max(512, value))
        guard shown, value != detailResolution else { return }
        detailResolution = value
    }

    package func waitUntilIdle() async {
        await overview?.waitUntilIdle()
        await overview?.waitForHistoryNotice()
        for _ in 0..<8 {
            let ticket = mapTicket
            await requests.wait()
            await worldMap?.waitUntilIdle()
            await local.waitUntilIdle()
            await imageRenderer.waitUntilIdle()
            if mapTicket == ticket { return }
        }
    }

    package func surfaceStatistics() async -> (builds: Int, hits: Int, entries: Int, bytes: Int)? { await worldMap?.surfaceStatistics }

    package func diagnostics() async throws -> Data {
        var value = await local.statistics()
        value.expanded = await worldMap?.statistics()
        return try JSONEncoder().encode(value)
    }

}
