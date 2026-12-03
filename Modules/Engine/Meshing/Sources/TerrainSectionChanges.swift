import Minecraft
import WorldModel

enum TerrainSectionChanges {
    static func affected(
        _ column: ChunkColumn, neighbors: [ColumnAddress: ChunkColumn], previous: ChunkColumn, previousNeighbors: [ColumnAddress: ChunkColumn],
        check: @Sendable () throws -> Void
    ) rethrows -> Set<Int>? {
        let targets = Set(column.sections.keys).union(previous.sections.keys)
        var affected = Set<Int>()
        for address in [column.address] + column.address.neighbors {
            try check()
            let center = address == column.address
            let new = center ? column : neighbors[address]
            let old = center ? previous : previousNeighbors[address]
            if new == nil, old == nil { continue }
            guard let new, let old, new.biomes == old.biomes else { return nil }
            let blocksChanged = new.sections != old.sections
            let lightChanged = new.light != old.light || (new.lightIssues?.isEmpty == false) != (old.lightIssues?.isEmpty == false)
            guard blocksChanged || lightChanged else { continue }
            let xs = SectionHalo.sourceRange(address.x - column.address.x)
            let zs = SectionHalo.sourceRange(address.z - column.address.z)
            for target in targets where !affected.contains(target) {
                try check()
                for offset in -1...1 {
                    let source = target + offset
                    let ys = SectionHalo.sourceRange(offset)
                    if blocksChanged {
                        let before = old.sections[source]
                        let after = new.sections[source]
                        if before != after,
                            (center && offset == 0)
                                || differs(xs, ys, zs, before: { before?.state($0, $1, $2) ?? .air }, after: { after?.state($0, $1, $2) ?? .air })
                        {
                            affected.insert(target)
                            break
                        }
                    }
                    if lightChanged {
                        let before = old.savedLight(in: source)
                        let after = new.savedLight(in: source)
                        if before != after,
                            differs(xs, ys, zs, before: { before?.sample(index($0, $1, $2)) }, after: { after?.sample(index($0, $1, $2)) })
                        {
                            affected.insert(target)
                            break
                        }
                    }
                }
            }
        }
        return affected
    }

    private static func index(_ x: Int, _ y: Int, _ z: Int) -> Int {
        x + z * ChunkLayout.side + y * ChunkLayout.layer
    }

    private static func differs<Value: Equatable>(
        _ xs: Range<Int>, _ ys: Range<Int>, _ zs: Range<Int>, before: (Int, Int, Int) -> Value, after: (Int, Int, Int) -> Value
    ) -> Bool {
        for y in ys {
            for z in zs {
                for x in xs where before(x, y, z) != after(x, y, z) { return true }
            }
        }
        return false
    }
}
