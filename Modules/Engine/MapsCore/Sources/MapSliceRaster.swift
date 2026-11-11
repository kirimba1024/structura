import Assets
import Foundation
import Meshing
import Voxel
import WorldModel

package enum MapSliceRaster {
    package static func build(
        _ geometry: MapGeometry, columns: [ColumnAddress: ChunkColumn], materials: MaterialLibrary,
        check: @Sendable () throws -> Void
    ) throws -> ProjectedMap {
        var pixels = [UInt32](repeating: 0, count: geometry.width * geometry.height)
        var depths = [Int32](repeating: -1, count: pixels.count)
        var known = Data(count: pixels.count)
        let depth = geometry.planeDepth
        guard depth >= 0, depth < geometry.depth else {
            return ProjectedMap(pixels: pixels.withUnsafeBytes { Data($0) }, depths: depths, known: known)
        }
        var colors: [BlockState: UInt32] = [:]
        for address in geometry.columns {
            try check()
            guard let column = columns[address] else { continue }
            let palettes = column.sections.mapValues { page in
                page.palette.map { state -> UInt32 in
                    guard !state.isAir && !state.isOmitted else { return 0 }
                    if let value = colors[state] { return value }
                    let c = materials.averageColor(for: state, face: geometry.projection.face)
                    let value = UInt32(c.x) | UInt32(c.y) << 8 | UInt32(c.z) << 16 | 0xff00_0000
                    colors[state] = value
                    return value
                }
            }
            let first = geometry.coordinate(BlockPosition(x: address.x * 16, y: 0, z: address.z * 16)).x
            let last = geometry.coordinate(BlockPosition(x: address.x * 16 + 15, y: 0, z: address.z * 16 + 15)).x
            let lower = max(0, min(first, last))
            let upper = min(geometry.width - 1, max(first, last))
            guard lower <= upper else { continue }
            for y in 0..<geometry.height {
                try check()
                let point = geometry.position(x: lower, y: y, depth: depth)
                let page = column.sections[point.section]
                let palette = palettes[point.section]
                for x in lower...upper {
                    let point = geometry.position(x: x, y: y, depth: depth)
                    guard point.column == address else { continue }
                    let pixel = x + y * geometry.width
                    known[pixel] = 255
                    guard let page, let palette else { continue }
                    let offset = (point.x & 15) + (point.z & 15) * 16 + (point.y & 15) * 256
                    let id = Int(page.indices[offset])
                    if page.palette[id].isOmitted { known[pixel] = 0 }
                    let color = palette[id]
                    pixels[pixel] = color
                    if color != 0 { depths[pixel] = Int32(depth) }
                }
            }
        }
        return ProjectedMap(pixels: pixels.withUnsafeBytes { Data($0) }, depths: depths, known: known)
    }
}
