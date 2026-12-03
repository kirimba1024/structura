import Assets
import Concurrency
import Foundation
import Meshing
import WorldModel

package struct TerrainCacheStatistics: Codable, Sendable {
    package var memoryHits = 0
    package var diskHits = 0
    package var misses = 0
    package var writes = 0
    package var skippedWrites = 0
    package var corruptRecords = 0
    package var memoryBytes = 0
    package var pendingWrites = 0
    package var pendingBytes = 0
    package var warning: String?
    package init(
        memoryHits: Int = 0, diskHits: Int = 0, misses: Int = 0, writes: Int = 0, skippedWrites: Int = 0, corruptRecords: Int = 0, memoryBytes: Int = 0,
        pendingWrites: Int = 0, pendingBytes: Int = 0, warning: String? = nil
    ) {
        self.memoryHits = memoryHits
        self.diskHits = diskHits
        self.misses = misses
        self.writes = writes
        self.skippedWrites = skippedWrites
        self.corruptRecords = corruptRecords
        self.memoryBytes = memoryBytes
        self.pendingWrites = pendingWrites
        self.pendingBytes = pendingBytes
        self.warning = warning
    }
}

package actor TerrainCache {
    private struct Resident {
        let packet: TerrainPacket
        let bytes: Int
    }
    private let disk: TerrainDiskCache
    private let io: WorkPool
    private let writerPool = WorkPool(name: "Terrain persistence", count: 1, priority: .maintenance)
    private let memoryLimit: Int
    private let writeLimit = 16 << 20
    private var residents: [Data: Resident] = [:]
    private var writers: [Data: Task<Void, Never>] = [:]
    private var order = RecencyOrder<Data>()
    private var stats = TerrainCacheStatistics()
    private var stopped = false

    package init(directory: URL, memoryLimit: Int = 128 << 20, diskLimit: Int = 2 << 30, io: WorkPool = WorkPool(name: "Terrain cache", count: 1)) {
        disk = TerrainDiskCache(directory: directory, byteLimit: diskLimit)
        self.memoryLimit = max(0, memoryLimit)
        self.io = io
    }

    package func read(_ key: Data, address: ColumnAddress, layerCount: Int, modelCount: Int = 0) async throws -> TerrainPacket? {
        try Task.checkCancellation()
        if let packet = resident(key) {
            stats.memoryHits += 1
            return packet
        }
        if let writer = writers[key] { await writer.value }
        guard stats.warning == nil else {
            stats.misses += 1
            return nil
        }
        let disk = disk
        do {
            let (packet, corrupt) = try await io.run { () -> (TerrainPacket?, Bool) in
                guard let record = try disk.read(key) else { return (nil, false) }
                do { return (try TerrainPacketCodec.decode(record, address: address, layerCount: layerCount, modelCount: modelCount), false) } catch {
                    try disk.remove(key)
                    return (nil, true)
                }
            }
            try Task.checkCancellation()
            if corrupt { stats.corruptRecords += 1 }
            if let packet {
                stats.diskHits += 1
                remember(packet, key: key)
                return packet
            }
        } catch is CancellationError { throw CancellationError() } catch { stats.warning = error.localizedDescription }
        stats.misses += 1
        return nil
    }

    func resident(_ key: Data) -> TerrainPacket? {
        guard let entry = residents[key] else { return nil }
        order.touch(key)
        return entry.packet
    }

    package func offer(_ packet: TerrainPacket, key: Data) {
        guard !stopped else { return }
        remember(packet, key: key)
        let size = cost(packet)
        guard writers[key] == nil else { return }
        guard stats.warning == nil, writers.count < 8, size <= writeLimit - stats.pendingBytes else {
            stats.skippedWrites += 1
            return
        }
        stats.pendingBytes += size
        writers[key] = Task {
            let disk = disk
            do {
                let written = try await writerPool.run {
                    guard let record = try TerrainPacketCodec.encode(packet) else { return false }
                    return try disk.write(record, key: key)
                }
                if written { stats.writes += 1 } else { stats.skippedWrites += 1 }
            } catch { stats.warning = error.localizedDescription }
            stats.pendingBytes -= size
            writers[key] = nil
        }
    }

    package func flush() async {
        while !writers.isEmpty {
            for writer in Array(writers.values) { await writer.value }
        }
        let disk = disk
        do { try await writerPool.run { try disk.flush() } } catch { stats.warning = error.localizedDescription }
    }

    package func stop() {
        stopped = true
        for writer in writers.values { writer.cancel() }
    }

    package func statistics() -> TerrainCacheStatistics {
        var result = stats
        result.pendingWrites = writers.count
        return result
    }

    private func cost(_ packet: TerrainPacket) -> Int {
        packet.residentByteCount + RecencyOrder<Data>.entryBytes
    }

    private func remember(_ packet: TerrainPacket, key: Data) {
        let bytes = cost(packet)
        guard bytes <= memoryLimit else { return }
        if let old = residents.removeValue(forKey: key) {
            stats.memoryBytes -= old.bytes
            order.remove(key)
        }
        while stats.memoryBytes + bytes > memoryLimit,
            let victim = order.oldest
        {
            stats.memoryBytes -= residents.removeValue(forKey: victim)!.bytes
            order.remove(victim)
        }
        residents[key] = Resident(packet: packet, bytes: bytes)
        order.touch(key)
        stats.memoryBytes += bytes
    }
}
