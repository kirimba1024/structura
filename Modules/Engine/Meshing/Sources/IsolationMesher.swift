import Assets
import Foundation
import WorldModel

package enum IsolationMesher {
    package static let cacheByteLimit = 16 << 20

    package struct Version: Equatable, Sendable {
        let source: Data
        let document: DocumentColumnVersion

        package init(source: Data, document: DocumentColumnVersion) {
            self.source = source
            self.document = document
        }
    }

    package struct Result: Sendable {
        package let packets: [TerrainPacket]
        package let mask: IsolationMask
        package let rebuilt: Set<ColumnAddress>
        package let cacheByteCount: Int
        package var isReusable: Bool { cacheByteCount <= IsolationMesher.cacheByteLimit && versions.count == columns.count && additionsBySource != nil }
        fileprivate let columns: [ColumnAddress: ChunkColumn]
        fileprivate let versions: [ColumnAddress: Version]
        fileprivate let materialsIdentity: UUID
        fileprivate let additionsBySource: [ColumnAddress: Set<BlockPosition>]?
    }

    package static func prepare(
        in bounds: BlockSelection, entity: WorldEntity?, changes: Set<ColumnAddress>, columns: [ColumnAddress: ChunkColumn],
        previous: [ColumnAddress: ChunkColumn], materials: MaterialLibrary, faceLimit: Int,
        versions: [ColumnAddress: Version] = [:], reusing: Result? = nil, check: @Sendable () throws -> Void = {}
    ) throws -> Result {
        let cached = reusing.flatMap {
            $0.isReusable && $0.mask.source == bounds && $0.mask.entity == entity && $0.materialsIdentity == materials.identity ? $0 : nil
        }
        let pointCost = MemoryLayout<BlockPosition>.stride + 32
        var additions = Set<BlockPosition>()
        var grouped: [ColumnAddress: Set<BlockPosition>]? = versions.count == columns.count ? [:] : nil
        var groupedBytes = 0
        for address in changes {
            try check()
            if let version = versions[address], version == cached?.versions[address], let prior = cached?.additionsBySource?[address] {
                additions.formUnion(prior)
                groupedBytes += prior.count * pointCost + 128
                if groupedBytes <= cacheByteLimit { grouped?[address] = prior } else { grouped = nil }
            } else {
                var positions = Set<BlockPosition>()
                groupedBytes += 128
                if groupedBytes > cacheByteLimit { grouped = nil }
                try collectAdditions(at: address, in: bounds, columns: columns, previous: previous, check: check) { point in
                    additions.insert(point)
                    if grouped != nil, positions.insert(point).inserted {
                        groupedBytes += pointCost
                        if groupedBytes > cacheByteLimit {
                            grouped = nil
                            positions.removeAll(keepingCapacity: false)
                        }
                    }
                }
                grouped?[address] = positions
            }
        }
        let mask = IsolationMask(source: bounds, additions: additions, entity: entity)
        let maskChanges = Set((cached?.mask.additions ?? []).symmetricDifference(additions).map(\.column))
        var changed = Set(cached?.columns.keys.map { $0 } ?? []).subtracting(columns.keys)
        var visible: [ColumnAddress: ChunkColumn] = [:]
        for (address, column) in columns {
            try check()
            if !maskChanges.contains(address), let version = versions[address], version == cached?.versions[address], let previous = cached?.columns[address] {
                visible[address] = previous
            } else {
                visible[address] = try mask.column(column, check: check)
                changed.insert(address)
            }
        }
        let affected = changed.reduce(into: changed) { $0.formUnion($1.neighbors) }
        let ready = Dictionary(uniqueKeysWithValues: cached?.packets.map { ($0.address, $0) } ?? [])
        var packets: [TerrainPacket] = []
        var rebuilt = Set<ColumnAddress>()
        var faces = 0
        for address in visible.keys.sorted() {
            try check()
            let column = visible[address]!
            let packet: TerrainPacket
            if !affected.contains(address), let previous = ready[address] {
                packet = previous
            } else {
                let neighbors = Dictionary(uniqueKeysWithValues: address.neighbors.compactMap { a in visible[a].map { (a, $0) } })
                var built = try TerrainMesher.build(column, neighbors: neighbors, materials: materials, check: check)
                if let objects = materials.objects {
                    built = try ObjectMesher(library: objects, materials: materials).attach(
                        to: built, column: column, neighbors: neighbors, animate: true, check: check)
                }
                packet = built
                rebuilt.insert(address)
            }
            faces += packet.opaque.count + packet.translucent.count + packet.overlays.count + packet.objects.count
            guard faces <= faceLimit else {
                throw WorldError.invalid("Isolate supports up to \(faceLimit.formatted()) faces; select a smaller volume")
            }
            packets.append(packet)
        }
        let metadata = DocumentDependencies(columns: versions.mapValues(\.document), extent: nil).byteCount
        let bytes =
            visible.values.reduce(0) { $0 + $1.byteCount } + packets.reduce(0) { $0 + $1.residentByteCount }
            + additions.count * pointCost + (grouped == nil ? 0 : groupedBytes) + versions.values.reduce(metadata) { $0 + $1.source.count }
        return Result(
            packets: packets, mask: mask, rebuilt: rebuilt, cacheByteCount: bytes, columns: visible, versions: versions,
            materialsIdentity: materials.identity, additionsBySource: grouped)
    }
    private static func collectAdditions(
        at address: ColumnAddress, in bounds: BlockSelection, columns: [ColumnAddress: ChunkColumn], previous: [ColumnAddress: ChunkColumn],
        check: @Sendable () throws -> Void, insert: (BlockPosition) -> Void
    ) throws {
        let now = columns[address]
        let before = previous[address]
        for y in Set(now?.sections.keys.map { $0 } ?? []).union(before?.sections.keys.map { $0 } ?? []) {
            try check()
            let page = now?.sections[y]
            let prior = before?.sections[y]
            guard page != prior else { continue }
            for index in 0..<4096 {
                let state = page.map { $0.palette[Int($0.indices[index])] } ?? .air
                let original = prior.map { $0.palette[Int($0.indices[index])] } ?? .air
                guard state != original else { continue }
                let point = BlockPosition(x: address.x * 16 + (index & 15), y: y * 16 + (index >> 8), z: address.z * 16 + (index >> 4 & 15))
                if !bounds.contains(point) { insert(point) }
            }
        }
        for entity in now?.entities ?? [] where before?.entities.contains(entity) != true {
            try check()
            if let point = BlockPosition.containingIfValid(entity.position), !bounds.contains(point) { insert(point) }
        }
    }

}
