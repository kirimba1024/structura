import Foundation
import Combine
import CoreGraphics

@MainActor final class MapPlaneSession: ObservableObject {
    struct Content {
        let frame: MapFrame
        let image: CGImage
    }
    let projection: MapProjection
    @Published private(set) var content: Content?
    var frame: MapFrame? { content?.frame }
    var image: CGImage? { content?.image }
    @Published var projects = true
    @Published private(set) var span = 192.0
    @Published private(set) var updating = false
    private var map: WorldMap?
    private var document: WorldDocument?
    private var desired: MapGeometry?
    private var requested: MapGeometry?
    private var demand: UInt64 = 0
    private var ticket: UInt64 = 0
    private var epoch: UInt64 = 0
    private var generation: UInt64 = 0
    private var task: Task<Void,Never>?

    init(_ projection: MapProjection) { self.projection = projection }

    func connect(store: WorldStore,materials: MaterialLibrary,height: WorldHeight,document: WorldDocument,projections: MapProjectionCache = MapProjectionCache()) {
        self.document = document
        let epoch = epoch
        map = WorldMap(store: store,materials: materials,height: height,localPresentation: true,projections: projections) { [weak self] value in
            guard let self,self.epoch == epoch,self.accepts(value),value.isComplete,
                  let image = PixelImage.rgba(value.pixels,width: value.imageWidth,height: value.imageHeight) else { return }
            self.content = Content(frame: value,image: image)
        }
    }

    func update(_ geometry: MapGeometry,force: Bool) {
        guard let document,let map,force || desired != geometry else { return }
        desired = geometry
        demand &+= 1
        guard task == nil else { return }
        updating = true
        let epoch = epoch,generation = generation
        task = Task {
            defer {
                if self.epoch == epoch,self.generation == generation { task = nil; updating = false }
            }
            var rendered: UInt64?
            while self.epoch == epoch,self.generation == generation,!Task.isCancelled,let desired,demand != rendered {
                let current = demand
                let view = await document.snapshot()
                guard self.epoch == epoch,!Task.isCancelled else { return }
                ticket &+= 1
                requested = desired
                await map.update(geometry: desired,view: view,revision: ticket,includeMarkers: false)
                await map.waitUntilIdle()
                rendered = current
            }
        }
    }

    func suspend() {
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

    func retire() -> Task<Void,Never> {
        suspend()
        epoch &+= 1
        let map = map
        self.map = nil
        document = nil
        content = nil
        return Task { await map?.finish() }
    }

    func waitUntilIdle() async { await task?.value }

    func statistics() async -> MapPreparationMetrics? { await map?.statistics() }

    func finish() async {
        suspend()
        await map?.finish()
    }

    func accepts(_ frame: MapFrame) -> Bool {
        guard frame.revision == ticket,frame.geometry == requested,
              let geometry = frame.geometry,let desired else { return false }
        return geometry.projection == desired.projection && geometry.mode == desired.mode
            && geometry.filter == desired.filter && geometry.step == desired.step
            && geometry.startsAtPlane == desired.startsAtPlane
    }

    func zoom(_ factor: Double) {
        guard factor.isFinite,factor > 0 else { return }
        span = min(Double(TerrainRange.blocks*2),max(16,span/factor))
    }

    func region(at position: SIMD3<Double>,height: WorldHeight,aspect: Double) -> MapViewRegion {
        Self.region(at: position,height: height,projection: projection,readyBounds: frame?.geometry?.bounds,
                    occupiedHeight: frame?.occupiedHeight(around: position,span: span),span: span,aspect: aspect)
    }

    static func region(at position: SIMD3<Double>,height: WorldHeight,projection: MapProjection,readyBounds: BlockSelection? = nil,
                       occupiedHeight: WorldHeight? = nil,span: Double = 192,aspect: Double = 1) -> MapViewRegion {
        var center = position
        let horizontal = readyBounds.map { min(span,Double($0.dimensions[projection.horizontalAxis])) } ?? span
        let vertical = horizontal*aspect
        if let occupiedHeight {
            let lower = Double(occupiedHeight.minimum),upper = Double(occupiedHeight.maximum)
            center.y = Double(occupiedHeight.height) <= vertical ? (lower+upper)/2
                : min(upper-vertical/2,max(lower+vertical/2,center.y))
        }
        if vertical >= Double(height.height) { center.y = Double(height.minimum)+Double(height.height)/2 }
        else { center.y = min(Double(height.maximum)-vertical/2,max(Double(height.minimum)+vertical/2,center.y)) }
        if let readyBounds {
            let axis = projection.horizontalAxis
            center[axis] = min(readyBounds.upper.vector[axis]+1-horizontal/2,max(readyBounds.lower.vector[axis]+horizontal/2,center[axis]))
        }
        return MapViewRegion(center: center,span: horizontal,projection: projection,verticalSpan: vertical)
    }

    static func geometry(at position: SIMD3<Double>,height: WorldHeight,projection: MapProjection,projects: Bool = false,span: Double = Double(TerrainRange.blocks*2),plane fixedPlane: Int? = nil) -> MapGeometry {
        let axis = projection.horizontalAxis,depth = projection.depthAxis
        let horizontal = floorDiv(Int(floor(position[axis])),16)*16+8
        let plane = fixedPlane ?? Int(floor(position[depth]))
        let centerDepth = floorDiv(Int(floor(position[depth])),16)*16+8
        var lower = SIMD3<Int>.zero,upper = SIMD3<Int>.zero
        let half = TerrainRange.blocks
        lower[axis] = horizontal-half
        upper[axis] = horizontal+half-1
        lower.y = height.minimum; upper.y = height.maximum-1
        lower[depth] = projects ? centerDepth-TerrainRange.blocks : plane
        upper[depth] = projects ? centerDepth+TerrainRange.blocks-1 : plane
        return MapGeometry(bounds: BlockSelection(
            BlockPosition(x: lower.x,y: lower.y,z: lower.z),BlockPosition(x: upper.x,y: upper.y,z: upper.z)),
            projection: projection,mode: projects ? .projection : .slice,plane: plane,step: max(1,(height.height*2+32+1023)/1024),startsAtPlane: projects)
    }
}
