import Foundation
import QuartzCore

struct MapFrame: Sendable {
    let origin: ColumnAddress
    let width: Int
    let pixels: Data
    let loaded: Int
    let total: Int
    var revision: UInt64 = 0
    var geometry: MapGeometry? = nil
    var depths: [Int16]? = nil
    var entities: [MapEntity] = []
    var icons: [String: EntityIcon] = [:]
    var pixelScale = 1
    var imageWidth: Int { width*pixelScale }
    var imageHeight: Int { height*pixelScale }
    var height: Int { geometry?.height ?? width }
    func position(x: Double,z: Double) -> BlockPosition {
        if let geometry {
            let x = min(width-1,max(0,Int(x*Double(width)))),y = min(height-1,max(0,Int(z*Double(height))))
            let depth = depths?[x+y*width] ?? -1
            if depth >= 0 { return geometry.position(x: x,y: y,depth: Int(depth)) }
            let offset = geometry.plane-geometry.low[geometry.projection.depthAxis]
            return geometry.position(x: x,y: y,depth: geometry.projection.reverseDepth ? geometry.depth-1-offset : offset)
        }
        return BlockPosition(x: origin.x*16+Int(floor(x*Double(width))),y: 0,z: origin.z*16+Int(floor(z*Double(width))))
    }
    func coordinates(_ point: BlockPosition) -> SIMD2<Double> {
        if let geometry {
            let p = geometry.coordinate(point)
            return SIMD2((Double(p.x)+0.5)/Double(width),(Double(p.y)+0.5)/Double(height))
        }
        return SIMD2(Double(point.x-origin.x*16)/Double(width),Double(point.z-origin.z*16)/Double(height))
    }
}

struct MapEntity: Sendable {
    let name: String
    let position: BlockPosition
    var icon: String? = nil
}

