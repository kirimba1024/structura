import Assets
import Foundation
import Meshing
import Voxel
import WorldModel

package enum MapSideProjectionRaster {
    package struct Seed: Sendable {
        package let geometry: MapGeometry
        package let raster: ProjectedMap
        package let knownPixelsOnly: Bool
        package init(geometry: MapGeometry, raster: ProjectedMap, knownPixelsOnly: Bool = false) {
            self.geometry = geometry
            self.raster = raster
            self.knownPixelsOnly = knownPixelsOnly
        }
    }

    private struct Ray {
        let pixel: Int
        let offset: Int
        let end: Int
        let empty: Range<Int>

        func start(in segment: Segment) -> Int? {
            var start = segment.depth
            if empty.contains(start) { start = empty.upperBound }
            return start < min(end, segment.depth + segment.count) ? start : nil
        }
    }

    private struct Segment {
        let column: Int
        let local: Int
        let depth: Int
        let count: Int
    }

    package static func build(
        _ geometry: MapGeometry, columns: [ColumnAddress: ChunkColumn], materials: MaterialLibrary,
        seed: Seed? = nil, check: @Sendable () throws -> Void
    ) throws -> ProjectedMap {
        let direction = geometry.projection
        let axis = direction.depthAxis
        let stride = axis == 0 ? 1 : 16
        let increment = direction.reverseDepth ? -stride : stride
        var pixels = [UInt32](repeating: 0, count: geometry.width * geometry.height)
        var depths = [Int32](repeating: -1, count: pixels.count)
        var known = Data(repeating: 255, count: pixels.count)
        var unknown = [SIMD2<Int32>](repeating: SIMD2(repeating: -1), count: pixels.count)
        var freshUnknown = seed == nil ? [] : unknown
        func recordUnknown(_ pixel: Int, from first: Int, through last: Int) {
            known[pixel] = 0
            if unknown[pixel].x != -2 { unknown[pixel].x = unknown[pixel].x < 0 ? Int32(first) : min(unknown[pixel].x, Int32(first)) }
            if unknown[pixel].y != -2 { unknown[pixel].y = max(unknown[pixel].y, Int32(last)) }
            if !freshUnknown.isEmpty {
                freshUnknown[pixel].x = freshUnknown[pixel].x < 0 ? Int32(first) : min(freshUnknown[pixel].x, Int32(first))
                freshUnknown[pixel].y = max(freshUnknown[pixel].y, Int32(last))
            }
        }
        func finish(_ ray: Ray, at depth: Int, color: UInt32) {
            pixels[ray.pixel] = color
            depths[ray.pixel] = Int32(depth)
            if depth < ray.empty.lowerBound, !freshUnknown.isEmpty {
                unknown[ray.pixel] = freshUnknown[ray.pixel]
                known[ray.pixel] = unknown[ray.pixel].x >= 0 ? 0 : 255
            }
        }
        let horizontal = Dictionary(grouping: 0..<geometry.width) {
            Int(floor(geometry.position(x: $0, y: 0, depth: 0).vector[direction.horizontalAxis] / 16))
        }
        let vertical = Dictionary(grouping: 0..<geometry.height) {
            geometry.position(x: 0, y: $0, depth: 0).section
        }
        let range = geometry.depthRange(isCave: false)
        if range.isEmpty { return ProjectedMap(pixels: pixels.withUnsafeBytes { Data($0) }, depths: depths, known: Data(repeating: 0, count: pixels.count)) }
        let shift = seed.map { geometry.coordinate($0.geometry.position(x: 0, y: 0, depth: 0)).z } ?? 0
        let previousRange = seed?.geometry.depthRange(isCave: false)
        let previousPixels = seed?.raster.pixels.withUnsafeBytes { Array($0.bindMemory(to: UInt32.self)) }
        var segments: [Segment] = []
        var depth = range.lowerBound
        while depth < range.upperBound {
            let point = geometry.position(x: 0, y: 0, depth: depth)
            let coordinate = axis == 0 ? point.x : point.z
            let local = coordinate & 15
            let count = min(range.upperBound - depth, direction.reverseDepth ? local + 1 : 16 - local)
            segments.append(Segment(column: floorDiv(coordinate, 16), local: local, depth: depth, count: count))
            depth += count
        }
        var paletteColors: [[BlockState]: [UInt32]] = [:]
        var colors: [BlockState: UInt32] = [:]
        for (horizontalColumn, xs) in horizontal {
            try check()
            let line = segments.map { columns[axis == 0 ? ColumnAddress(x: $0.column, z: horizontalColumn) : ColumnAddress(x: horizontalColumn, z: $0.column)] }
            if line.allSatisfy({ $0 == nil }) {
                for y in 0..<geometry.height { for x in xs { recordUnknown(x + y * geometry.width, from: range.lowerBound, through: range.upperBound - 1) } }
                continue
            }
            for (section, ys) in vertical {
                try check()
                var remaining: [Ray] = []
                remaining.reserveCapacity(xs.count * ys.count)
                for y in ys {
                    for x in xs {
                        let point = geometry.position(x: x, y: y, depth: 0)
                        let local = (axis == 0 ? point.x : point.z) & 15
                        let pixel = x + y * geometry.width
                        var end = range.upperBound
                        var empty = 0..<0
                        if let seed, let previousRange, !previousRange.isEmpty, !seed.knownPixelsOnly || seed.raster.known?[pixel] != 0 {
                            let hit = Int(seed.raster.depths[pixel])
                            let emptyEnd = hit >= 0 ? hit + shift : previousRange.upperBound + shift
                            let previousUnknown = seed.raster.unknownDepths?[pixel] ?? SIMD2<Int32>(repeating: seed.raster.known?[pixel] == 255 ? -1 : -2)
                            let first = previousUnknown.x >= 0 ? Int(previousUnknown.x) + shift : Int(previousUnknown.x)
                            let last = previousUnknown.y >= 0 ? Int(previousUnknown.y) + shift : Int(previousUnknown.y)
                            let retainedUnknown = first >= 0 && range.contains(first) || last >= 0 && range.contains(last)
                            let noUnknown = previousUnknown == SIMD2<Int32>(repeating: -1) || first >= range.upperBound || last >= 0 && last < range.lowerBound
                            if retainedUnknown || noUnknown {
                                empty = (previousRange.lowerBound + shift)..<emptyEnd
                                if retainedUnknown {
                                    known[pixel] = 0
                                    unknown[pixel] = SIMD2(
                                        first >= range.lowerBound && first < range.upperBound ? Int32(first) : -2,
                                        last >= range.lowerBound && last < range.upperBound ? Int32(last) : -2)
                                }
                                if hit >= 0, range.contains(hit + shift) {
                                    pixels[pixel] = previousPixels![pixel]
                                    depths[pixel] = Int32(hit + shift)
                                    end = hit + shift
                                }
                            }
                        }
                        if range.lowerBound >= end || empty.lowerBound <= range.lowerBound && empty.upperBound >= end { continue }
                        remaining.append(Ray(pixel: pixel, offset: point.index - local * stride, end: end, empty: empty))
                    }
                }
                for (segment, column) in zip(segments, line) {
                    guard !remaining.isEmpty else { break }
                    guard let column else {
                        for ray in remaining {
                            guard let start = ray.start(in: segment) else { continue }
                            var last = min(ray.end, segment.depth + segment.count) - 1
                            if ray.empty.contains(last) { last = ray.empty.lowerBound - 1 }
                            recordUnknown(ray.pixel, from: start, through: last)
                        }
                        continue
                    }
                    guard let page = column.sections[section] else { continue }
                    let palette: [UInt32]
                    if let cached = paletteColors[page.palette] {
                        palette = cached
                    } else {
                        palette = page.palette.map { state in
                            if state.isOmitted { return 1 }
                            if state.isAir { return 0 }
                            if let color = colors[state] { return color }
                            let color = materials.averageColor(for: state, face: direction.face)
                            let packed = UInt32(color.x) | UInt32(color.y) << 8 | UInt32(color.z) << 16 | 0xff00_0000
                            colors[state] = packed
                            return packed
                        }
                        paletteColors[page.palette] = palette
                    }
                    if palette.allSatisfy({ $0 == 0 }) { continue }
                    if palette.count == 1 {
                        if palette[0] == 1 {
                            for ray in remaining {
                                guard let start = ray.start(in: segment) else { continue }
                                var last = min(ray.end, segment.depth + segment.count) - 1
                                if ray.empty.contains(last) { last = ray.empty.lowerBound - 1 }
                                recordUnknown(ray.pixel, from: start, through: last)
                            }
                        } else if palette[0] != 0 {
                            remaining.removeAll { ray in
                                guard let depth = ray.start(in: segment) else { return segment.depth >= ray.end }
                                finish(ray, at: depth, color: palette[0])
                                return true
                            }
                        }
                        continue
                    }
                    do {
                        let indices = page.indices
                        remaining.removeAll { ray in
                            guard var depth = ray.start(in: segment) else { return segment.depth >= ray.end }
                            let end = min(ray.end, segment.depth + segment.count)
                            while depth < end {
                                let offset = ray.offset + segment.local * stride + (depth - segment.depth) * increment
                                let color = palette[Int(indices[offset])]
                                if color == 1 {
                                    recordUnknown(ray.pixel, from: depth, through: depth)
                                } else if color != 0 {
                                    finish(ray, at: depth, color: color)
                                    return true
                                }
                                depth += 1
                                if depth == ray.empty.lowerBound { depth = ray.empty.upperBound }
                            }
                            return false
                        }
                    }
                }
            }
        }
        return ProjectedMap(pixels: pixels.withUnsafeBytes { Data($0) }, depths: depths, known: known, unknownDepths: unknown)
    }
}
