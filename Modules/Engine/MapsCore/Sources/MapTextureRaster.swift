import Assets
import Formats
import Foundation
import Meshing
import WorldModel

package enum MapTextureRaster {
    package static func build(
        _ map: ProjectedMap, geometry: MapGeometry, columns: [ColumnAddress: ChunkColumn], materials: MaterialLibrary, scale: Int,
        check: @Sendable () throws -> Void = {}
    ) throws -> Data {
        let width = geometry.width * scale
        let height = geometry.height * scale
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        var tiles: [String: RasterImage] = [:]
        for y in 0..<geometry.height {
            try check()
            try Task.checkCancellation()
            for x in 0..<geometry.width {
                let index = x + y * geometry.width
                let start = Int(map.depths[index])
                guard start >= 0 else { continue }
                var color = [Float](repeating: 0, count: geometry.mode == .slice ? 0 : scale * scale * 4)
                let end = geometry.mode == .slice ? start + 1 : geometry.depth
                for depth in start..<end {
                    let point = geometry.position(x: x, y: y, depth: depth)
                    guard let column = columns[point.column] else { break }
                    let state = column.sections[point.section]?.state(point.x & 15, point.y & 15, point.z & 15) ?? BlockState.air
                    if state.isOmitted { break }
                    if state.isAir { continue }
                    let object = column.blockEntities.first { $0.position == point }?.moved(to: BlockPosition.zero)
                    let biome = column.biomes?[point.section]?.name(point.x, point.y, point.z) ?? "minecraft:plains"
                    let key = state.identifier + biome + (try object.map { try SNBT.encode($0.data) } ?? "")
                    let tile: RasterImage
                    if let cached = tiles[key] {
                        tile = cached
                    } else {
                        let value = BlockClipboard(
                            dataVersion: column.dataVersion, size: SIMD3(repeating: 1), palette: [state], indices: [0], objects: object.map { [$0] } ?? [])
                        tile = try OrthographicRaster.tile(
                            SurfaceMesh.build(value, materials: materials, biome: biome), materials: materials, projection: geometry.projection, side: scale)
                        if tiles.count >= 2048 { tiles.removeAll(keepingCapacity: true) }
                        tiles[key] = tile
                    }
                    if geometry.mode == .slice {
                        for py in 0..<scale {
                            for px in 0..<scale {
                                let target = (x * scale + px + (y * scale + py) * width) * 4
                                let source = (px + py * scale) * 4
                                if tile.pixels[source + 3] > 0 {
                                    for channel in 0..<4 { pixels[target + channel] = tile.pixels[source + channel] }
                                }
                            }
                        }
                        break
                    }
                    var covered = true
                    for i in stride(from: 0, to: color.count, by: 4) {
                        let remaining = 1 - color[i + 3]
                        let alpha = Float(tile.pixels[i + 3]) / 255
                        for channel in 0..<3 { color[i + channel] += RasterColor.linear(tile.pixels[i + channel]) * alpha * remaining }
                        color[i + 3] += alpha * remaining
                        if (color[i + 3] * 255).rounded() < 255 { covered = false }
                    }
                    if covered { break }
                }
                if geometry.mode == .slice { continue }
                for py in 0..<scale {
                    for px in 0..<scale {
                        let target = ((x * scale + px) + (y * scale + py) * width) * 4
                        let source = (px + py * scale) * 4
                        let alpha = color[source + 3]
                        if alpha > 0 {
                            for channel in 0..<3 { pixels[target + channel] = RasterColor.encoded(color[source + channel] / alpha) }
                            pixels[target + 3] = UInt8(clamping: Int((alpha * 255).rounded()))
                        }
                    }
                }
            }
        }
        return Data(pixels)
    }
}
