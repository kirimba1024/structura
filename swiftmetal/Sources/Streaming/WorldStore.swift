import Foundation

actor WorldStore {
    private struct Entry {
        let source: ChunkSource?
        var column: ChunkColumn?
        var touched: UInt64
        var bytes: Int { 128 + (source?.payload.count ?? 0) + (column.map { $0.byteCount-$0.sourceBytes } ?? 0) }
    }
    private struct Version: Hashable { let address: ColumnAddress; let digest: Data }
    private let reader: AnvilReader
    private let io = WorkPool(name: "World reading",count: 2)
    private var entries: [ColumnAddress: Entry] = [:]
    private var sources: [ColumnAddress: Task<ChunkSource?,Error>] = [:]
    private var decoded: [Version: Task<ChunkColumn,Error>] = [:]
    private var clock: UInt64 = 0
    private var bytes = 0
    private let byteLimit: Int
    private var reads = 0, hits = 0, decodes = 0

    init(world: URL,byteLimit: Int = 256 << 20) {
        reader = AnvilReader(world: world); self.byteLimit = max(0,byteLimit)
    }

    func source(_ address: ColumnAddress) async throws -> ChunkSource? {
        clock &+= 1
        if var entry = entries[address] {
            entry.touched = clock; entries[address] = entry; hits += 1
            return entry.source
        }
        if let task = sources[address] { hits += 1; return try await task.value }
        let reader = reader, io = io
        let task = Task { try await io.run { try reader.source(address) } }
        sources[address] = task; reads += 1
        defer { sources[address] = nil }
        let source = try await task.value
        let entry = Entry(source: source,column: nil,touched: clock)
        entries[address] = entry; bytes += entry.bytes
        trim()
        return source
    }

    func read(_ address: ColumnAddress) async throws -> ChunkColumn? {
        guard let source = try await source(address) else { return nil }
        return try await decode(source,at: address)
    }

    private func decode(_ source: ChunkSource,at address: ColumnAddress) async throws -> ChunkColumn {
        if let entry = entries[address], entry.source?.digest == source.digest, let column = entry.column { return column }
        let version = Version(address: address,digest: source.digest)
        if let task = decoded[version] { return try await task.value }
        let io = io
        let task = Task { try await io.run { try AnvilReader.decode(source,address: address) } }
        decoded[version] = task; decodes += 1
        defer { decoded[version] = nil }
        let column = try await task.value
        if var entry = entries[address], entry.source?.digest == source.digest {
            bytes -= entry.bytes; entry.column = column; bytes += entry.bytes
            entries[address] = entry; trim()
        }
        return column
    }

    func inputs(_ address: ColumnAddress) async throws -> TerrainInputs? {
        try Task.checkCancellation()
        guard let center = try await source(address) else { return nil }
        var neighbors: [ColumnAddress: ChunkSource] = [:]
        for neighbor in address.neighbors {
            try Task.checkCancellation()
            neighbors[neighbor] = try await source(neighbor)
        }
        return TerrainInputs(address: address,source: center,neighbors: neighbors)
    }

    func neighborhood(_ inputs: TerrainInputs) async throws -> (ChunkColumn,[ColumnAddress: ChunkColumn]) {
        try Task.checkCancellation()
        let column = try await decode(inputs.source,at: inputs.address)
        var neighbors: [ColumnAddress: ChunkColumn] = [:]
        for address in inputs.address.neighbors {
            try Task.checkCancellation()
            if let source = inputs.neighbors[address] { neighbors[address] = try await decode(source,at: address) }
        }
        return (column,neighbors)
    }

    func neighborhood(_ address: ColumnAddress) async throws -> (ChunkColumn?,[ColumnAddress: ChunkColumn]) {
        guard let inputs = try await inputs(address) else { return (nil,[:]) }
        let (column,neighbors) = try await neighborhood(inputs)
        return (column,neighbors)
    }

    func statistics() -> (reads: Int,hits: Int,bytes: Int,decodes: Int) { (reads,hits,bytes,decodes) }

    private func trim() {
        while bytes > byteLimit, let victim = entries.min(by: { $0.value.touched < $1.value.touched }) {
            bytes -= victim.value.bytes; entries[victim.key] = nil
        }
    }
}
