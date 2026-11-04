import Assets
import Combine
import CoreGraphics
import Document
import Foundation
import MapsCore
import Meshing
import Streaming
import WorldModel

@MainActor package final class MapPlaneSession: ObservableObject {
    package struct Content {
        package let frame: MapFrame
        package let image: CGImage
        package init(frame: MapFrame, image: CGImage) {
            self.frame = frame
            self.image = image
        }
    }
    package let projection: MapProjection
    @Published package private(set) var content: Content?
    package var frame: MapFrame? { content?.frame }
    package var image: CGImage? { content?.image }
    @Published package var projects = true
    @Published package private(set) var span = 192.0
    @Published package private(set) var updating = false
    private var map: WorldMap?
    private var document: WorldDocument?
    private var desired: MapGeometry?
    private var requested: MapGeometry?
    private var demand: UInt64 = 0
    private var ticket: UInt64 = 0
    private var epoch: UInt64 = 0
    private var generation: UInt64 = 0
    private var task: Task<Void, Never>?

    package init(_ projection: MapProjection) { self.projection = projection }

    package func connect(
        store: WorldStore, materials: MaterialLibrary, height: WorldHeight, document: WorldDocument, projections: MapProjectionCache = MapProjectionCache()
    ) {
        self.document = document
        let epoch = epoch
        map = WorldMap(store: store, materials: materials, height: height, localPresentation: true, projections: projections) { [weak self] value in
            guard let self, self.epoch == epoch, self.accepts(value), value.isComplete,
                let image = PixelImage.rgba(value.pixels, width: value.imageWidth, height: value.imageHeight)
            else { return }
            self.content = Content(frame: value, image: image)
        }
    }

    package func update(_ geometry: MapGeometry, force: Bool) {
        guard let document, let map, force || desired != geometry else { return }
        desired = geometry
        demand &+= 1
        guard task == nil else { return }
        updating = true
        let epoch = epoch
        let generation = generation
        task = Task {
            defer {
                if self.epoch == epoch, self.generation == generation {
                    task = nil
                    updating = false
                }
            }
            var rendered: UInt64?
            while self.epoch == epoch, self.generation == generation, !Task.isCancelled, let desired, demand != rendered {
                let current = demand
                let view = await document.snapshot()
                guard self.epoch == epoch, !Task.isCancelled else { return }
                ticket &+= 1
                requested = desired
                await map.update(geometry: desired, view: view, revision: ticket, includeMarkers: false)
                await map.waitUntilIdle()
                rendered = current
            }
        }
    }

    package func suspend() {
        guard task != nil || desired != nil else { return }
        generation &+= 1
        ticket &+= 1
        task?.cancel()
        task = nil
        desired = nil
        requested = nil
        updating = false
        if let map {
            let ticket = ticket
            Task { await map.invalidate(revision: ticket) }
        }
    }

    package func retire() -> Task<Void, Never> {
        suspend()
        epoch &+= 1
        let map = map
        self.map = nil
        document = nil
        content = nil
        return Task { await map?.finish() }
    }

    package func waitUntilIdle() async { await task?.value }

    package func statistics() async -> MapPreparationMetrics? { await map?.statistics() }

    package func finish() async {
        suspend()
        await map?.finish()
    }

    package func accepts(_ frame: MapFrame) -> Bool {
        guard frame.revision == ticket, frame.geometry == requested,
            let geometry = frame.geometry, let desired
        else { return false }
        return geometry.projection == desired.projection && geometry.mode == desired.mode
            && geometry.step == desired.step
            && geometry.startsAtPlane == desired.startsAtPlane
    }

    package func zoom(_ factor: Double) {
        guard factor.isFinite, factor > 0 else { return }
        let next = max(16, span / factor)
        if next.isFinite { span = next }
    }

    package func region(at position: SIMD3<Double>, height: WorldHeight, aspect: Double) -> MapViewRegion {
        Self.region(
            at: position, height: height, projection: projection, readyBounds: frame?.geometry?.bounds,
            occupiedHeight: frame?.occupiedHeight(around: position, span: span), span: span, aspect: aspect)
    }

    package static func region(
        at position: SIMD3<Double>, height: WorldHeight, projection: MapProjection, readyBounds: BlockSelection? = nil,
        occupiedHeight: WorldHeight? = nil, span: Double = 192, aspect: Double = 1
    ) -> MapViewRegion {
        var center = position
        let horizontal = readyBounds.map { min(span, Double($0.dimensions[projection.horizontalAxis])) } ?? span
        let vertical = horizontal * aspect
        if let occupiedHeight {
            let lower = Double(occupiedHeight.minimum)
            let upper = Double(occupiedHeight.maximum)
            center.y =
                Double(occupiedHeight.height) <= vertical
                ? (lower + upper) / 2
                : min(upper - vertical / 2, max(lower + vertical / 2, center.y))
        }
        if vertical >= Double(height.height) {
            center.y = Double(height.minimum) + Double(height.height) / 2
        } else {
            center.y = min(Double(height.maximum) - vertical / 2, max(Double(height.minimum) + vertical / 2, center.y))
        }
        if let readyBounds {
            let axis = projection.horizontalAxis
            center[axis] = min(readyBounds.upper.vector[axis] + 1 - horizontal / 2, max(readyBounds.lower.vector[axis] + horizontal / 2, center[axis]))
        }
        return MapViewRegion(center: center, span: horizontal, projection: projection, verticalSpan: vertical)
    }

}
