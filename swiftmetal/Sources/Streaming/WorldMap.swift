import Foundation
import QuartzCore

struct MapFrame: Sendable {
    let origin: ColumnAddress
    let width: Int
    let pixels: Data
    let loaded: Int
    let total: Int
    func position(x: Double,z: Double) -> BlockPosition {
        BlockPosition(x: origin.x*16+Int(floor(x*Double(width))),y: 0,z: origin.z*16+Int(floor(z*Double(width))))
    }
}

actor WorldMap {
    private struct Key: Hashable { let address: ColumnAddress; let slice: Int?; let digest: Data? }
    private struct Entry { let tile: MapTile; var touched: UInt64 }
    private let store: WorldStore
    private let materials: MaterialLibrary
    private let compute = WorkPool(name: "Map preparation",count: 1)
    private let publish: @MainActor @Sendable (MapFrame) -> Void
    private var entries: [Key: Entry] = [:]
    private var task: Task<Void,Never>?
    private var ticket: UInt64 = 0
    private var clock: UInt64 = 0

    init(store: WorldStore,materials: MaterialLibrary,publish: @escaping @MainActor @Sendable (MapFrame) -> Void) {
        self.store = store; self.materials = materials; self.publish = publish
    }

    func update(center: ColumnAddress,radius: Int,slice: Int?,view: DocumentView,revision: UInt64) {
        guard revision > ticket else { return }
        task?.cancel(); ticket = revision
        task = Task { await build(center: center,radius: min(16,max(2,radius)),slice: slice,view: view,ticket: revision) }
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
                    if let source = try await store.read(address) {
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
                await publish(MapFrame(origin: origin,width: width,pixels: Data(pixels),loaded: loaded,total: points.count))
            }
        }
    }
}
