import Foundation
import CryptoKit

actor WorldStore {
    private struct Entry {
        let source: ChunkSource?
        let entities: ChunkSource?
        var column: ChunkColumn?
        var touched: UInt64
        var bytes: Int { 128 + (source?.payload.count ?? 0) + (entities?.payload.count ?? 0) + (column.map { $0.byteCount-$0.sourceBytes } ?? 0) }
    }
    private struct Version: Hashable { let address: ColumnAddress; let digest: Data; let entities: Data? }
    private let reader: AnvilReader
    private var structure: StructureSource?
    private var epoch: UInt64 = 0
    private let io = WorkPool(name: "World reading",count: 2)
    private var entries: [ColumnAddress: Entry] = [:]
    private var sources: [ColumnAddress: Task<(ChunkSource?,ChunkSource?),Error>] = [:]
    private var decoded: [Version: Task<ChunkColumn,Error>] = [:]
    private var clock: UInt64 = 0
    private var bytes = 0
    private let byteLimit: Int
    private var reads = 0, hits = 0, decodes = 0

    init(world: URL,byteLimit: Int = 256 << 20,structure: StructureSource? = nil) {
        reader = AnvilReader(world: world); self.structure = structure; self.byteLimit = max(0,byteLimit)
    }

    func source(_ address: ColumnAddress) async throws -> ChunkSource? { try await receipt(address).0 }

    private func receipt(_ address: ColumnAddress) async throws -> (ChunkSource?,ChunkSource?) {
        clock &+= 1
        if var entry = entries[address] {
            entry.touched = clock; entries[address] = entry; hits += 1
            return (entry.source,entry.entities)
        }
        if let task = sources[address] {
            let generation = epoch
            hits += 1
            let value = try await task.value
            guard generation == epoch else { throw CancellationError() }
            return value
        }
        let reader = reader, io = io, structure = structure, generation = epoch
        let task = Task<(ChunkSource?,ChunkSource?),Error> { try await io.run {
            if let structure { return (structure.source(address),nil) }
            return (try reader.source(address),try reader.source(address,folder: "entities"))
        } }
        sources[address] = task; reads += 1
        defer { if generation == epoch { sources[address] = nil } }
        let (source,entities) = try await task.value
        guard generation == epoch else { throw CancellationError() }
        let entry = Entry(source: source,entities: entities,column: nil,touched: clock)
        entries[address] = entry; bytes += entry.bytes
        trim()
        return (source,entities)
    }

    func read(_ address: ColumnAddress) async throws -> ChunkColumn? {
        let (value,entities) = try await receipt(address)
        guard let value else { return nil }
        return try await decode(value,at: address,entities: entities)
    }

    func documentSource(_ address: ColumnAddress) async throws -> DocumentSource? {
        let (terrain,entities) = try await receipt(address)
        guard let terrain else { return nil }
        let column = try await decode(terrain,at: address,entities: entities)
        return DocumentSource(column: column,digest: Data(SHA256.hash(data: terrain.digest+(entities?.digest ?? Data()))))
    }

    private func decode(_ source: ChunkSource,at address: ColumnAddress,entities explicitEntities: ChunkSource? = nil) async throws -> ChunkColumn {
        let entities = explicitEntities ?? entries[address]?.entities
        if let entry = entries[address], entry.source?.digest == source.digest, entry.entities?.digest == entities?.digest,
           let column = entry.column { return column }
        let version = Version(address: address,digest: source.digest,entities: entities?.digest)
        if let task = decoded[version] {
            let generation = epoch
            let value = try await task.value
            guard generation == epoch else { throw CancellationError() }
            return value
        }
        let io = io, structure = structure, generation = epoch
        let task = Task { try await io.run {
            if let column = structure?.columns[address] { return column }
            var column = try AnvilReader.decode(source,address: address)
            if let entities { column.entities = try AnvilReader.entities(entities,address: address) }
            return column
        } }
        decoded[version] = task; decodes += 1
        defer { if generation == epoch { decoded[version] = nil } }
        let column = try await task.value
        guard generation == epoch else { throw CancellationError() }
        if var entry = entries[address], entry.source?.digest == source.digest, entry.entities?.digest == version.entities {
            bytes -= entry.bytes; entry.column = column; bytes += entry.bytes
            entries[address] = entry; trim()
        }
        return column
    }

    func inputs(_ address: ColumnAddress) async throws -> TerrainInputs? {
        try Task.checkCancellation()
        let (value,entities) = try await receipt(address)
        guard let center = value else { return nil }
        var neighbors: [ColumnAddress: ChunkSource] = [:]
        for neighbor in address.neighbors {
            try Task.checkCancellation()
            neighbors[neighbor] = try await source(neighbor)
        }
        return TerrainInputs(address: address,source: center,neighbors: neighbors,entities: entities)
    }

    func neighborhood(_ inputs: TerrainInputs) async throws -> (ChunkColumn,[ColumnAddress: ChunkColumn]) {
        try Task.checkCancellation()
        let column = try await decode(inputs.source,at: inputs.address,entities: inputs.entities)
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

    func refresh(_ persistence: DocumentPersistence) {
        epoch &+= 1
        for task in sources.values { task.cancel() }
        for task in decoded.values { task.cancel() }
        sources.removeAll(); decoded.removeAll(); entries.removeAll(); bytes = 0
        if case .structure(let source) = persistence { structure = source }
    }

    func statistics() -> (reads: Int,hits: Int,bytes: Int,decodes: Int) { (reads,hits,bytes,decodes) }

    private func trim() {
        while bytes > byteLimit, let victim = entries.min(by: { $0.value.touched < $1.value.touched }) {
            bytes -= victim.value.bytes; entries[victim.key] = nil
        }
    }
}
