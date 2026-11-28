import Foundation
import MapsCore
import Meshing
import WorldModel

package struct MapSurfaceRetention {
    package struct Entry {
        package let snapshot: MapSurfaceSnapshot
        package var signature: MapSurfaceSource.Signature?
        package let entities: [WorldEntity]
        package let sourceFingerprint: UInt32?
        package let entityVersion: EntityVersion?
        package var used: UInt64

        package var bytes: Int {
            let entityBytes = entities.reduce(0) { $0 + $1.data.byteCount }
            return snapshot.tile.byteCount + entityBytes + 256 + RecencyOrder<ColumnAddress>.entryBytes + (signature?.version.pages.count ?? 0) * 128
        }
        package init(
            snapshot: MapSurfaceSnapshot, signature: MapSurfaceSource.Signature? = nil, entities: [WorldEntity], used: UInt64, sourceFingerprint: UInt32? = nil,
            entityVersion: EntityVersion? = nil
        ) {
            self.snapshot = snapshot
            self.signature = signature
            self.entities = entities
            self.sourceFingerprint = sourceFingerprint
            self.entityVersion = entityVersion
            self.used = used
        }
    }

    private var entries: [ColumnAddress: Entry] = [:]
    private var active: Set<ColumnAddress> = []
    private var clock: UInt64 = 0
    private var activeOrder = RecencyOrder<ColumnAddress>()
    private var inactiveOrder = RecencyOrder<ColumnAddress>()
    private let byteLimit: Int
    private var bytes = 0
    private var hits = 0
    private var evictions = 0

    package init(byteLimit: Int = 256 << 20) { self.byteLimit = max(0, byteLimit) }

    package var snapshots: [ColumnAddress: MapSurfaceSnapshot] {
        Dictionary(uniqueKeysWithValues: active.compactMap { address in entries[address].map { (address, $0.snapshot) } })
    }
    package var count: Int { active.count }
    package var activeBytes: Int { active.reduce(0) { $0 + (entries[$1]?.snapshot.tile.byteCount ?? 0) } }
    package var statistics: MapSurfaceRetentionMetrics {
        MapSurfaceRetentionMetrics(entries: entries.count, bytes: bytes, hits: hits, evictions: evictions)
    }

    package func contains(_ address: ColumnAddress) -> Bool { active.contains(address) }

    func activeSnapshot(at address: ColumnAddress) -> MapSurfaceSnapshot? {
        active.contains(address) ? entries[address]?.snapshot : nil
    }

    package func reusable(at address: ColumnAddress, signature: MapSurfaceSource.Signature) -> Entry? {
        guard let entry = entries[address], entry.signature == signature else { return nil }
        return entry
    }

    package mutating func restore(_ entry: Entry) -> Bool {
        hits += 1
        return retain(
            entry.snapshot, signature: entry.signature, entities: entry.entities, sourceFingerprint: entry.sourceFingerprint, entityVersion: entry.entityVersion
        )
    }

    package mutating func record(
        _ tile: MapOverviewColumn, revision: UInt64, signature: MapSurfaceSource.Signature?, entities: [WorldEntity], sourceFingerprint: UInt32? = nil,
        entityVersion: EntityVersion? = nil
    ) -> Bool {
        let previous = entries[tile.address]?.snapshot
        let snapshot: MapSurfaceSnapshot
        if let previous, previous.tile.surface == tile.surface, previous.tile.heights == tile.heights, previous.tile.terrainHeights == tile.terrainHeights,
            previous.tile.samples == tile.samples,
            previous.tile.known == tile.known
        {
            snapshot = previous
        } else {
            snapshot = MapSurfaceSnapshot(tile: tile, revision: revision)
        }
        return retain(snapshot, signature: signature, entities: entities, sourceFingerprint: sourceFingerprint, entityVersion: entityVersion)
    }

    package mutating func restrict(to contains: (ColumnAddress) -> Bool) -> Bool {
        let expired = active.filter { !contains($0) }
        for address in expired.sorted(by: { entries[$0]!.used < entries[$1]!.used }) {
            active.remove(address)
            activeOrder.remove(address)
            inactiveOrder.touch(address)
            if entries[address]?.signature == nil { remove(address) }
        }
        return !expired.isEmpty
    }

    package mutating func invalidate(_ addresses: Set<ColumnAddress>?) {
        for address in addresses ?? Set(entries.keys) {
            guard var entry = entries[address] else { continue }
            if active.contains(address) {
                bytes -= entry.bytes
                entry.signature = nil
                entries[address] = entry
                bytes += entry.bytes
            } else {
                remove(address)
            }
        }
    }

    package mutating func clear() {
        entries.removeAll()
        active.removeAll()
        activeOrder.removeAll()
        inactiveOrder.removeAll()
        bytes = 0
    }

    private mutating func retain(
        _ snapshot: MapSurfaceSnapshot, signature: MapSurfaceSource.Signature?, entities: [WorldEntity], sourceFingerprint: UInt32?,
        entityVersion: EntityVersion?
    )
        -> Bool
    {
        let address = snapshot.tile.address
        let changed = !active.contains(address) || entries[address]?.snapshot.revision != snapshot.revision
        clock &+= 1
        let entry = Entry(
            snapshot: snapshot, signature: signature, entities: entities, used: clock, sourceFingerprint: sourceFingerprint, entityVersion: entityVersion)
        bytes += entry.bytes - (entries[address]?.bytes ?? 0)
        entries[address] = entry
        active.insert(address)
        inactiveOrder.remove(address)
        activeOrder.touch(address)
        while bytes > byteLimit, let oldest = inactiveOrder.oldest ?? activeOrder.oldest {
            remove(oldest)
            evictions += 1
        }
        return changed
    }

    private mutating func remove(_ address: ColumnAddress) {
        bytes -= entries.removeValue(forKey: address)?.bytes ?? 0
        active.remove(address)
        activeOrder.remove(address)
        inactiveOrder.remove(address)
    }
}
