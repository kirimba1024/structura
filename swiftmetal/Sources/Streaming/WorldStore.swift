import Foundation
import CryptoKit

actor WorldStore {
    private typealias Entry = WorldStoreEntry
    private struct Version: Hashable { let address: ColumnAddress; let digest: Data; let entities: Data? }
    private let reader: AnvilReader
    private var structure: StructureSource?
    private var epoch: UInt64 = 0
    private let io = WorkPool(name: "World reading",count: 2)
    private let mapIO: WorkPool
    private var entries: [ColumnAddress: Entry] = [:]
    private var sources: [ColumnAddress: Task<(ChunkSource?,ChunkSource?,Bool),Error>] = [:]
    private var decoded: [Version: Task<Decoded,Error>] = [:]
    private var terrainDecoded: [Version: Task<ChunkColumn,Error>] = [:]
    private var clock: UInt64 = 0
    private var bytes = 0
    private let byteLimit: Int
    private var reads = 0, hits = 0, decodes = 0
    private(set) var cachedRevision: UInt64 = 0
    private var catalog: [ColumnAddress: Data]?
    private weak var cartography: MapOverview?
    private var mapMaterials: MaterialLibrary?
    private var mapView = DocumentView()
    private var cartographySources = WorldCartographySources()
    private var volumeDecodes = 0
    private struct Decoded: Sendable { let column: ChunkColumn; let map: MapOverviewColumn? }
    private struct CartographyRequest: Sendable {
        let address: ColumnAddress
        let source: WorldCartographySources.Source
        let cached: Entry
    }
    private var catalogTask: Task<[ColumnAddress: Data],Error>?

    init(world: URL,byteLimit: Int = 256 << 20,structure: StructureSource? = nil,
         mapIO: WorkPool = WorkPool(name: "Local map decoding",count: 1)) {
        reader = AnvilReader(world: world)
        self.structure = structure
        self.byteLimit = max(0,byteLimit)
        self.mapIO = mapIO
    }

    func source(_ address: ColumnAddress) async throws -> ChunkSource? { try await receipt(address,includeEntities: false).0 }

    private func receipt(_ address: ColumnAddress,includeEntities: Bool = true) async throws -> (ChunkSource?,ChunkSource?) {
        clock &+= 1
        if var entry = entries[address],!includeEntities || entry.entitiesLoaded {
            entry.touched = clock; entries[address] = entry; hits += 1
            if let source = entry.source { rememberVolume(source,entities: entry.entities,entitiesLoaded: entry.entitiesLoaded,at: address) }
            return (entry.source,entry.entities)
        }
        if let task = sources[address] {
            let generation = epoch
            hits += 1
            let value = try await task.value
            guard generation == epoch else { throw CancellationError() }
            if includeEntities && !value.2 {
                while sources[address] != nil {
                    await Task.yield()
                    guard generation == epoch else { throw CancellationError() }
                }
                return try await receipt(address)
            }
            return (value.0,value.1)
        }
        let cached = entries[address]
        let reader = reader, io = io, structure = structure, generation = epoch
        let task = Task<(ChunkSource?,ChunkSource?,Bool),Error> { try await io.run {
            if let structure { return (structure.source(address),nil,true) }
            let source = try cached?.source ?? reader.source(address)
            let entities = includeEntities ? try reader.source(address,folder: "entities") : nil
            return (source,entities,includeEntities)
        } }
        sources[address] = task; reads += 1
        defer { if generation == epoch { sources[address] = nil } }
        let (source,entities,entitiesLoaded) = try await task.value
        guard generation == epoch else { throw CancellationError() }
        let entry = Entry(source: source,entities: entities,entitiesLoaded: entitiesLoaded,touched: clock,reusing: entries[address])
        retain(entry,at: address)
        if let source { rememberVolume(source,entities: entities,entitiesLoaded: entitiesLoaded,at: address) }
        return (source,entities)
    }

    func cachedColumns(_ addresses: [ColumnAddress]) -> [ColumnAddress: ChunkColumn] {
        Dictionary(uniqueKeysWithValues: addresses.compactMap { address in entries[address]?.column.map { (address,$0) } })
    }

    func read(_ address: ColumnAddress) async throws -> ChunkColumn? {
        let (value,entities) = try await receipt(address)
        guard let value else { return nil }
        return try await decode(value,at: address,entities: entities)
    }

    func readTerrain(_ address: ColumnAddress) async throws -> ChunkColumn? {
        let (source,_) = try await receipt(address,includeEntities: false)
        guard let source else { return nil }
        return try await decode(source,at: address,entities: nil)
    }

    func documentSource(_ address: ColumnAddress) async throws -> DocumentSource? {
        let (terrain,entities) = try await receipt(address)
        guard let terrain else { return nil }
        let column = try await decode(terrain,at: address,entities: entities)
        return DocumentSource(column: column,digest: Data(SHA256.hash(data: terrain.digest+(entities?.digest ?? Data()))))
    }

    private func decode(_ source: ChunkSource,at address: ColumnAddress,entities: ChunkSource?) async throws -> ChunkColumn {
        if let entry = entries[address],entry.source?.digest == source.digest,
           let column = entry.column(using: entities) { return column }
        let version = Version(address: address,digest: source.digest,entities: entities?.digest)
        if let task = decoded[version] {
            let generation = epoch
            let value = try await task.value
            guard generation == epoch else { throw CancellationError() }
            return value.column
        }
        let io = io,generation = epoch,materials = mapMaterials,view = mapView
        let task = Task {
            let terrain = try await decodeTerrain(source,at: address)
            return try await io.run {
                var column = terrain
                if let entities { column.entities = try AnvilReader.entities(entities,address: address) }
                var colors: [BlockState: UInt32] = [:]
                let tile = materials.map { MapOverviewColumn.build(view.column(column),materials: $0,colors: &colors,includeVolume: false) }
                return Decoded(column: column,map: tile)
            }
        }
        decoded[version] = task
        defer { if generation == epoch { decoded[version] = nil } }
        let result = try await task.value
        let column = result.column
        guard generation == epoch else { throw CancellationError() }
        if entities != nil {
            acceptCartographyEntities(column.entities,at: address,terrain: source.digest,entities: entities?.digest)
        }
        if var entry = entries[address], entry.source?.digest == source.digest, entry.entities?.digest == version.entities {
            if entities != nil { entry.entityValues = column.entities }
            retain(entry,at: address)
            cachedRevision &+= 1
        }
        if mapView.revision == view.revision {
            if let tile = result.map { await cartography?.record(tile) }
        } else {
            await updateCartography(view: mapView,affected: [address])
        }
        return column
    }

    private func decodeTerrain(_ source: ChunkSource,at address: ColumnAddress) async throws -> ChunkColumn {
        if let entry = entries[address],entry.source?.digest == source.digest,let terrain = entry.terrain { return terrain }
        let version = Version(address: address,digest: source.digest,entities: nil)
        let generation = epoch
        if let task = terrainDecoded[version] {
            let column = try await task.value
            guard generation == epoch else { throw CancellationError() }
            return column
        }
        let io = io,structure = structure
        let task = Task { try await io.run { try structure?.columns[address] ?? AnvilReader.decode(source,address: address) } }
        terrainDecoded[version] = task
        decodes += 1
        defer { if generation == epoch { terrainDecoded[version] = nil } }
        let column = try await task.value
        guard generation == epoch else { throw CancellationError() }
        if var entry = entries[address],entry.source?.digest == source.digest {
            entry.terrain = column
            retain(entry,at: address)
            cachedRevision &+= 1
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
            if let source = inputs.neighbors[address] { neighbors[address] = try await decode(source,at: address,entities: nil) }
        }
        return (column,neighbors)
    }

    func neighborhood(_ address: ColumnAddress) async throws -> (ChunkColumn?,[ColumnAddress: ChunkColumn]) {
        guard let inputs = try await inputs(address) else { return (nil,[:]) }
        let (column,neighbors) = try await neighborhood(inputs)
        return (column,neighbors)
    }

    func prepareCachedCartography(_ inputs: TerrainInputs) async {
        await cartography?.offerCachedSource(inputs.source,at: inputs.address,view: mapView,entities: inputs.entities)
    }

    func acceptCartographyEntities(_ values: [WorldEntity],at address: ColumnAddress,terrain: Data,entities: Data?) {
        cartographySources.acceptEntities(values,at: address,terrain: terrain,entities: entities)
    }

    func refresh(_ persistence: DocumentPersistence,affected: Set<ColumnAddress>? = nil) async {
        epoch &+= 1
        cachedRevision &+= 1
        for task in sources.values { task.cancel() }
        for task in decoded.values { task.cancel() }
        for task in terrainDecoded.values { task.cancel() }
        sources.removeAll()
        decoded.removeAll()
        terrainDecoded.removeAll()
        catalogTask?.cancel()
        catalogTask = nil
        catalog = nil
        if case .world = persistence,let affected {
            for address in affected {
                bytes -= entries.removeValue(forKey: address)?.bytes ?? 0
            }
            cartographySources.invalidate(affected)
        } else {
            entries.removeAll()
            bytes = 0
            cartographySources.invalidate(nil)
            if case .structure(let source) = persistence { structure = source }
        }
        await cartography?.invalidateSurfaceSources(in: affected)
    }

    func setCartographyCenter(_ center: ColumnAddress) {
        guard cartographySources.setCenter(center) else { return }
        for (address,entry) in entries { if let source = entry.source { rememberVolume(source,entities: entry.entities,entitiesLoaded: entry.entitiesLoaded,at: address) } }
    }

    private func rememberVolume(_ source: ChunkSource,entities: ChunkSource?,entitiesLoaded: Bool,at address: ColumnAddress) {
        guard mapMaterials != nil else { return }
        cartographySources.remember(source,entities: entities,entitiesLoaded: entitiesLoaded,at: address)
    }

    func cartographySignature(_ addresses: [ColumnAddress]) -> UInt64 {
        cartographySources.signature(addresses)
    }

    func cartographyColumns(_ addresses: [ColumnAddress]) async throws -> [ColumnAddress: ChunkColumn] {
        var result: [ColumnAddress: ChunkColumn] = [:]
        var missing: [CartographyRequest] = []
        for address in addresses {
            guard let source = cartographySources[address] else {
                guard mapMaterials == nil || cartographySources.contains(address),
                      var entry = entries[address],let column = entry.column else { continue }
                clock &+= 1
                entry.touched = clock
                entries[address] = entry
                result[address] = column
                continue
            }
            clock &+= 1
            let entry = Entry(source: source.terrain,entities: source.entities,entitiesLoaded: source.entitiesLoaded,touched: clock,reusing: entries[address])
            if let column = entry.column {
                result[address] = column
                retain(entry,at: address)
            } else {
                missing.append(CartographyRequest(address: address,source: source,cached: entry))
            }
        }
        guard !missing.isEmpty else { return result }
        volumeDecodes += missing.filter { $0.cached.terrain == nil }.count
        let structure = structure,generation = epoch
        let decoded = try await mapIO.runCancellable { [missing] check in
            var columns: [ColumnAddress: Entry] = [:]
            for request in missing {
                try check()
                var entry = request.cached
                if entry.terrain == nil {
                    entry.terrain = try structure?.columns[request.address] ?? AnvilReader.decode(request.source.terrain,address: request.address)
                }
                if let entities = request.source.entities { entry.entityValues = try AnvilReader.entities(entities,address: request.address) }
                columns[request.address] = entry
            }
            return columns
        }
        try Task.checkCancellation()
        guard generation == epoch else { throw CancellationError() }
        for request in missing {
            guard cartographySources[request.address]?.revision == request.source.revision else { throw CancellationError() }
        }
        for request in missing {
            guard var entry = decoded[request.address],let column = entry.column else {
                throw CancellationError()
            }
            clock &+= 1
            entry.touched = clock
            result[request.address] = column
            retain(entry,at: request.address)
            if request.source.entitiesLoaded {
                acceptCartographyEntities(column.entities,at: request.address,terrain: request.source.terrain.digest,entities: request.source.entities?.digest)
            }
        }
        cachedRevision &+= 1
        return result
    }

    var recordsCartography: Bool { cartography != nil }

    func cartographyEntities(_ addresses: [ColumnAddress],view: DocumentView) -> [WorldEntity] {
        addresses.flatMap { address in
            let column = ChunkColumn(address: address,dataVersion: 3955,sections: [:],sourceBytes: 0,fingerprint: 0,
                entities: cartographySources[address]?.entityValues ?? entries[address]?.column?.entities ?? [])
            return view.column(column).entities
        }
    }

    func cartographyStatistics() -> (sources: Int,bytes: Int,decodes: Int) {
        (cartographySources.count,cartographySources.bytes,volumeDecodes)
    }

    func configureCartography(materials: MaterialLibrary,history: MapOverview,view: DocumentView) async {
        mapMaterials = materials; cartography = history
        for (address,entry) in entries { if let source = entry.source { rememberVolume(source,entities: entry.entities,entitiesLoaded: entry.entitiesLoaded,at: address) } }
        await updateCartography(view: view,affected: Set(entries.keys))
    }

    func updateCartography(view: DocumentView,affected: Set<ColumnAddress>) async {
        mapView = view
        if !affected.isEmpty { cachedRevision &+= 1 }
        guard let materials = mapMaterials,let cartography else { return }
        await cartography.invalidateSurfaceSources(in: affected)
        let columns = affected.compactMap { entries[$0]?.column ?? view.created[$0] }
        for column in columns {
            guard let tile = try? await io.run({
                var colors: [BlockState: UInt32] = [:]
                return MapOverviewColumn.build(view.column(column),materials: materials,colors: &colors,includeVolume: false)
            }) else { continue }
            guard mapView.revision == view.revision else { return }
            await cartography.record(tile)
        }
    }

    func statistics() -> (reads: Int,hits: Int,bytes: Int,decodes: Int) { (reads,hits,bytes,decodes) }

    private func retain(_ entry: Entry,at address: ColumnAddress) {
        bytes += entry.bytes-(entries[address]?.bytes ?? 0)
        entries[address] = entry
        trim()
    }

    private func trim() {
        while bytes > byteLimit, let victim = entries.min(by: { $0.value.touched < $1.value.touched }) {
            bytes -= victim.value.bytes; entries[victim.key] = nil
        }
    }
}

extension WorldStore {
    func mapCatalog() async throws -> [ColumnAddress: Data] {
        if let structure { return structure.columns.mapValues { Data("\($0.fingerprint)".utf8) } }
        if let catalog { return catalog }
        let generation = epoch
        let task: Task<[ColumnAddress: Data],Error>
        if let pending = catalogTask { task = pending }
        else {
            let reader = reader,io = io
            task = Task { try await io.run { try reader.mapCatalog() } }
            catalogTask = task
        }
        defer { if generation == epoch { catalogTask = nil } }
        let result = try await task.value
        guard generation == epoch else { throw CancellationError() }
        catalog = result
        return result
    }
}
