import Assets
import Formats
import Foundation
import WorldModel

package struct TerrainProfile {
    private let width: Int
    private let depth: Int
    private let heights: [Int?]

    package init(
        _ source: BlockClipboard, ground: [Bool], foliage: [Bool], moving: Bool, anchor: BlockPosition? = nil, layer: Layer? = nil,
        check: @Sendable () throws -> Void = {}
    ) rethrows {
        try check()
        width = source.size.x
        depth = source.size.z
        if anchor != nil || layer != nil {
            let scan = LayerScan(source, ground: ground, moving: moving)
            let reference = try layer ?? anchor.flatMap { try scan.layer(at: $0, check: check) }
            heights = try reference.map { try scan.heights(matching: $0, check: check) } ?? [Int?](repeating: nil, count: width * depth)
            return
        }
        var heights = [Int?](repeating: nil, count: width * depth)
        for z in 0..<depth {
            for x in 0..<width {
                if (x + z * width) & 255 == 0 { try check() }
                var covered = false
                for y in stride(from: source.size.y - 1, through: 0, by: -1) {
                    let id = source.indices[x + z * width + y * width * depth]
                    guard id != BlockClipboard.omitted else { break }
                    let state = source.palette[Int(id)]
                    if state.isAir || FluidKind.isPure(state) { continue }
                    if ground[Int(id)] {
                        if !covered { heights[x + z * width] = y }
                        break
                    }
                    if moving {
                        if state.isOmitted { break }
                        continue
                    }
                    if foliage[Int(id)] {
                        covered = true
                        continue
                    }
                    break
                }
            }
        }
        if moving {
            for z in 0..<depth {
                for x in 0..<width {
                    if (x + z * width) & 255 == 0 { try check() }
                    guard let top = heights[x + z * width], top > 0 else { continue }
                    let topID = source.indices[x + z * width + top * width * depth]
                    if Self.surfaceCover.contains(source.palette[Int(topID)].name) { continue }
                    for y in stride(from: top - 1, through: 0, by: -1) {
                        let value = source.indices[x + z * width + y * width * depth]
                        guard value != BlockClipboard.omitted else { break }
                        let state = source.palette[Int(value)]
                        if state.isOmitted || FluidKind.isPure(state) { break }
                        if ground[Int(value)], Self.surfaceCover.contains(state.name) {
                            heights[x + z * width] = y
                            break
                        }
                    }
                }
            }
        }
        self.heights = heights
    }

    package static func ground(in column: ChunkColumn, at point: BlockPosition, guide: ResourceGuide?, catalog: BlockCatalog? = nil) throws -> BlockPosition? {
        guard let first = column.sections.keys.min(), let last = column.sections.keys.max() else { return nil }
        let lower = BlockPosition(x: point.x, y: first * 16, z: point.z)
        let region = BlockSelection(lower, BlockPosition(x: point.x, y: last * 16 + 15, z: point.z))
        let source = try ClipboardCapture.read(region, columns: [column.address: column])
        let traits = source.palette.map { BlockTraits($0, guide: guide) }
        let profile = try Self(
            source, ground: source.palette.map { BlockTraits.terrainMaterial($0, catalog: catalog, guide: guide) }, foliage: traits.map(\.foliage),
            moving: true,
            anchor: BlockPosition(x: 0, y: point.y - lower.y, z: 0), check: { try Task.checkCancellation() })
        return profile.top(0, 0).map { BlockPosition(x: point.x, y: $0 + lower.y, z: point.z) }
    }

    private static let surfaceCover: Set<String> = ["minecraft:grass_block", "minecraft:podzol", "minecraft:mycelium"]

    private struct Surface {
        let ground: ClosedRange<Int>
        let space: ClosedRange<Int>
        let height: Int
        let covered: Bool
    }

    package struct Layer: Sendable {
        fileprivate let space: ClosedRange<Int>
        fileprivate let height: Int
    }

    package static func layer(
        in source: BlockClipboard, ground: [Bool], moving: Bool, at anchor: BlockPosition, check: @Sendable () throws -> Void
    ) rethrows -> Layer? {
        try LayerScan(source, ground: ground, moving: moving).layer(at: anchor, check: check)
    }

    private struct LayerScan {
        let source: BlockClipboard
        let ground: [Bool]
        let moving: Bool
        let omitted: [Bool]
        let coveredBy: [Bool]
        let surfaceCover: [Bool]

        init(_ source: BlockClipboard, ground: [Bool], moving: Bool) {
            self.source = source
            self.ground = ground
            self.moving = moving
            omitted = source.palette.map(\.isOmitted)
            coveredBy = source.palette.map { !$0.isAir && !FluidKind.isPure($0) }
            surfaceCover = source.palette.map { TerrainProfile.surfaceCover.contains($0.name) }
        }

        func layer(at anchor: BlockPosition, check: @Sendable () throws -> Void) rethrows -> Layer? {
            guard (0..<source.size.x).contains(anchor.x), (0..<source.size.z).contains(anchor.z) else { return nil }
            let surface = try surfaces(anchor.x, anchor.z, check: check).first { $0.ground.contains(anchor.y) || $0.space.contains(anchor.y) }
            return surface.map { Layer(space: $0.space, height: $0.height) }
        }

        func heights(matching layer: Layer, check: @Sendable () throws -> Void) rethrows -> [Int?] {
            let width = source.size.x
            let depth = source.size.z
            var heights = [Int?](repeating: nil, count: width * depth)
            for z in 0..<depth {
                for x in 0..<width {
                    try check()
                    let candidates = try surfaces(x, z, check: check).filter { $0.space.overlaps(layer.space) && (moving || !$0.covered) }
                    heights[x + z * width] =
                        candidates.min {
                            (abs($0.height - layer.height), $0.height) < (abs($1.height - layer.height), $1.height)
                        }?.height
                }
            }
            return heights
        }

        private func surfaces(_ x: Int, _ z: Int, check: () throws -> Void) rethrows -> [Surface] {
            let width = source.size.x
            let depth = source.size.z
            var result: [Surface] = []
            func value(_ y: Int) -> UInt32 { source.indices[x + z * width + y * width * depth] }
            func isGround(_ y: Int) -> Bool {
                let id = value(y)
                return id != BlockClipboard.omitted && ground[Int(id)]
            }
            var y = 0
            while y < source.size.y {
                if y & 255 == 0 { try check() }
                guard isGround(y) else {
                    y += 1
                    continue
                }
                let bottom = y
                while y + 1 < source.size.y, isGround(y + 1) { y += 1 }
                let top = y
                var surface = top
                if moving {
                    for level in stride(from: top, through: bottom, by: -1) where surfaceCover[Int(value(level))] {
                        surface = level
                        break
                    }
                }
                y += 1
                let first = y
                var covered = false
                while y < source.size.y {
                    if y & 255 == 0 { try check() }
                    let id = value(y)
                    guard id != BlockClipboard.omitted else { break }
                    let index = Int(id)
                    guard !ground[index], !omitted[index] else { break }
                    covered = covered || coveredBy[index]
                    y += 1
                }
                let last = y == source.size.y ? y : y - 1
                if first <= last {
                    result.append(Surface(ground: bottom...top, space: first...last, height: surface, covered: covered))
                }
            }
            return result
        }
    }

    package func top(_ x: Int, _ z: Int) -> Int? {
        guard x >= 0, z >= 0, x < width, z < depth else { return nil }
        return heights[x + z * width]
    }

    package func median(_ x: Int, _ z: Int) -> Int? {
        var values: [Int] = []
        for dz in -1...1 {
            for dx in -1...1 {
                guard let y = top(x + dx, z + dz) else { return nil }
                values.append(y)
            }
        }
        return values.sorted()[4]
    }

    package static func fluidRemaining(after state: BlockState) -> BlockState {
        if state.name == "minecraft:water" || state.name == "minecraft:lava" { return state }
        return FluidKind.of(state) == 1 ? BlockState(name: "minecraft:water", properties: ["level": "0"]) : .air
    }
}
