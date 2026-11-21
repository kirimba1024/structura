import Foundation
import Meshing
import WorldModel

package struct MapRasterTile: Sendable {
    package let rect: MapPixelRect
    package let identity: UUID
}

package struct MapRasterLayout: Sendable {
    package let geometry: MapGeometry
    package let paletteID: UUID
    package let tiles: [MapRasterTile]

    func changedRegions(from previous: Self?) -> [MapPixelRect]? {
        guard let previous, previous.geometry == geometry, previous.tiles.map(\.rect) == tiles.map(\.rect) else { return nil }
        return zip(tiles, previous.tiles).compactMap { $0.identity == $1.identity ? nil : $0.rect }
    }
}

package struct MapRasterProduct: Sendable {
    package let identity: UUID
    package let raster: ProjectedMap
    package let textures: MapTextureGrid?
    package let layout: MapRasterLayout?
    package var byteCount: Int {
        raster.pixels.count + raster.depths.count * 4 + (raster.terrainHeights?.count ?? 0) * 4 + (raster.known?.count ?? 0)
            + (raster.unknownDepths?.count ?? 0) * 8 + (textures?.byteCount ?? 0) + (layout?.tiles.count ?? 0) * 64
    }
    package init(raster: ProjectedMap, textures: MapTextureGrid?, layout: MapRasterLayout? = nil, identity: UUID = UUID()) {
        self.identity = identity
        self.raster = raster
        self.textures = textures
        self.layout = layout
    }
}

