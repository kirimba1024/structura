import Foundation

struct TerrainCacheStatistics: Codable, Sendable {
    var memoryHits = 0
    var diskHits = 0
    var misses = 0
    var writes = 0
    var skippedWrites = 0
    var corruptRecords = 0
    var memoryBytes = 0
    var pendingWrites = 0
    var pendingBytes = 0
    var warning: String?
}

actor TerrainCache {
    private struct Resident { let packet: TerrainPacket; var touched: UInt64; let bytes: Int }
    private let disk: TerrainDiskCache
    private let io = WorkPool(name: "Terrain cache",count: 1)
    private let writerPool = WorkPool(name: "Terrain persistence",count: 1)
    private let memoryLimit: Int
    private let writeLimit = 16 << 20
    private var residents: [Data: Resident] = [:]
    private var writers: [Data: Task<Void,Never>] = [:]
    private var clock: UInt64 = 0
    private var stats = TerrainCacheStatistics()
    private var stopped = false

    init(directory: URL,memoryLimit: Int = 128 << 20,diskLimit: Int = 2 << 30) {
        disk = TerrainDiskCache(directory: directory,byteLimit: diskLimit)
        self.memoryLimit = max(0,memoryLimit)
    }

    func read(_ key: Data,address: ColumnAddress,layerCount: Int,modelCount: Int = 0) async throws -> TerrainPacket? {
        try Task.checkCancellation()
        clock &+= 1
        if var entry = residents[key] {
            entry.touched = clock; residents[key] = entry; stats.memoryHits += 1
            return entry.packet
        }
        if let writer = writers[key] { await writer.value }
        guard stats.warning == nil else { stats.misses += 1; return nil }
        let disk = disk
        do {
            let (packet,corrupt) = try await io.run { () -> (TerrainPacket?,Bool) in
                guard let record = try disk.read(key) else { return (nil,false) }
                do { return (try TerrainPacketCodec.decode(record,address: address,layerCount: layerCount,modelCount: modelCount),false) }
                catch { try disk.remove(key); return (nil,true) }
            }
            try Task.checkCancellation()
            if corrupt { stats.corruptRecords += 1 }
            if let packet { stats.diskHits += 1; remember(packet,key: key); return packet }
        } catch is CancellationError { throw CancellationError() }
        catch { stats.warning = error.localizedDescription }
        stats.misses += 1
        return nil
    }

    func offer(_ packet: TerrainPacket,key: Data) {
        guard !stopped else { return }
        remember(packet,key: key)
        let size = cost(packet)
        guard writers[key] == nil else { return }
        guard stats.warning == nil, writers.count < 8, size <= writeLimit-stats.pendingBytes else {
            stats.skippedWrites += 1; return
        }
        stats.pendingBytes += size
        writers[key] = Task {
            let disk = disk
            do {
                let written = try await writerPool.run {
                    guard let record = try TerrainPacketCodec.encode(packet) else { return false }
                    return try disk.write(record,key: key)
                }
                if written { stats.writes += 1 } else { stats.skippedWrites += 1 }
            } catch { stats.warning = error.localizedDescription }
            stats.pendingBytes -= size
            writers[key] = nil
        }
    }

    func flush() async {
        while !writers.isEmpty {
            for writer in Array(writers.values) { await writer.value }
        }
    }

    func stop() {
        stopped = true
        for writer in writers.values { writer.cancel() }
    }

    func statistics() -> TerrainCacheStatistics {
        var result = stats; result.pendingWrites = writers.count
        return result
    }

    private func cost(_ packet: TerrainPacket) -> Int {
        (packet.opaque.capacity+packet.translucent.capacity)*MemoryLayout<TerrainQuad>.stride+packet.objects.capacity*MemoryLayout<ObjectQuad>.stride+256+packet.approximateStates.reduce(0) { $0+$1.utf8.count+32 }
    }

    private func remember(_ packet: TerrainPacket,key: Data) {
        let bytes = cost(packet)
        guard bytes <= memoryLimit else { return }
        if let old = residents.removeValue(forKey: key) { stats.memoryBytes -= old.bytes }
        while stats.memoryBytes+bytes > memoryLimit,
              let victim = residents.min(by: { $0.value.touched < $1.value.touched }) {
            stats.memoryBytes -= victim.value.bytes; residents[victim.key] = nil
        }
        clock &+= 1
        residents[key] = Resident(packet: packet,touched: clock,bytes: bytes)
        stats.memoryBytes += bytes
    }
}
