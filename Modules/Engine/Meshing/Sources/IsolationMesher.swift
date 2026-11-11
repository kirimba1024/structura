import Assets
import Foundation
import WorldModel

package enum IsolationMesher {
    package struct Result: Sendable {
        package let packets: [TerrainPacket]
        package let mask: IsolationMask
    }

    package static func prepare(
        in bounds: BlockSelection, entity: WorldEntity?, changes: Set<ColumnAddress>, columns: [ColumnAddress: ChunkColumn],
        previous: [ColumnAddress: ChunkColumn], materials: MaterialLibrary, faceLimit: Int, check: @Sendable () throws -> Void = {}
    ) throws -> Result {
        var additions = Set<BlockPosition>()
        for address in changes {
            try check()
            let now = columns[address]
            let before = previous[address]
            for y in Set(now?.sections.keys.map { $0 } ?? []).union(before?.sections.keys.map { $0 } ?? []) {
                let page = now?.sections[y]
                let prior = before?.sections[y]
                guard page != prior else { continue }
                for index in 0..<4096 {
                    let state = page.map { $0.palette[Int($0.indices[index])] } ?? .air
                    let original = prior.map { $0.palette[Int($0.indices[index])] } ?? .air
                    guard state != original else { continue }
                    let point = BlockPosition(x: address.x * 16 + (index & 15), y: y * 16 + (index >> 8), z: address.z * 16 + (index >> 4 & 15))
                    if !bounds.contains(point) { additions.insert(point) }
                }
            }
            for entity in now?.entities ?? [] where before?.entities.contains(entity) != true {
                if let point = try? BlockPosition.containing(entity.position), !bounds.contains(point) { additions.insert(point) }
            }
        }
        let mask = IsolationMask(source: bounds, additions: additions, entity: entity)
        let visible = try columns.mapValues { try mask.column($0, check: check) }
        var packets: [TerrainPacket] = []
        var faces = 0
        for address in visible.keys.sorted() {
            try check()
            let column = visible[address]!
            let neighbors = Dictionary(uniqueKeysWithValues: address.neighbors.compactMap { a in visible[a].map { (a, $0) } })
            var packet = try TerrainMesher.build(column, neighbors: neighbors, materials: materials, check: check)
            if let objects = materials.objects {
                packet = try ObjectMesher(library: objects, materials: materials).attach(to: packet, column: column, animate: true, check: check)
            }
            faces += packet.opaque.count + packet.translucent.count + packet.overlays.count + packet.objects.count
            guard faces <= faceLimit else {
                throw WorldError.invalid("Isolate supports up to \(faceLimit.formatted()) faces; select a smaller volume")
            }
            packets.append(packet)
        }
        return Result(packets: packets, mask: mask)
    }
}
