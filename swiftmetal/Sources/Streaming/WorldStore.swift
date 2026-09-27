import Foundation

actor WorldStore {
    private let reader: AnvilReader
    private let io: WorkPool
    private var columns: [ColumnAddress: ChunkColumn] = [:]
    private var missing = Set<ColumnAddress>()
    private var pending: [ColumnAddress: Task<ChunkColumn?, Error>] = [:]
    private var touched: [ColumnAddress: UInt64] = [:]
    private var clock: UInt64 = 0
    private var bytes = 0
    private let byteLimit: Int
    private(set) var reads = 0
    private(set) var hits = 0

    init(world: URL, byteLimit: Int = 256 << 20) {
        reader = AnvilReader(world: world)
        io = WorkPool(name: "World reading", count: 2)
        self.byteLimit = byteLimit
    }

    func read(_ address: ColumnAddress) async throws -> ChunkColumn? {
        clock &+= 1; touched[address] = clock
        if let column = columns[address] { hits += 1; return column }
        if missing.contains(address) { hits += 1; return nil }
        if let task = pending[address] { hits += 1; return try await task.value }
        let reader = reader, io = io
        let task = Task { try await io.run { try reader.read(address) } }
        pending[address] = task; reads += 1
        do {
            let column = try await task.value
            pending[address] = nil
            if let column {
                columns[address] = column; bytes += column.byteCount
            } else { missing.insert(address) }
            trim()
            return column
        } catch { pending[address] = nil; touched[address] = nil; throw error }
    }

    func neighborhood(_ address: ColumnAddress) async throws -> (ChunkColumn?, [ColumnAddress: ChunkColumn]) {
        try Task.checkCancellation()
        guard let center = try await read(address) else { return (nil, [:]) }
        var neighbors: [ColumnAddress: ChunkColumn] = [:]
        for neighbor in address.neighbors {
            try Task.checkCancellation()
            if let column = try await read(neighbor) { neighbors[neighbor] = column }
        }
        return (center, neighbors)
    }

    func statistics() -> (reads: Int, hits: Int, bytes: Int) { (reads,hits,bytes) }

    private func trim() {
        if bytes > byteLimit {
            let victims = columns.keys.sorted { touched[$0,default:0] < touched[$1,default:0] }
            for address in victims {
                if bytes <= byteLimit { break }
                if let old = columns.removeValue(forKey: address) { bytes -= old.byteCount }
                touched[address] = nil
            }
        }
        if missing.count > 8192 { missing.removeAll(keepingCapacity: true) }
        if touched.count > columns.count + pending.count + 16384 {
            touched = touched.filter { columns[$0.key] != nil || pending[$0.key] != nil }
        }
    }
}
