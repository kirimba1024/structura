import Foundation
import Meshing
import RenderStyle
import WorldModel

package struct MapImagePatch: Sendable {
    package let rect: MapPixelRect
    package let pixels: Data
    package init(rect: MapPixelRect, pixels: Data) {
        self.rect = rect
        self.pixels = pixels
    }
}

package struct MapTextureUpdate: Sendable {
    package let previousID: UUID?
    package let renderID: UUID
    package let imageSize: SIMD2<Int>
    package let gridSize: SIMD2<Int>
    package let atlasRows: Int
    package let replaceColors: Bool
    package let replaceIndices: Bool
    package let replaceAtlas: Bool
    package let colors: [MapImagePatch]
    package let indices: [MapImagePatch]
    package let atlas: [MapImagePatch]

    package var byteCount: Int {
        let colorBytes = colors.reduce(0) { $0 + $1.pixels.count }
        let indexBytes = indices.reduce(0) { $0 + $1.pixels.count }
        let atlasBytes = atlas.reduce(0) { $0 + $1.pixels.count }
        return colorBytes + indexBytes + atlasBytes
    }
    package init(
        previousID: UUID?, renderID: UUID, imageSize: SIMD2<Int>, gridSize: SIMD2<Int>, atlasRows: Int, replaceColors: Bool, replaceIndices: Bool,
        replaceAtlas: Bool, colors: [MapImagePatch], indices: [MapImagePatch], atlas: [MapImagePatch]
    ) {
        self.previousID = previousID
        self.renderID = renderID
        self.imageSize = imageSize
        self.gridSize = gridSize
        self.atlasRows = atlasRows
        self.replaceColors = replaceColors
        self.replaceIndices = replaceIndices
        self.replaceAtlas = replaceAtlas
        self.colors = colors
        self.indices = indices
        self.atlas = atlas
    }
}

