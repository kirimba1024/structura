import Assets
import Combine
import Concurrency
import CoreGraphics
import Document
import Foundation
import MapsCore
import Meshing
import Streaming
import WorldModel

@MainActor package final class LocalMapSession {
    package init() {}

    package let planes = [MapPlaneSession(.north), MapPlaneSession(.east)]
    private var document: WorldDocument?
    private var store: WorldStore?
    private var overview: MapOverview?
    private var surface: WorldMap?
    private let images = MapImageRenderer()
    private var position = SIMD3<Double>.zero
    private var height = WorldHeight.overworld
    private var bounds: BlockSelection?
    private var visible = false
    private var surfaceVisible = false
    private var desired: MapGeometry?
    private var ticket: UInt64 = 0
    private var epoch: UInt64 = 0
    private let requests = LatestTask()

    package func updateStyle(_ style: MapColorStyle) { images.update(style) }

    package func connect(
        store: WorldStore, materials: MaterialLibrary, height: WorldHeight, document: WorldDocument, bounds: BlockSelection?,
        projections: MapProjectionCache, reportIssue: @escaping @MainActor @Sendable (MapIssue) -> Void = { _ in }, changed: @escaping @MainActor () -> Void,
        receive: @escaping @MainActor (MapFrame, CGImage?, Data) -> Void
    ) async -> MapOverview {
        self.store = store
        self.document = document
        self.height = height
        self.bounds = bounds
        let epoch = epoch
        surface = WorldMap(store: store, materials: materials, height: height, localPresentation: true, projections: projections) { [weak self] frame in
            guard let self, self.epoch == epoch, frame.isComplete else { return }
            self.images.render(frame, key: .top, height: self.height) { [weak self] frame, image, pixels in
                guard let self, self.epoch == epoch else { return }
                receive(frame, image, pixels)
            }
        }
        for plane in planes { plane.connect(store: store, materials: materials, height: height, document: document, projections: projections) }
        let overview = MapOverview(store: store, materials: materials) { [weak self] in
            guard let self, self.epoch == epoch else { return }
            self.update(
                position: self.position, height: self.height, bounds: self.bounds, visible: self.visible, surfaceVisible: self.surfaceVisible, force: true)
            changed()
        }
        self.overview = overview
        await store.configureCartography(materials: materials, history: overview, view: await document.snapshot(), reportIssue: reportIssue)
        await surface?.useOverview(overview)
        return overview
    }

    package func update(position: SIMD3<Double>, height: WorldHeight, bounds: BlockSelection?, visible: Bool, surfaceVisible: Bool, force: Bool) {
        let visibilityChanged = self.surfaceVisible != surfaceVisible
        self.position = position
        self.height = height
        self.bounds = bounds
        self.visible = visible
        self.surfaceVisible = surfaceVisible
        for plane in planes {
            if visible {
                plane.update(LocalMapGeometry.plane(at: position, height: height, projection: plane.projection, projects: plane.projects), force: force)
            } else {
                plane.suspend()
            }
        }
        let center = bounds.map { ($0.lower.vector + $0.upper.vector) / 2 } ?? position
        let geometry = LocalMapGeometry.surface(at: center, height: height, bounds: bounds)
        guard let document, let store, let overview, let surface, force || desired != geometry || visibilityChanged else { return }
        desired = geometry
        ticket &+= 1
        let ticket = ticket
        let epoch = epoch
        requests.start { [weak self] request in
            let address = ColumnAddress(x: Int(floor(position.x / 16)), z: Int(floor(position.z / 16)))
            await overview.setVisibleSurface(surfaceVisible ? geometry.bounds : nil)
            await store.setCartographyCenter(address)
            let view = await document.snapshot()
            guard let self, self.epoch == epoch, requests.accepts(request) else { return }
            await surface.update(geometry: geometry, view: view, revision: ticket, includeMarkers: true)
        }
    }

    package func waitUntilIdle() async {
        await requests.wait()
        await overview?.waitUntilIdle()
        await overview?.waitForHistoryNotice()
        await requests.wait()
        await surface?.waitUntilIdle()
        for plane in planes { await plane.waitUntilIdle() }
        await images.waitUntilIdle()
    }

    package func statistics() async -> MapDiagnostics {
        var value = MapDiagnostics()
        value.surface = await surface?.statistics()
        value.north = await planes[0].statistics()
        value.east = await planes[1].statistics()
        value.history = await overview?.statistics()
        if let store {
            let sources = await store.cartographyStatistics()
            let volumes = await store.cartographyVolumeStatistics()
            value.retainedSources = sources.sources
            value.retainedSourceBytes = sources.bytes
            value.volumeDecodes = sources.decodes
            value.volumeEntries = volumes.entries
            value.volumeBytes = volumes.bytes
            value.volumeHits = volumes.hits
        }
        return value
    }

    package func retire() -> Task<Void, Never> {
        epoch &+= 1
        requests.cancel()
        images.reset()
        desired = nil
        let surface = surface
        let overview = overview
        let planes = planes.map { $0.retire() }
        self.surface = nil
        self.overview = nil
        document = nil
        store = nil
        return Task {
            await surface?.finish()
            for plane in planes { await plane.value }
            await overview?.stop()
        }
    }

    package func finish() async {
        await requests.wait()
        await surface?.finish()
        for plane in planes { await plane.finish() }
    }
}
