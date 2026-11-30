import Assets
import Formats
import Foundation
import Voxel
import WorldModel

extension EntityPreview {
    package struct Reuse: Sendable {
        struct Admission: Sendable {
            let ranges: [Data: [Int]]
            let effects: [Data: [EntityEffect]]

            init(_ packet: TerrainPacket) {
                ranges = Dictionary(grouping: packet.entityRanges, by: \.key).mapValues { $0.map { $0.quads.count } }
                effects = Dictionary(grouping: packet.effects, by: \.key)
            }

            var byteCount: Int {
                ranges.reduce(128) { $0 + $1.key.count + $1.value.count * MemoryLayout<Int>.stride + 96 }
                    + effects.reduce(0) { $0 + $1.key.count + $1.value.count * (MemoryLayout<EntityEffect>.stride + 32) + 96 }
            }
        }

        private struct Entry: Sendable {
            let inputs: [ColumnAddress: ChunkColumn]
            let admission: Admission
            let cost: Int
        }

        private var materials: Data?
        private var entries: [ColumnAddress: Entry] = [:]
        private var order: [ColumnAddress] = []
        package let limit: Int
        package private(set) var byteCount = 0
        package private(set) var hits = 0
        package private(set) var baseBuilds = 0
        package private(set) var columnBuilds = 0
        package private(set) var fastUpdates = 0

        package init(limit: Int = 16 << 20) { self.limit = max(0, limit) }

        mutating func prepare(materials: Data) {
            guard self.materials != materials else { return }
            entries = [:]
            order = []
            byteCount = 0
            self.materials = materials
        }

        mutating func admission(_ address: ColumnAddress, inputs: [ColumnAddress: ChunkColumn]) -> Admission? {
            guard let entry = entries[address], entry.inputs == inputs else { return nil }
            hits += 1
            order.removeAll { $0 == address }
            order.append(address)
            return entry.admission
        }

        mutating func insert(_ admission: Admission, at address: ColumnAddress, inputs: [ColumnAddress: ChunkColumn], check: () throws -> Void) throws {
            guard limit > 0 else { return }
            var cost = admission.byteCount
            guard cost <= limit else { return }
            for column in inputs.values {
                try check()
                cost += column.byteCount + 64
                guard cost <= limit else { return }
            }
            if let previous = entries.removeValue(forKey: address) { byteCount -= previous.cost }
            order.removeAll { $0 == address }
            while byteCount + cost > limit || entries.count >= 128 {
                let evicted = order.removeFirst()
                if let entry = entries.removeValue(forKey: evicted) { byteCount -= entry.cost }
            }
            entries[address] = Entry(inputs: inputs, admission: admission, cost: cost)
            order.append(address)
            byteCount += cost
        }

        mutating func builtBase() { baseBuilds += 1 }
        mutating func builtColumn() { columnBuilds += 1 }
        mutating func projected() { fastUpdates += 1 }
    }

    struct StablePart {
        let oldKey: Data
        let newKey: Data
        let before: TerrainPacket
        let after: TerrainPacket
    }

    static func stableParts(
        before: ChunkColumn, after: ChunkColumn, oldKeys: [Data], newKeys: [Data],
        oldContext: [ColumnAddress: ChunkColumn], newContext: [ColumnAddress: ChunkColumn],
        mesher: ObjectMesher, text: inout ObjectMesher.TextGeometry, check: @Sendable () throws -> Void
    ) throws -> [StablePart]? {
        guard oldKeys.count == newKeys.count, Set(oldKeys).count == oldKeys.count, Set(newKeys).count == newKeys.count else { return nil }
        func part(_ entity: WorldEntity, in column: ChunkColumn, neighbors: [ColumnAddress: ChunkColumn]) throws -> TerrainPacket {
            var column = column
            column.entities = [entity]
            let empty = TerrainPacket(
                address: column.address, opaque: [], translucent: [], minimumY: 0, maximumY: 0, sourceFingerprint: 0, approximateStates: [])
            return try mesher.attach(to: empty, column: column, neighbors: neighbors, cells: [], text: &text, check: check)
        }
        var result: [StablePart] = []
        for index in oldKeys.indices where oldKeys[index] != newKeys[index] {
            try check()
            let old = before.entities[index]
            let new = after.entities[index]
            guard
                old.data["Passengers"] == nil || old.data["Passengers"] == .list(type: 10, []),
                new.data["Passengers"] == nil || new.data["Passengers"] == .list(type: 10, [])
            else { return nil }
            let previous = try part(old, in: before, neighbors: oldContext)
            let current = try part(new, in: after, neighbors: newContext)
            guard !previous.objects.isEmpty, previous.objects.count == current.objects.count,
                previous.billboards.isEmpty, current.billboards.isEmpty, previous.effects.isEmpty, current.effects.isEmpty
            else { return nil }
            result.append(StablePart(oldKey: oldKeys[index], newKey: newKeys[index], before: previous, after: current))
        }
        return result.isEmpty ? nil : result
    }
}