package struct MapTextureState: Sendable {
    package private(set) var renderID: UUID?
    private var imageSize = SIMD2<Int>.zero
    private var gridSize = SIMD2<Int>.zero
    private var colors = Data()
    private var indices = Data()
    private var tileIDs: [Data: UInt16] = [:]
    private var tiles: [Data] = []
    private var atlasRows = 0
    private var rasterLayout: MapRasterLayout?
    private let tileLimit: Int

    package init(tileLimit: Int = 16384) { self.tileLimit = min(16384, max(1, tileLimit)) }

    package mutating func update(_ frame: MapFrame, check: @Sendable () throws -> Void = {}) throws -> MapTextureUpdate {
        let gridSize = SIMD2(frame.width, frame.height)
        let scale = frame.pixelScale
        guard gridSize.x > 0, gridSize.y > 0, scale > 0,
            gridSize.x <= Int.max / scale, gridSize.y <= Int.max / scale, scale <= Int.max / 16
        else {
            throw WorldError.invalid("Invalid map image dimensions")
        }
        let imageSize = gridSize &* scale
        guard imageSize.x <= Int.max / 4 / imageSize.y, frame.pixels.count == imageSize.x * imageSize.y * 4,
            frame.textures == nil || frame.textures?.indices.count == gridSize.x * gridSize.y,
            frame.known == nil || frame.known?.count == gridSize.x * gridSize.y
        else {
            throw WorldError.invalid("Map image dimensions do not match its data")
        }
        try check()
        let images = try (frame.textures?.tiles ?? []).map { tile -> Data in
            guard tile.width == 16, tile.height == 16, tile.pixels.count == 1024 else {
                throw WorldError.invalid("Map texture dimensions do not match its data")
            }
            return Data(tile.pixels)
        }
        var tileIDs = self.tileIDs
        var tiles = self.tiles
        var resetAtlas = atlasRows == 0
        if tiles.count + Set(images.lazy.filter { tileIDs[$0] == nil }).count > tileLimit {
            tileIDs.removeAll(keepingCapacity: true)
            tiles.removeAll(keepingCapacity: true)
            resetAtlas = true
        }
        var added: [Int] = []
        var mapping: [UInt16] = [0]
        for image in images {
            try check()
            if let id = tileIDs[image] {
                mapping.append(id)
                continue
            }
            guard tiles.count < tileLimit else { throw WorldError.invalid("Map texture atlas is full") }
            added.append(tiles.count)
            tiles.append(image)
            let id = UInt16(tiles.count)
            tileIDs[image] = id
            mapping.append(id)
        }
        let regions =
            frame.pixelScale == 1 && self.gridSize == gridSize && self.imageSize == imageSize
            ? frame.rasterLayout?.changedRegions(from: rasterLayout) : nil
        let indexRegions = !resetAtlas && frame.rasterLayout?.paletteID == rasterLayout?.paletteID ? regions : nil
        let nextIndices: Data
        if let grid = frame.textures, frame.known == nil, indexRegions == nil, mapping.enumerated().allSatisfy({ $0.offset == Int($0.element) }) {
            guard grid.indices.allSatisfy({ Int($0) < mapping.count }) else { throw WorldError.invalid("Map texture index is unavailable") }
            nextIndices = grid.indices.withUnsafeBytes { Data($0) }
        } else {
            var values = indexRegions == nil ? Data(count: gridSize.x * gridSize.y * 2) : indices
            if indexRegions?.isEmpty != true {
                try values.withUnsafeMutableBytes { bytes in
                    let destination = bytes.bindMemory(to: UInt16.self)
                    for rect in indexRegions ?? [MapPixelRect(x: 0, y: 0, width: gridSize.x, height: gridSize.y)] {
                        try MapRasterChanges.validate(rect, size: gridSize)
                        for row in rect.y..<rect.y + rect.height {
                            try check()
                            for x in rect.x..<rect.x + rect.width {
                                let i = x + row * gridSize.x
                                let id = Int(frame.textures?.indices[i] ?? 0)
                                guard mapping.indices.contains(id) else { throw WorldError.invalid("Map texture index is unavailable") }
                                destination[i] = frame.known?[i] == 0 ? UInt16(RenderMapUnknownIndex) : mapping[id]
                            }
                        }
                    }
                }
            }
            nextIndices = values
        }
        var rows = 1
        while rows * 128 < tiles.count { rows *= 2 }
        resetAtlas = resetAtlas || rows != atlasRows
        let replaceColors = self.imageSize != imageSize
        let replaceIndices = self.gridSize != gridSize
        let offset = tileOffset(frame.geometry)
        let colorPatches = try MapRasterChanges.patches(
            frame.pixels, previous: replaceColors ? nil : colors,
            size: imageSize, bytesPerPixel: 4, tileSize: 16 * frame.pixelScale, tileOffset: offset &* frame.pixelScale, regions: regions, check: check)
        let indexPatches = try MapRasterChanges.patches(
            nextIndices, previous: replaceIndices ? nil : indices,
            size: gridSize, bytesPerPixel: 2, tileSize: 16, tileOffset: offset, regions: indexRegions, check: check)
        let atlasPatches = (resetAtlas ? Array(tiles.indices) : added).map { i in
            MapImagePatch(rect: MapPixelRect(x: i % 128 * 16, y: i / 128 * 16, width: 16, height: 16), pixels: tiles[i])
        }
        let update = MapTextureUpdate(
            previousID: renderID, renderID: frame.renderID, imageSize: imageSize, gridSize: gridSize,
            atlasRows: rows, replaceColors: replaceColors, replaceIndices: replaceIndices, replaceAtlas: resetAtlas,
            colors: colorPatches, indices: indexPatches, atlas: atlasPatches)
        try check()
        self.imageSize = imageSize
        self.gridSize = gridSize
        colors = frame.pixels
        indices = nextIndices
        self.tileIDs = tileIDs
        self.tiles = tiles
        atlasRows = rows
        rasterLayout = frame.rasterLayout
        renderID = frame.renderID
        return update
    }

    private func tileOffset(_ geometry: MapGeometry?) -> SIMD2<Int> {
        guard let geometry, geometry.step == 1 else { return .zero }
        let first = geometry.position(x: 0, y: 0, depth: 0)
        let axes = [first.x, first.y, first.z]
        let x = axes[geometry.projection.horizontalAxis] & 15
        let y = axes[geometry.projection.verticalAxis] & 15
        return SIMD2(geometry.projection.reverseHorizontal ? 15 - x : x, geometry.projection.reverseVertical ? 15 - y : y)
    }
}

