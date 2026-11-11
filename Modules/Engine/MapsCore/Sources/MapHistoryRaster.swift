import Assets
import Foundation
import Meshing
import Minecraft
import WorldModel

package enum MapHistoryRaster {
    package static func build(
        _ tiles: [MapOverviewColumn], geometry: MapGeometry, materials: MaterialLibrary,
        check: @Sendable () throws -> Void, nativeTextures: Bool = false, cache: MapTileCache = MapTileCache()
    ) throws -> MapFrame {
        let count = geometry.width * geometry.height
        let scale = !nativeTextures && geometry.step == 1 ? [16, 8, 4, 2, 1].first { max(geometry.width, geometry.height) * $0 <= 1536 } ?? 1 : 1
        let imageWidth = geometry.width * scale
        var pixels = Data(count: count * scale * scale * 4)
        var known = Data(count: count)
        var depths = [Int32](repeating: -1, count: count)
        var terrainHeights = geometry.step == 1 ? [Int32](repeating: .min, count: count) : nil
        var sums = geometry.step > 1 ? [SIMD4<UInt64>](repeating: .zero, count: count) : []
        var weights = geometry.step > 1 ? [UInt32](repeating: 0, count: count) : []
        var textures: [MapTileKey: RasterImage] = [:]
        var builder = MapTextureBuilder(cache: cache, projection: .top, materials: materials)
        var indices = nativeTextures ? [UInt16](repeating: 0, count: count) : []
        for tile in tiles {
            try check()
            guard let colors = tile.surface, let heights = tile.heights else { continue }
            let tileIndices = nativeTextures && !materials.textures.isEmpty ? try tile.samples?.textureIndices(&builder) : nil
            for row in 0..<16 {
                for x in 0..<16 {
                    let point = BlockPosition(x: tile.address.x * 16 + x, y: 0, z: tile.address.z * 16 + row)
                    guard point.x >= geometry.low.x, point.x <= geometry.high.x, point.z >= geometry.low.z, point.z <= geometry.high.z else { continue }
                    let position = geometry.coordinate(point)
                    let target = position.x + position.y * geometry.width
                    let source = x + row * 16
                    if tile.known?[source] == 0 { continue }
                    known[target] = 255
                    if let ground = tile.terrainHeights, ground.indices.contains(source) { terrainHeights?[target] = ground[source] }
                    if heights[source] != Int32.min { depths[target] = max(depths[target], Int32(geometry.high.y) - heights[source]) }
                    let color = colors[source]
                    if let tileIndices, tileIndices.indices.contains(source) {
                        indices[target] = tileIndices[source]
                    }
                    if geometry.step > 1 {
                        sums[target] &+= SIMD4(UInt64(color & 255), UInt64(color >> 8 & 255), UInt64(color >> 16 & 255), UInt64(color >> 24))
                        weights[target] &+= 1
                    } else if scale > 1, !materials.textures.isEmpty, let samples = tile.samples, samples.indices.contains(source) {
                        let sample = samples[source]
                        var composite = [Float](repeating: 0, count: scale * scale * 4)
                        for state in sample.states {
                            let key = MapTileKey(state: state, biome: sample.biome)
                            let image: RasterImage
                            if let ready = textures[key] {
                                image = ready
                            } else {
                                let value = BlockClipboard(
                                    dataVersion: MinecraftTarget.dataVersion, size: SIMD3(repeating: 1), palette: [state], indices: [0], objects: [])
                                image =
                                    (try? OrthographicRaster.tile(
                                        SurfaceMesh.build(value, materials: materials, biome: sample.biome), materials: materials, projection: .top, side: scale
                                    ))
                                    ?? RasterImage(
                                        width: scale, height: scale,
                                        pixels: (0..<scale * scale).flatMap { _ in (0..<4).map { UInt8(truncatingIfNeeded: color >> ($0 * 8)) } })
                                if textures.count >= 2048 { textures.removeAll(keepingCapacity: true) }
                                textures[key] = image
                            }
                            for i in stride(from: 0, to: composite.count, by: 4) {
                                let alpha = Float(image.pixels[i + 3]) / 255
                                let remaining = 1 - composite[i + 3]
                                for channel in 0..<3 { composite[i + channel] += Float(image.pixels[i + channel]) * alpha * remaining }
                                composite[i + 3] += alpha * remaining
                            }
                        }
                        for py in 0..<scale {
                            for px in 0..<scale {
                                let destination = (position.x * scale + px + (position.y * scale + py) * imageWidth) * 4
                                let index = (px + py * scale) * 4
                                let alpha = composite[index + 3]
                                if alpha > 0 {
                                    for channel in 0..<3 {
                                        pixels[destination + channel] = UInt8(clamping: Int((composite[index + channel] / alpha).rounded()))
                                    }
                                    pixels[destination + 3] = UInt8(clamping: Int((alpha * 255).rounded()))
                                }
                            }
                        }
                    } else {
                        for py in 0..<scale {
                            for px in 0..<scale {
                                let index = (position.x * scale + px + (position.y * scale + py) * imageWidth) * 4
                                for channel in 0..<4 { pixels[index + channel] = UInt8(truncatingIfNeeded: color >> (channel * 8)) }
                            }
                        }
                    }
                }
            }
        }
        if geometry.step > 1 {
            for i in weights.indices where weights[i] > 0 {
                for channel in 0..<4 { pixels[i * 4 + channel] = UInt8(clamping: Int(sums[i][channel] / UInt64(weights[i]))) }
            }
        }
        return MapFrame(
            origin: geometry.bounds.lower.column, width: geometry.width, pixels: pixels, loaded: tiles.count, total: tiles.count,
            geometry: geometry, depths: depths, terrainHeights: terrainHeights, isApproximate: geometry.step > 1,
            textures: nativeTextures && !builder.tiles.isEmpty ? MapTextureGrid(indices: indices, tiles: builder.tiles) : nil,
            pixelScale: scale, known: known, coverage: MapCoverage.rectangles(known, width: geometry.width, height: geometry.height))
    }
}
