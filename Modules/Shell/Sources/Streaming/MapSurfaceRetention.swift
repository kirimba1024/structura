import WorldModel
import Foundation

struct MapSurfaceRetention {
    struct Entry {
        let snapshot: MapSurfaceSnapshot
        var signature: MapSurfaceSource.Signature?
        let entities: [WorldEntity]
        var used: UInt64

        var bytes: Int {
            let entityBytes = entities.reduce(0) { $0+$1.data.byteCount }
            return snapshot.tile.byteCount+entityBytes+256+RecencyOrder<ColumnAddress>.entryBytes+(signature?.version.pages.count ?? 0)*128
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

    init(byteLimit: Int = 256 << 20) { self.byteLimit = max(0,byteLimit) }

    var snapshots: [ColumnAddress: MapSurfaceSnapshot] {
        Dictionary(uniqueKeysWithValues: active.compactMap { address in entries[address].map { (address,$0.snapshot) } })
    }
    var count: Int { active.count }
    var activeBytes: Int { active.reduce(0) { $0+(entries[$1]?.snapshot.tile.byteCount ?? 0) } }
    var statistics: MapSurfaceRetentionMetrics {
        MapSurfaceRetentionMetrics(entries: entries.count,bytes: bytes,hits: hits,evictions: evictions)
    }

    func contains(_ address: ColumnAddress) -> Bool { active.contains(address) }

    func reusable(at address: ColumnAddress,signature: MapSurfaceSource.Signature) -> Entry? {
        guard let entry = entries[address],entry.signature == signature else { return nil }
        return entry
    }

    mutating func restore(_ entry: Entry) -> Bool {
        hits += 1
        return retain(entry.snapshot,signature: entry.signature,entities: entry.entities)
    }

    mutating func record(_ tile: MapOverviewColumn,revision: UInt64,signature: MapSurfaceSource.Signature?,entities: [WorldEntity]) -> Bool {
        let previous = entries[tile.address]?.snapshot
        let snapshot: MapSurfaceSnapshot
        if let previous,previous.tile.surface == tile.surface,previous.tile.heights == tile.heights,previous.tile.samples == tile.samples {
            snapshot = previous
        } else { snapshot = MapSurfaceSnapshot(tile: tile,revision: revision) }
        return retain(snapshot,signature: signature,entities: entities)
    }

    mutating func restrict(to contains: (ColumnAddress) -> Bool) -> Bool {
        let expired = active.filter { !contains($0) }
        for address in expired.sorted(by: { entries[$0]!.used < entries[$1]!.used }) {
            active.remove(address)
            activeOrder.remove(address)
            inactiveOrder.touch(address)
            if entries[address]?.signature == nil { remove(address) }
        }
        return !expired.isEmpty
    }

    mutating func invalidate(_ addresses: Set<ColumnAddress>?) {
        for address in addresses ?? Set(entries.keys) {
            guard var entry = entries[address] else { continue }
            if active.contains(address) {
                bytes -= entry.bytes
                entry.signature = nil
                entries[address] = entry
                bytes += entry.bytes
            } else { remove(address) }
        }
    }

    mutating func clear() {
        entries.removeAll(); active.removeAll(); activeOrder.removeAll(); inactiveOrder.removeAll(); bytes = 0
    }

    private mutating func retain(_ snapshot: MapSurfaceSnapshot,signature: MapSurfaceSource.Signature?,entities: [WorldEntity]) -> Bool {
        let address = snapshot.tile.address
        let changed = !active.contains(address) || entries[address]?.snapshot.revision != snapshot.revision
        clock &+= 1
        let entry = Entry(snapshot: snapshot,signature: signature,entities: entities,used: clock)
        bytes += entry.bytes-(entries[address]?.bytes ?? 0)
        entries[address] = entry
        active.insert(address)
        inactiveOrder.remove(address); activeOrder.touch(address)
        while bytes > byteLimit,let oldest = inactiveOrder.oldest ?? activeOrder.oldest {
            remove(oldest); evictions += 1
        }
        return changed
    }

    private mutating func remove(_ address: ColumnAddress) {
        bytes -= entries.removeValue(forKey: address)?.bytes ?? 0
        active.remove(address)
        activeOrder.remove(address); inactiveOrder.remove(address)
    }
}