package enum MapRasterAssembly {
    package static func build(
        _ parts: [(MapGeometry, MapRasterProduct)], geometry: MapGeometry, previous: MapRasterProduct? = nil,
        check: @Sendable () throws -> Void
    ) throws -> MapRasterProduct {
        try check()
        let count = geometry.width * geometry.height
        let visible = parts.compactMap { part, product -> (MapGeometry, MapRasterProduct, MapPixelRect)? in
            let offset = geometry.coordinate(part.position(x: 0, y: 0, depth: 0))
            let x = max(0, offset.x)
            let y = max(0, offset.y)
            let width = min(geometry.width, offset.x + part.width) - x
            let height = min(geometry.height, offset.y + part.height) - y
            return width > 0 && height > 0 ? (part, product, MapPixelRect(x: x, y: y, width: width, height: height)) : nil
        }
        let versioned = visible.map { MapRasterTile(rect: $0.2, identity: $0.1.identity) }
        let textured = visible.contains { $0.1.textures != nil }
        let seed = previous.flatMap { previous in
            previous.layout?.geometry == geometry && previous.layout?.tiles.map(\.rect) == versioned.map(\.rect)
                && (previous.textures != nil) == textured ? previous : nil
        }
        let changed = MapRasterLayout(geometry: geometry, paletteID: UUID(), tiles: versioned).changedRegions(from: seed?.layout).map(Set.init)
        if changed?.isEmpty == true, let seed { return seed }
        var pixels = seed?.raster.pixels ?? Data(count: count * 4)
        var known = seed?.raster.known ?? Data(count: count)
        var depths = seed?.raster.depths ?? [Int32](repeating: -1, count: count)
        let tracksUnknown = visible.contains { $0.1.raster.unknownDepths != nil }
        var unknownDepths: [SIMD2<Int32>]?
        if tracksUnknown {
            if let previous = seed?.raster.unknownDepths {
                unknownDepths = previous
            } else if let seed {
                unknownDepths = (0..<count).map { SIMD2(repeating: seed.raster.known?[$0] == 0 ? -2 : -1) }
            } else {
                unknownDepths = [SIMD2<Int32>](repeating: SIMD2(repeating: -2), count: count)
            }
        }
        var terrainHeights =
            seed?.raster.terrainHeights
            ?? (geometry.mode == .surface && geometry.projection == .top ? [Int32](repeating: .min, count: count) : nil)
        var indices = textured ? seed?.textures?.indices ?? [UInt16](repeating: 0, count: count) : nil
        var tiles = seed?.textures?.tiles ?? []
        var identities = Dictionary(uniqueKeysWithValues: tiles.enumerated().map { (Data($0.element.pixels), UInt16($0.offset + 1)) })
        for (part, product, rect) in visible {
            try check()
            if let changed, !changed.contains(rect) { continue }
            let offset = geometry.coordinate(part.position(x: 0, y: 0, depth: 0))
            let x0 = max(0, offset.x)
            let x1 = min(geometry.width, offset.x + part.width)
            let y0 = max(0, offset.y)
            let y1 = min(geometry.height, offset.y + part.height)
            guard x0 < x1, y0 < y1 else { continue }
            var mapping: [UInt16] = [0]
            for tile in product.textures?.tiles ?? [] {
                let bytes = Data(tile.pixels)
                if let id = identities[bytes] {
                    mapping.append(id)
                } else if tiles.count < 16384 {
                    tiles.append(tile)
                    let id = UInt16(tiles.count)
                    identities[bytes] = id
                    mapping.append(id)
                } else {
                    if seed != nil { return try build(parts, geometry: geometry, check: check) }
                    mapping.append(0)
                }
            }
            let copy = MapRasterCopy(rect: rect, offset: offset, sourceWidth: part.width, targetWidth: geometry.width)
            copy.replace(product.raster.pixels, in: &pixels, stride: 4)
            copy.replace(product.raster.depths, in: &depths)
            if let source = product.raster.unknownDepths {
                copy.replace(source, in: &unknownDepths!)
            } else if unknownDepths != nil {
                for y in y0..<y1 {
                    for x in x0..<x1 {
                        let source = x - offset.x + (y - offset.y) * part.width
                        let target = x + y * geometry.width
                        let value = SIMD2<Int32>(repeating: product.raster.known?[source] == 0 ? -2 : -1)
                        if unknownDepths?[target] != value { unknownDepths?[target] = value }
                    }
                }
            }
            if let heights = product.raster.terrainHeights {
                if terrainHeights != nil, heights.count >= part.width * part.height {
                    copy.replace(heights, in: &terrainHeights!)
                } else {
                    for y in y0..<y1 {
                        for x in x0..<x1 {
                            let source = x - offset.x + (y - offset.y) * part.width
                            if heights.indices.contains(source), terrainHeights?[x + y * geometry.width] != heights[source] {
                                terrainHeights?[x + y * geometry.width] = heights[source]
                            }
                        }
                    }
                }
            } else if terrainHeights != nil {
                for y in y0..<y1 {
                    for x in x0..<x1 where terrainHeights?[x + y * geometry.width] != .min { terrainHeights?[x + y * geometry.width] = .min }
                }
            }
            if let source = product.raster.known {
                copy.replace(source, in: &known, stride: 1)
            } else {
                for y in y0..<y1 {
                    for x in x0..<x1 where known[x + y * geometry.width] != 255 { known[x + y * geometry.width] = 255 }
                }
            }
            if let texture = product.textures {
                for y in y0..<y1 {
                    let from = x0 - offset.x + (y - offset.y) * part.width
                    let to = x0 + y * geometry.width
                    for x in 0..<(x1 - x0) {
                        let value = mapping[Int(texture.indices[from + x])]
                        if indices?[to + x] != value { indices?[to + x] = value }
                    }
                }
            } else if indices != nil {
                for y in y0..<y1 {
                    for x in x0..<x1 where indices?[x + y * geometry.width] != 0 { indices?[x + y * geometry.width] = 0 }
                }
            }
        }
        try check()
        return MapRasterProduct(
            raster: ProjectedMap(pixels: pixels, depths: depths, known: known, unknownDepths: unknownDepths, terrainHeights: terrainHeights),
            textures: tiles.isEmpty ? nil : MapTextureGrid(indices: indices!, tiles: tiles),
            layout: MapRasterLayout(geometry: geometry, paletteID: seed?.layout?.paletteID ?? UUID(), tiles: versioned))
    }
}
