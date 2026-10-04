import Foundation

extension MapOverview {
    func exactProjection(_ geometry: MapGeometry,points: [ColumnAddress],view: DocumentView,revision: UInt64) async -> MapFrame? {
        var pixels = Data(count: geometry.width*geometry.height*4)
        var depths = [Int32](repeating: -1,count: geometry.width*geometry.height)
        let available = Set(points)
        var known = Data((0..<depths.count).map { i in
            available.contains(geometry.position(x: i%geometry.width,y: i/geometry.width,depth: geometry.planeDepth).column) ? UInt8(0) : 255
        })
        var failed = false
        for start in stride(from: 0,to: points.count,by: 32) {
            guard !Task.isCancelled else { return nil }
            let addresses = Array(points[start..<min(start+32,points.count)])
            let read = await readProjectionColumns(addresses,view: view)
            failed = failed || read.failed
            let materials = materials
            guard let tile = try? await compute.runCancellable({ check in
                var raster = try MapProjectionRaster.build(geometry,columns: read.columns,materials: materials,check: check)
                for i in 0..<geometry.width*geometry.height {
                    let point = geometry.position(x: i%geometry.width,y: i/geometry.width,depth: geometry.planeDepth)
                    if read.empty.contains(point.column) { raster.known?[i] = 255 }
                }
                return raster
            }),!Task.isCancelled else { return nil }
            guard let mask = tile.known else { return nil }
            pixels.withUnsafeMutableBytes { target in
                tile.pixels.withUnsafeBytes { source in
                    for i in depths.indices where mask[i] != 0 {
                        target.storeBytes(of: source.loadUnaligned(fromByteOffset: i*4,as: UInt32.self),toByteOffset: i*4,as: UInt32.self)
                        depths[i] = tile.depths[i]
                        known[i] = 255
                    }
                }
            }
        }
        return MapFrame(origin: geometry.bounds.lower.column,width: geometry.width,pixels: pixels,
            loaded: points.count,total: points.count,revision: revision,geometry: geometry,depths: depths,
            isComplete: !failed,isApproximate: geometry.step > 1,known: known,
            coverage: MapCoverage.rectangles(known,width: geometry.width,height: geometry.height),documentRevision: view.revision)
    }

    private func readProjectionColumns(_ addresses: [ColumnAddress],view: DocumentView) async -> ProjectionColumns {
        let store = store
        return await withTaskGroup(of: (ColumnAddress,ChunkColumn?,Bool).self) { group in
            var result = ProjectionColumns(),next = 0
            func enqueue() {
                guard next < addresses.count else { return }
                let address = addresses[next]
                next += 1
                group.addTask {
                    do { return (address,try await store.read(address) ?? view.created[address],true) }
                    catch { return (address,nil,false) }
                }
            }
            for _ in 0..<min(4,addresses.count) { enqueue() }
            while let (address,column,readable) = await group.next() {
                guard !Task.isCancelled else { group.cancelAll(); break }
                if let column { result.columns[address] = view.column(column) }
                else if readable { result.empty.insert(address) }
                else { result.failed = true }
                enqueue()
            }
            return result
        }
    }
}

private struct ProjectionColumns: Sendable {
    var columns: [ColumnAddress: ChunkColumn] = [:]
    var empty: Set<ColumnAddress> = []
    var failed = false
}
