import Foundation

enum MapOverviewProjection {
    static func depthStep(_ geometry: MapGeometry) -> Int { max(4, (geometry.depth + 95) / 96) }

    static func columns(_ geometry: MapGeometry) -> Set<ColumnAddress> {
        let projection = geometry.projection
        func coordinates(_ axis: Int) -> [Int] {
            if axis == projection.depthAxis {
                if geometry.mode == .slice { return [geometry.plane] }
                return stride(from: 0, to: geometry.depth, by: depthStep(geometry)).map { depth in
                    let p = geometry.position(x: 0, y: 0, depth: depth)
                    return [p.x, p.y, p.z][axis]
                }
            }
            let count = axis == projection.horizontalAxis ? geometry.width : geometry.height
            return (0..<count).map { pixel in
                let p = geometry.position(
                    x: axis == projection.horizontalAxis ? pixel : 0, y: axis == projection.verticalAxis ? pixel : 0,
                    depth: 0)
                return [p.x, p.y, p.z][axis]
            }
        }
        let xs = coordinates(0)
        let zs = coordinates(2)
        return Set(xs.flatMap { x in zs.map { z in ColumnAddress(x: floorDiv(x, 16), z: floorDiv(z, 16)) } })
    }

    static func build(
        _ geometry: MapGeometry, columns: [ColumnAddress: MapOverviewColumn], check: @Sendable () throws -> Void
    ) throws -> ProjectedMap {
        var pixels = [UInt32](repeating: 0, count: geometry.width * geometry.height)
        var depths = [Int32](repeating: -1, count: pixels.count)
        func color(_ p: BlockPosition) -> UInt32? {
            guard let column = columns[p.column] else { return nil }
            return column.sections[p.section]?[(p.x & 15) / 4 + (p.z & 15) / 4 * 4 + (p.y & 15) / 4 * 16] ?? 0
        }
        let planeDepth = geometry.planeDepth
        let steps =
            geometry.mode == .slice ? [planeDepth] : Array(stride(from: 0, to: geometry.depth, by: depthStep(geometry)))
        for y in 0..<geometry.height {
            try check()
            for x in 0..<geometry.width {
                var cave = geometry.mode == .cave
                var foundAir = false
                for depth in steps where depth >= 0 && depth < geometry.depth {
                    let point = geometry.position(x: x, y: y, depth: depth)
                    guard let value = color(point) else { continue }
                    if geometry.mode == .auto, depth < planeDepth {
                        if value != 0 { cave = true }
                        continue
                    }
                    if (cave || geometry.mode == .cutaway) && depth < planeDepth { continue }
                    if value == 0 {
                        foundAir = true
                        continue
                    }
                    if cave && !foundAir { continue }
                    let pixel = x + y * geometry.width
                    pixels[pixel] = value
                    depths[pixel] = Int32(depth)
                    break
                }
            }
        }
        return ProjectedMap(pixels: pixels.withUnsafeBytes { Data($0) }, depths: depths)
    }
}