package enum MapRasterChanges {
    static func validate(_ rect: MapPixelRect, size: SIMD2<Int>) throws {
        guard rect.x >= 0, rect.y >= 0, rect.width > 0, rect.height > 0,
            rect.x <= size.x, rect.width <= size.x - rect.x, rect.y <= size.y, rect.height <= size.y - rect.y
        else { throw WorldError.invalid("Invalid map update region") }
    }

    package static func patches(
        _ pixels: Data, previous: Data?, size: SIMD2<Int>, bytesPerPixel: Int, tileSize: Int, tileOffset: SIMD2<Int>,
        regions: [MapPixelRect]? = nil,
        check: @Sendable () throws -> Void
    ) throws -> [MapImagePatch] {
        guard size.x > 0, size.y > 0, bytesPerPixel > 0, size.x <= Int.max / bytesPerPixel / size.y,
            pixels.count == size.x * size.y * bytesPerPixel, tileSize > 0, tileSize <= Int.max - max(size.x, size.y),
            tileOffset.x >= 0, tileOffset.x < tileSize, tileOffset.y >= 0, tileOffset.y < tileSize
        else {
            throw WorldError.invalid("Invalid map raster dimensions or tile bounds")
        }
        try check()
        guard let previous, previous.count == pixels.count else {
            return [MapImagePatch(rect: MapPixelRect(x: 0, y: 0, width: size.x, height: size.y), pixels: pixels)]
        }
        let stride = size.x * bytesPerPixel
        let rects = try pixels.withUnsafeBytes { current in
            try previous.withUnsafeBytes { old -> [MapPixelRect] in
                var rects: [MapPixelRect] = []
                if let regions {
                    for rect in regions {
                        try check()
                        try validate(rect, size: size)
                        let offset = rect.y * stride + rect.x * bytesPerPixel
                        if (0..<rect.height).contains(where: { row in
                            memcmp(current.baseAddress! + offset + row * stride, old.baseAddress! + offset + row * stride, rect.width * bytesPerPixel) != 0
                        }) {
                            rects.append(rect)
                        }
                    }
                    return rects
                }
                for top in Swift.stride(from: -tileOffset.y, to: size.y, by: tileSize) {
                    try check()
                    let y = max(0, top)
                    let height = min(top + tileSize, size.y) - y
                    var run: MapPixelRect?
                    for left in Swift.stride(from: -tileOffset.x, to: size.x, by: tileSize) {
                        let x = max(0, left)
                        let width = min(left + tileSize, size.x) - x
                        let offset = y * stride + x * bytesPerPixel
                        let changed = (0..<height).contains { row in
                            memcmp(current.baseAddress! + offset + row * stride, old.baseAddress! + offset + row * stride, width * bytesPerPixel) != 0
                        }
                        if changed {
                            if let prior = run {
                                run = MapPixelRect(x: prior.x, y: y, width: prior.width + width, height: height)
                            } else {
                                run = MapPixelRect(x: x, y: y, width: width, height: height)
                            }
                        } else if let prior = run {
                            rects.append(prior)
                            run = nil
                        }
                    }
                    if let run { rects.append(run) }
                }
                return rects
            }
        }
        let merged = try coalesced(rects, check: check)
        return try pixels.withUnsafeBytes { bytes in
            try merged.map { rect in
                try check()
                var data = Data(capacity: rect.width * rect.height * bytesPerPixel)
                for row in rect.y..<rect.y + rect.height {
                    let start = row * stride + rect.x * bytesPerPixel
                    data.append(contentsOf: bytes[start..<start + rect.width * bytesPerPixel])
                }
                return MapImagePatch(rect: rect, pixels: data)
            }
        }
    }

    private static func coalesced(_ rects: [MapPixelRect], check: @Sendable () throws -> Void) throws -> [MapPixelRect] {
        guard rects.count > 1 else { return rects }
        try check()
        let sorted = rects.sorted { ($0.y, $0.height, $0.x) < ($1.y, $1.height, $1.x) }
        var runs: [MapPixelRect] = []
        for rect in sorted {
            try check()
            if let prior = runs.last, prior.y == rect.y, prior.height == rect.height, prior.x + prior.width == rect.x {
                runs[runs.count - 1] = MapPixelRect(x: prior.x, y: prior.y, width: prior.width + rect.width, height: rect.height)
            } else {
                runs.append(rect)
            }
        }
        var result: [MapPixelRect] = []
        var columns: [SIMD2<Int>: Int] = [:]
        for rect in runs {
            try check()
            let key = SIMD2(rect.x, rect.width)
            if let index = columns[key], result[index].y + result[index].height == rect.y {
                result[index].height += rect.height
            } else {
                columns[key] = result.count
                result.append(rect)
            }
        }
        return result
    }
}
