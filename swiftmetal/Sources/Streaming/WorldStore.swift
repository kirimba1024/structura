import Foundation
import CryptoKit

actor WorldStore {
    private struct Entry {
        let source: ChunkSource?
        let entities: ChunkSource?
        let entitiesLoaded: Bool
        var column: ChunkColumn?
        var touched: UInt64
        var bytes: Int { 128 + (source?.payload.count ?? 0) + (entities?.payload.count ?? 0) + (column.map { $0.byteCount-$0.sourceBytes } ?? 0) }
    }
    private struct Version: Hashable { let address: ColumnAddress; let digest: Data; let entities: Data? }
    private let reader: AnvilReader
    private var structure: StructureSource?
    private var epoch: UInt64 = 0
    private let io = WorkPool(name: "World reading",count: 2)
    private let mapIO = WorkPool(name: "Local map decoding",count: 1)
    private var entries: [ColumnAddress: Entry] = [:]
    private var sources: [ColumnAddress: Task<(ChunkSource?,ChunkSource?,Bool),Error>] = [:]
    private var decoded: [Version: Task<Decoded,Error>] = [:]
    private var clock: UInt64 = 0
    private var bytes = 0
    private let byteLimit: Int
    private var reads = 0, hits = 0, decodes = 0
    private(set) var cachedRevision: UInt64 = 0
    private var catalog: [ColumnAddress: Data]?
    private weak var cartography: MapOverview?
    private var mapMaterials: MaterialLibrary?
    private var mapView = DocumentView()
    private struct VolumeSource {
        let source: ChunkSource
        let entities: ChunkSource?
        let revision: UInt64
        var bytes: Int { source.payload.count+(entities?.payload.count ?? 0)+128 }
    }
    private var volumeSources: [ColumnAddress: VolumeSource] = [:]
    private var volumeEntities: [ColumnAddress: [WorldEntity]] = [:]
    private var volumeBytes = 0
    private var mapCenter = ColumnAddress(x: 0,z: 0)
    private var volumeClock: UInt64 = 0
    private var volumeDecodes = 0
    private struct Decoded: Sendable { let column: ChunkColumn; let map: MapOverviewColumn? }
    private var catalogTask: Task<[ColumnAddress: Data],Error>?

    init(world: URL,byteLimit: Int = 256 << 20,structure: StructureSource? = nil) {
        reader = AnvilReader(world: world); self.structure = structure; self.byteLimit = max(0,byteLimit)
    }

    func source(_ address: ColumnAddress) async throws -> ChunkSource? { try await receipt(address,includeEntities: false).0 }

    private func receipt(_ address: ColumnAddress,includeEntities: Bool = true) async throws -> (ChunkSource?,ChunkSource?) {
        clock &+= 1
        if var entry = entries[address],!includeEntities || entry.entitiesLoaded {
            entry.touched = clock; entries[address] = entry; hits += 1
            if let source = entry.source { rememberVolume(source,entities: entry.entities,at: address) }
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
        let entry = Entry(source: source,entities: entities,entitiesLoaded: entitiesLoaded,column: nil,touched: clock)
        bytes -= entries[address]?.bytes ?? 0
        entries[address] = entry; bytes += entry.bytes
        trim()
        if let source { rememberVolume(source,entities: entities,at: address) }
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
        if let entry = entries[address], entry.source?.digest == source.digest, entry.entities?.digest == entities?.digest,
           let column = entry.column { return column }
        let version = Version(address: address,digest: source.digest,entities: entities?.digest)
        if let task = decoded[version] {
            let generation = epoch
            let value = try await task.value
            guard generation == epoch else { throw CancellationError() }
            return value.column
        }
        let io = io, structure = structure, generation = epoch,materials = mapMaterials,view = mapView
        let task = Task { try await io.run {
            var column = try structure?.columns[address] ?? AnvilReader.decode(source,address: address)
            if let entities { column.entities = try AnvilReader.entities(entities,address: address) }
            var colors: [BlockState: UInt32] = [:]
            let tile = materials.map { MapOverviewColumn.build(view.column(column),materials: $0,colors: &colors,includeVolume: false) }
            return Decoded(column: column,map: tile)
        } }
        decoded[version] = task; decodes += 1
        defer { if generation == epoch { decoded[version] = nil } }
        let result = try await task.value
        let column = result.column
        guard generation == epoch else { throw CancellationError() }
        if entities != nil { volumeEntities[address] = column.entities }
        if var entry = entries[address], entry.source?.digest == source.digest, entry.entities?.digest == version.entities {
            bytes -= entry.bytes; entry.column = column; bytes += entry.bytes
            entries[address] = entry; cachedRevision &+= 1; trim()
        }
        if mapView.revision == view.revision {
            if let tile = result.map { await cartography?.record(tile) }
        } else {
            await updateCartography(view: mapView,affected: [address])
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
        guard let source = volumeSources[address],source.source.digest == terrain,source.entities?.digest == entities else { return }
        volumeEntities[address] = values
    }

    func refresh(_ persistence: DocumentPersistence,affected: Set<ColumnAddress>? = nil) async {
        epoch &+= 1; cachedRevision &+= 1
        for task in sources.values { task.cancel() }
        for task in decoded.values { task.cancel() }
        sources.removeAll(); decoded.removeAll()
        catalogTask?.cancel(); catalogTask = nil; catalog = nil
        if case .world = persistence,let affected {
            for address in affected {
                bytes -= entries.removeValue(forKey: address)?.bytes ?? 0
                volumeBytes -= volumeSources.removeValue(forKey: address)?.bytes ?? 0
                volumeEntities[address] = nil
            }
        } else {
            entries.removeAll(); bytes = 0
            volumeSources.removeAll(); volumeBytes = 0
            volumeEntities.removeAll()
            if case .structure(let source) = persistence { structure = source }
        }
        await cartography?.invalidateSurfaceSources(in: affected)
    }

    func setCartographyCenter(_ center: ColumnAddress) {
        guard mapCenter != center else { return }
        mapCenter = center
        for address in Array(volumeSources.keys) where abs(address.x-center.x) > TerrainRange.chunks || abs(address.z-center.z) > TerrainRange.chunks {
            volumeBytes -= volumeSources.removeValue(forKey: address)!.bytes
            volumeEntities[address] = nil
        }
        for (address,entry) in entries { if let source = entry.source { rememberVolume(source,entities: entry.entities,at: address) } }
    }

    private func rememberVolume(_ source: ChunkSource,entities: ChunkSource?,at address: ColumnAddress) {
        guard mapMaterials != nil,abs(address.x-mapCenter.x) <= TerrainRange.chunks,abs(address.z-mapCenter.z) <= TerrainRange.chunks else { return }
        let entities = entities ?? (volumeSources[address]?.source.digest == source.digest ? volumeSources[address]?.entities : nil)
        if let old = volumeSources[address],old.source.digest == source.digest,old.entities?.digest == entities?.digest { return }
        volumeClock &+= 1
        volumeBytes -= volumeSources[address]?.bytes ?? 0
        let value = VolumeSource(source: source,entities: entities,revision: volumeClock)
        volumeSources[address] = value; volumeBytes += value.bytes
        while volumeBytes > 64 << 20,let oldest = volumeSources.min(by: { $0.value.revision < $1.value.revision }) {
            volumeBytes -= oldest.value.bytes; volumeSources[oldest.key] = nil
        }
    }

    func cartographySignature(_ addresses: [ColumnAddress]) -> UInt64 {
        addresses.reduce(UInt64(14695981039346656037)) { ($0 ^ (volumeSources[$1]?.revision ?? 0)) &* 1099511628211 }
    }

    func cartographyColumns(_ addresses: [ColumnAddress]) async throws -> [ColumnAddress: ChunkColumn] {
        var result = cachedColumns(addresses)
        let missing = addresses.compactMap { address -> (ColumnAddress,VolumeSource)? in
            guard result[address] == nil,let value = volumeSources[address] else { return nil }
            return (address,value)
        }
        guard !missing.isEmpty else { return result }
        volumeDecodes += missing.count
        let structure = structure
        let decoded = try await mapIO.runCancellable { check in
            var columns: [ColumnAddress: ChunkColumn] = [:]
            for (address,value) in missing {
                try check()
                var column = try structure?.columns[address] ?? AnvilReader.decode(value.source,address: address)
                if let entities = value.entities { column.entities = try AnvilReader.entities(entities,address: address) }
                columns[address] = column
            }
            return columns
        }
        result.merge(decoded) { old,_ in old }
        return result
    }

    var recordsCartography: Bool { cartography != nil }

    func cartographyEntities(_ addresses: [ColumnAddress],view: DocumentView) -> [WorldEntity] {
        addresses.flatMap { address in
            let column = ChunkColumn(address: address,dataVersion: 3955,sections: [:],sourceBytes: 0,fingerprint: 0,
                entities: volumeEntities[address] ?? entries[address]?.column?.entities ?? [])
            return view.column(column).entities
        }
    }

    func cartographyStatistics() -> (sources: Int,bytes: Int,decodes: Int) {
        (volumeSources.count,volumeBytes,volumeDecodes)
    }

    func configureCartography(materials: MaterialLibrary,history: MapOverview,view: DocumentView) async {
        mapMaterials = materials; cartography = history
        for (address,entry) in entries { if let source = entry.source { rememberVolume(source,entities: entry.entities,at: address) } }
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