actor WorldMap {
    private struct Key: Hashable { let address: ColumnAddress; let slice: Int?; let digest: Data? }
    private struct Entry { let tile: MapTile; var touched: UInt64 }
    private let store: WorldStore
    private let materials: MaterialLibrary
    private let height: WorldHeight
    private let compute = WorkPool(name: "Map preparation",count: 1)
    private let publish: @MainActor @Sendable (MapFrame) -> Void
    private var entries: [Key: Entry] = [:]
    private var icons: [String: EntityIcon?] = [:]
    private var task: Task<Void,Never>?
    private var ticket: UInt64 = 0
    private var clock: UInt64 = 0

    init(store: WorldStore,materials: MaterialLibrary,height: WorldHeight = .overworld,publish: @escaping @MainActor @Sendable (MapFrame) -> Void) {
        self.store = store; self.materials = materials; self.height = height; self.publish = publish
    }

    func update(center: ColumnAddress,radius: Int,slice: Int?,view: DocumentView,revision: UInt64,projection: MapProjection = .top,mode: MapMode = .surface,verticalCenter: Int = 64,documentBounds: BlockSelection? = nil,position: SIMD3<Double>? = nil,detailed: Bool = false) {
        guard revision > ticket else { return }
        task?.cancel(); ticket = revision
        let radius = min(16,max(1,radius))
        if detailed || projection != .top || mode != .surface || documentBounds != nil {
            let low = center.offset(-radius,-radius),high = center.offset(radius,radius)
            let half = (radius*2+1)*8
            let y0 = projection.depthAxis == 1 ? height.minimum : max(height.minimum,min(height.maximum-1,verticalCenter)-half)
            let y1 = projection.depthAxis == 1 ? height.maximum-1 : min(height.maximum-1,max(height.minimum,verticalCenter)+half-1)
            var bounds = BlockSelection(BlockPosition(x: low.x*16,y: y0,z: low.z*16),BlockPosition(x: high.x*16+15,y: y1,z: high.z*16+15))
            if let documentBounds {
                let h = projection.horizontalAxis,v = projection.verticalAxis,d = projection.depthAxis
                let extent = documentBounds.dimensions,half = min(256,max(2,max(extent[h],extent[v])*radius/16))
                let center = position ?? (documentBounds.lower.vector+documentBounds.upper.vector)/2
                var lower = SIMD3(documentBounds.lower.x,documentBounds.lower.y,documentBounds.lower.z)
                var upper = SIMD3(documentBounds.upper.x,documentBounds.upper.y,documentBounds.upper.z)
                for axis in [h,v] { lower[axis] = Int(floor(center[axis]))-half; upper[axis] = lower[axis]+half*2-1 }
                lower[d] = [documentBounds.lower.x,documentBounds.lower.y,documentBounds.lower.z][d]
                upper[d] = [documentBounds.upper.x,documentBounds.upper.y,documentBounds.upper.z][d]
                bounds = BlockSelection(BlockPosition(x: lower.x,y: lower.y,z: lower.z),BlockPosition(x: upper.x,y: upper.y,z: upper.z))
            }
            let plane = slice ?? [center.x*16+8,verticalCenter,center.z*16+8][projection.depthAxis]
            let geometry = MapGeometry(bounds: bounds,projection: projection,mode: mode,plane: plane)
            task = Task { await projected(geometry,view: view,ticket: revision) }
        } else { task = Task { await build(center: center,radius: radius,slice: slice,view: view,ticket: revision) } }
    }

    private func projected(_ geometry: MapGeometry,view: DocumentView,ticket: UInt64) async {
        var columns: [ColumnAddress: ChunkColumn] = [:]
        let points = geometry.bounds.columns
        for address in points {
            guard !Task.isCancelled,ticket == self.ticket else { return }
            if let source = (try? await store.read(address)) ?? view.created[address] { columns[address] = view.column(source) }
        }
        let captured = columns,materials = materials
        guard let result = try? await compute.run({ MapProjectionRaster.build(geometry,columns: captured,materials: materials) }),
              !Task.isCancelled,ticket == self.ticket else { return }
        let scale = max(geometry.width,geometry.height) <= 128 ? 8 : 1
        let pixels = scale == 1 ? result.pixels : (try? await compute.run { try MapTextureRaster.build(result,geometry: geometry,columns: captured,materials: materials,scale: scale) }) ?? result.pixels
        guard !Task.isCancelled,ticket == self.ticket else { return }
        let (markers,images) = await markers(columns.keys.sorted().flatMap { columns[$0]!.entities },geometry: geometry)
        guard !Task.isCancelled,ticket == self.ticket else { return }
        await publish(MapFrame(origin: geometry.bounds.lower.column,width: geometry.width,pixels: pixels,loaded: points.count,total: points.count,revision: ticket,geometry: geometry,
                               depths: result.depths,entities: markers,icons: images,pixelScale: pixels.count == result.pixels.count ? 1 : scale))
    }

    private func markers(_ entities: [WorldEntity],geometry: MapGeometry) async -> ([MapEntity],[String: EntityIcon]) {
        let axis = geometry.projection.depthAxis,range = geometry.mode == .slice ? 1 : geometry.mode == .surface ? Int.max : 16
        var chosen: [(WorldEntity,BlockPosition)] = []
        for entity in entities where !["minecraft:marker","minecraft:area_effect_cloud"].contains(entity.id) {
            let p = BlockPosition(x: Int(floor(entity.position.x)),y: Int(floor(entity.position.y)),z: Int(floor(entity.position.z)))
            guard geometry.bounds.contains(p),range == Int.max || abs([p.x,p.y,p.z][axis]-geometry.plane) <= range else { continue }
            chosen.append((entity,p)); if chosen.count == 4096 { break }
        }
        guard let models = materials.objects else { return (chosen.map { MapEntity(name: ObjectNames.label($0.0),position: $0.1) },[:]) }
        let keys = chosen.map { EntityIcons.key($0.0,models: models) }
        var missing: [String: WorldEntity] = [:]
        for (key,item) in zip(keys,chosen) { if let key,icons[key] == nil,missing[key] == nil { missing[key] = item.0 } }
        if !missing.isEmpty {
            let requested = missing
            let made = (try? await compute.run { requested.mapValues { EntityIcons.icon($0,models: models) } }) ?? [:]
            if icons.count+made.count > 512 { icons.removeAll() }
            icons.merge(made) { _,new in new }
        }
        var images: [String: EntityIcon] = [:]
        let result = zip(keys,chosen).map { key,item -> MapEntity in
            guard let key,let icon = icons[key] ?? nil else { return MapEntity(name: ObjectNames.label(item.0),position: item.1) }
            images[key] = icon
            return MapEntity(name: ObjectNames.label(item.0),position: item.1,icon: key)
        }
        return (result,images)
    }

    func finish() async { ticket += 1; task?.cancel(); await task?.value }

    private func build(center: ColumnAddress,radius: Int,slice: Int?,view: DocumentView,ticket: UInt64) async {
        let origin = center.offset(-radius,-radius), width = (radius*2+1)*16
        var pixels = [UInt8](repeating: 0,count: width*width*4), loaded = 0, lastPublish = 0.0
        for i in 0..<(width*width) {
            let value: UInt8 = ((i%width)/8+(i/width)/8)%2 == 0 ? 205 : 214
            pixels[i*4] = value; pixels[i*4+1] = value; pixels[i*4+2] = value; pixels[i*4+3] = 255
        }
        let points = (-radius...radius).flatMap { z in (-radius...radius).map { center.offset($0,z) } }.sorted {
            let a = $0.x-center.x, b = $0.z-center.z, c = $1.x-center.x, d = $1.z-center.z
            return a*a+b*b < c*c+d*d
        }
        for address in points {
            guard !Task.isCancelled,ticket == self.ticket else { return }
            let key = Key(address: address,slice: slice,digest: view.digests[address])
            clock += 1
            let tile: MapTile?
            if var entry = entries[key] { tile = entry.tile; entry.touched = clock; entries[key] = entry }
            else {
                do {
                    if let source = try await store.read(address) ?? view.created[address] {
                        let column = view.column(source), materials = materials
                        let computed = try await compute.run { MapRaster.build(column,materials: materials,slice: slice) }
                        tile = computed; entries[key] = Entry(tile: computed,touched: clock)
                        while entries.count > 2048, let oldest = entries.min(by: { $0.value.touched < $1.value.touched }) { entries[oldest.key] = nil }
                    } else { tile = nil }
                } catch { tile = nil }
            }
            guard !Task.isCancelled,ticket == self.ticket else { return }
            if let tile {
                let dx = (address.x-origin.x)*16, dz = (address.z-origin.z)*16
                for z in 0..<16 { for x in 0..<16 {
                    let source = (x+z*16)*4, destination = (dx+x+(dz+z)*width)*4
                    if tile.pixels[source+3] > 0 { for channel in 0..<4 { pixels[destination+channel] = tile.pixels[source+channel] } }
                } }
            }
            loaded += 1
            let now = CACurrentMediaTime()
            if now-lastPublish >= 0.1 || loaded == points.count {
                lastPublish = now
                await publish(MapFrame(origin: origin,width: width,pixels: Data(pixels),loaded: loaded,total: points.count,revision: ticket))
            }
        }
    }
}
