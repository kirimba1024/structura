import Voxel
import Assets
import WorldModel
import Foundation

package struct TerrainProfile {
    private let width: Int
    private let depth: Int
    private let heights: [Int?]

    package init(_ source: BlockClipboard,ground: [Bool],foliage: [Bool],moving: Bool,check: @Sendable () throws -> Void = {}) rethrows {
        try check()
        width = source.size.x; depth = source.size.z
        var heights = [Int?](repeating: nil,count: width*depth)
        for z in 0..<depth { for x in 0..<width {
            if (x+z*width) & 255 == 0 { try check() }
            var covered = false
            for y in stride(from: source.size.y-1,through: 0,by: -1) {
                let id = source.indices[x+z*width+y*width*depth]
                guard id != BlockClipboard.omitted else { break }
                let state = source.palette[Int(id)]
                if state.isAir { continue }
                if ground[Int(id)] {
                    if !covered { heights[x+z*width] = y }
                    break
                }
                if moving {
                    if state.name == "minecraft:water" || state.name == "minecraft:lava" || state.isOmitted { break }
                    continue
                }
                if foliage[Int(id)] { covered = true; continue }
                break
            }
        } }
        if moving {
            for z in 0..<depth { for x in 0..<width {
                if (x+z*width) & 255 == 0 { try check() }
                guard let top = heights[x+z*width],top > 0 else { continue }
                let topID = source.indices[x+z*width+top*width*depth]
                if Self.surfaceCover.contains(source.palette[Int(topID)].name) { continue }
                for y in stride(from: top-1,through: 0,by: -1) {
                    let value = source.indices[x+z*width+y*width*depth]
                    guard value != BlockClipboard.omitted else { break }
                    let state = source.palette[Int(value)]
                    if state.isOmitted || state.name == "minecraft:water" || state.name == "minecraft:lava" { break }
                    if ground[Int(value)],Self.surfaceCover.contains(state.name) { heights[x+z*width] = y; break }
                }
            } }
        }
        self.heights = heights
    }

    package static func ground(in column: ChunkColumn,at point: BlockPosition,guide: ResourceGuide?) throws -> BlockPosition? {
        guard let first = column.sections.keys.min(),let last = column.sections.keys.max() else { return nil }
        let lower = BlockPosition(x: point.x,y: first*16,z: point.z)
        let region = BlockSelection(lower,BlockPosition(x: point.x,y: last*16+15,z: point.z))
        let source = try ClipboardCapture.read(region,columns: [column.address: column])
        let traits = source.palette.map { BlockTraits($0,guide: guide) }
        let profile = try Self(source,ground: traits.map(\.ground),foliage: traits.map(\.foliage),moving: true,check: { try Task.checkCancellation() })
        return profile.top(0,0).map { BlockPosition(x: point.x,y: $0+lower.y,z: point.z) }
    }

    private static let surfaceCover: Set<String> = ["minecraft:grass_block","minecraft:podzol","minecraft:mycelium"]

    package func top(_ x: Int,_ z: Int) -> Int? {
        guard x >= 0,z >= 0,x < width,z < depth else { return nil }
        return heights[x+z*width]
    }

    package func median(_ x: Int,_ z: Int) -> Int? {
        var values: [Int] = []
        for dz in -1...1 { for dx in -1...1 {
            guard let y = top(x+dx,z+dz) else { return nil }
            values.append(y)
        } }
        return values.sorted()[4]
    }
}
