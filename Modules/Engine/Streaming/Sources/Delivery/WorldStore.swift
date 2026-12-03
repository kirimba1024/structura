import Assets
import Concurrency
import Document
import Foundation
import MapsCore
import Meshing
import WorldFiles
import WorldModel

package actor WorldStore {
    package typealias Entry = WorldStoreEntry
    private struct Version: Hashable {
        let address: ColumnAddress
        let digest: Data
        let entities: Data?
    }
    private let reader: AnvilReader
    package var structure: StructureSource?
    package var epoch: UInt64 = 0
    private let io: WorkPool
    package let mapIO: WorkPool
    package var entries: [ColumnAddress: Entry] = [:]
    package var order = RecencyOrder<ColumnAddress>()
    private struct SourceRead {
        let id = UUID()
        let task: Task<(ChunkSource?, ChunkSource?, Bool), Error>
    }
    private var sources: [ColumnAddress: SourceRead] = [:]
    private var decoded: [Version: Task<Decoded, Error>] = [:]
    private var terrainDecoded: [Version: Task<ChunkColumn, Error>] = [:]
    final class ReadScope {
        var valid = true
        var users = 0
    }
    struct TerrainRead {
        let inputs: TerrainInputs?
        fileprivate let scopes: [ReadScope]

        func check(in _: isolated WorldStore) throws {
            try Task.checkCancellation()
            guard scopes.allSatisfy(\.valid) else { throw CancellationError() }
        }
    }
    private var scopes: [ColumnAddress: ReadScope] = [:]
    package var clock: UInt64 = 0
    private var bytes = 0
    private let byteLimit: Int
    private var reads = 0, hits = 0, decodes = 0
    package var cachedRevision: UInt64 = 0
    private var catalog: [ColumnAddress: Data]?
    private weak var cartography: MapOverview?
    package var mapMaterials: MaterialLibrary?
    private var mapView = DocumentView()
    package var cartographySources = WorldCartographySources()
    var cartographyKnowledge: [ColumnAddress: CartographyKnowledge] = [:]
    package let mapVolumes = MapVolumeCache()
    package var volumeDecodes = 0
    private var mapIssueHandler: @MainActor @Sendable (MapIssue) -> Void = { _ in }
    private var mapConfiguration: UInt64 = 0
    private struct Decoded: Sendable {
        let column: ChunkColumn
        let entities: EntityChunkRecords?
    }
    private var catalogTask: Task<[ColumnAddress: Data], Error>?
    private(set) var sourceGeneration: UInt64 = 0

    package init(
        world: URL, byteLimit: Int = 256 << 20, structure: StructureSource? = nil, cartographyByteLimit: Int = 64 << 20,
        mapIO: WorkPool = WorkPool(name: "Local map decoding", count: 1),
        io: WorkPool = WorkPool(name: "World reading", count: 2)
    ) {
        reader = AnvilReader(world: world)
        self.structure = structure
        self.byteLimit = max(0, byteLimit)
        self.cartographySources = WorldCartographySources(byteLimit: cartographyByteLimit)
        self.mapIO = mapIO
        self.io = io
    }

    package func source(_ address: ColumnAddress) async throws -> ChunkSource? { try await receipt(address, includeEntities: false).0 }

    func beginRead(at address: ColumnAddress) -> ReadScope {
        let scope = scopes[address] ?? ReadScope()
        scope.users += 1
        scopes[address] = scope
        return scope
    }

    func endRead(_ scope: ReadScope, at address: ColumnAddress) {
        scope.users -= 1
        if scope.users == 0, scopes[address] === scope { scopes[address] = nil }
    }

    private func receipt(_ address: ColumnAddress, includeEntities: Bool = true) async throws -> (ChunkSource?, ChunkSource?) {
        clock &+= 1
        if var entry = entries[address], !includeEntities || entry.entitiesLoaded {
            entry.touched = clock
            entries[address] = entry
            order.touch(address)
            hits += 1
            if let source = entry.source { rememberVolume(source, entities: entry.entities, entitiesLoaded: entry.entitiesLoaded, at: address) }
            return (entry.source, entry.entities)
        }
        let scope = beginRead(at: address)
        defer { endRead(scope, at: address) }
        let pending: SourceRead
        if let existing = sources[address] {
            hits += 1
            pending = existing
        } else {
            let cached = entries[address]
            let reader = reader
            let io = io
            let structure = structure
            pending = SourceRead(
                task: Task {
                    try await io.run {
                        if let structure { return (structure.source(address), nil, true) }
                        let source = try cached?.source ?? reader.source(address)
                        let entities = includeEntities ? try reader.source(address, folder: "entities") : nil
                        return (source, entities, includeEntities)
                    }
                })
            sources[address] = pending
            reads += 1
        }
        let value: (ChunkSource?, ChunkSource?, Bool)
        do { value = try await pending.task.value } catch {
            if sources[address]?.id == pending.id { sources[address] = nil }
            throw error
        }
        guard scope.valid else { throw CancellationError() }
        if sources[address]?.id == pending.id {
            sources[address] = nil
            let entry = Entry(source: value.0, entities: value.1, entitiesLoaded: value.2, touched: clock, reusing: entries[address])
            retain(entry, at: address)
            if let source = value.0 { rememberVolume(source, entities: value.1, entitiesLoaded: value.2, at: address) }
        }
        if includeEntities && !value.2 { return try await receipt(address) }
        return (value.0, value.1)
    }

    package func cachedColumns(_ addresses: [ColumnAddress], requiringEntities: Bool = false) -> [ColumnAddress: ChunkColumn] {
        addresses.reduce(into: [:]) { columns, address in
            guard let entry = entries[address], !requiringEntities || entry.entitiesLoaded else { return }
            columns[address] = entry.column
        }
    }

    package func read(_ address: ColumnAddress) async throws -> ChunkColumn? {
        let (value, entities) = try await receipt(address)
        guard let value else { return nil }
        return try await decode(value, at: address, entities: entities)
    }

    package func readTerrain(_ address: ColumnAddress) async throws -> ChunkColumn? {
        let (source, _) = try await receipt(address, includeEntities: false)
        guard let source else { return nil }
        return try await decode(source, at: address, entities: nil)
    }

    package func documentSource(_ address: ColumnAddress) async throws -> DocumentSource? {
        let (terrain, entities) = try await receipt(address)
        guard let terrain else { return nil }
        let column = try await decode(terrain, at: address, entities: entities)
        return DocumentSource(column: column, digest: AnvilReader.documentDigest(terrain: terrain, entities: entities))
    }

    private func decode(_ source: ChunkSource, at address: ColumnAddress, entities: ChunkSource?) async throws -> ChunkColumn {
        if let entry = entries[address], entry.source?.digest == source.digest,
            let column = entry.column(using: entities)
        {
            return column
        }
        let scope = beginRead(at: address)
        defer { endRead(scope, at: address) }
        let version = Version(address: address, digest: source.digest, entities: entities?.digest)
        if let task = decoded[version] {
            let value = try await task.value
            guard scope.valid else { throw CancellationError() }
            return value.column
        }
        let io = io
        let task = Task {
            let terrain = try await decodeTerrain(source, at: address)
            return try await io.run {
                let records = try entities.map { try AnvilReader.entityRecords($0, address: address) }
                let column = records?.applying(to: terrain) ?? terrain
                return Decoded(column: column, entities: records)
            }
        }
        decoded[version] = task
        defer { if scope.valid { decoded[version] = nil } }
        let result: Decoded
        do { result = try await task.value } catch WorldError.notGenerated {
            throw WorldError.notGenerated
        } catch let error as WorldError {
            if scope.valid { discardFailedReceipt(terrain: source.digest, entities: entities?.digest, at: address) }
            throw error
        }
        let column = result.column
        guard scope.valid else { throw CancellationError() }
        if entities != nil {
            acceptCartographyEntities(
                column.entities, at: address, terrain: source.digest, entities: entities?.digest, quarantined: result.entities?.quarantined,
                version: result.entities?.version)
        }
        if var entry = entries[address], entry.source?.digest == source.digest, entry.entities?.digest == version.entities {
            if entities != nil {
                entry.entityValues = column.entities
                entry.entityQuarantined = result.entities?.quarantined
                entry.entityVersion = result.entities?.version
            }
            retain(entry, at: address)
            cachedRevision &+= 1
        }
        if let cartography {
            let mapEntities = cartographySources[address]?.entities ?? entities
            await cartography.offerCachedSource(
                MapSurfaceSource(
                    address: address, source: source, entities: mapEntities, view: mapView, column: column,
                    entityRecords: mapEntities?.digest == entities?.digest ? result.entities : nil))
        }
        guard scope.valid else { throw CancellationError() }
        return column
    }

    private func decodeTerrain(_ source: ChunkSource, at address: ColumnAddress) async throws -> ChunkColumn {
        if let entry = entries[address], entry.source?.digest == source.digest, let terrain = entry.terrain { return terrain }
        let version = Version(address: address, digest: source.digest, entities: nil)
        let scope = beginRead(at: address)
        defer { endRead(scope, at: address) }
        if let task = terrainDecoded[version] {
            let column = try await task.value
            guard scope.valid else { throw CancellationError() }
            return column
        }
        let io = io
        let structure = structure
        let task = Task {
            let column: ChunkColumn? = try await io.run {
                do { return try structure?.columns[address] ?? AnvilReader.decode(source, address: address) } catch WorldError.notGenerated {
                    return nil
                }
            }
            guard let column else { throw WorldError.notGenerated }
            return column
        }
        terrainDecoded[version] = task
        decodes += 1
        defer { if scope.valid { terrainDecoded[version] = nil } }
        let column: ChunkColumn
        do { column = try await task.value } catch WorldError.notGenerated {
            throw WorldError.notGenerated
        } catch let error as WorldError {
            if scope.valid { discardFailedReceipt(terrain: source.digest, at: address) }
            throw error
        }
        guard scope.valid else { throw CancellationError() }
        acceptCartographyFingerprint(column.fingerprint, at: address, terrain: source.digest, validatedRead: true)
        if var entry = entries[address], entry.source?.digest == source.digest {
            entry.terrain = column
            retain(entry, at: address)
            cachedRevision &+= 1
        }
        return column
    }

    func withTerrainRead<Result: Sendable>(
        _ address: ColumnAddress, includeAbsent: Bool = false,
        _ use: @Sendable (isolated WorldStore, TerrainRead) async throws -> Result
    ) async throws -> Result {
        try Task.checkCancellation()
        let center = beginRead(at: address)
        defer { endRead(center, at: address) }
        let (terrain, entities) = try await receipt(address)
        guard center.valid else { throw CancellationError() }
        let neighbors = terrain != nil || includeAbsent ? address.neighbors : []
        var scopes = [center]
        for neighbor in neighbors { scopes.append(beginRead(at: neighbor)) }
        defer { for (address, scope) in zip(neighbors, scopes.dropFirst()) { endRead(scope, at: address) } }
        var inputs: TerrainInputs?
        if let terrain {
            var sources: [ColumnAddress: ChunkSource] = [:]
            for neighbor in neighbors {
                try Task.checkCancellation()
                sources[neighbor] = try await source(neighbor)
            }
            inputs = TerrainInputs(address: address, source: terrain, neighbors: sources, entities: entities)
        }
        let read = TerrainRead(inputs: inputs, scopes: scopes)
        try read.check(in: self)
        do {
            let result = try await use(self, read)
            try read.check(in: self)
            return result
        } catch {
            try read.check(in: self)
            throw error
        }
    }

    package func inputs(_ address: ColumnAddress) async throws -> TerrainInputs? {
        try await withTerrainRead(address) { _, read in read.inputs }
    }

    func neighborhood(_ read: TerrainRead) async throws -> (ChunkColumn?, [ColumnAddress: ChunkColumn]) {
        try read.check(in: self)
        guard let inputs = read.inputs else { return (nil, [:]) }
        let column = try await decode(inputs.source, at: inputs.address, entities: inputs.entities)
        var neighbors: [ColumnAddress: ChunkColumn] = [:]
        for address in inputs.address.neighbors {
            try read.check(in: self)
            if let source = inputs.neighbors[address] {
                do { neighbors[address] = try await decode(source, at: address, entities: nil) } catch WorldError.notGenerated {}
            }
        }
        try read.check(in: self)
        return (column, neighbors)
    }

    package func neighborhood(_ address: ColumnAddress) async throws -> (ChunkColumn?, [ColumnAddress: ChunkColumn]) {
        try await withTerrainRead(address) { store, read in try await store.neighborhood(read) }
    }

    func prepareCachedCartography(_ read: TerrainRead) async throws {
        try read.check(in: self)
        guard let inputs = read.inputs, let cartography else { return }
        let entry = entries[inputs.address].flatMap { $0.source?.digest == inputs.source.digest ? $0 : nil }
        let request = MapSurfaceSource(
            address: inputs.address, source: inputs.source, entities: inputs.entities, view: mapView,
            volume: mapVolumes.volume(at: inputs.address, digest: inputs.source.digest),
            column: entry?.terrain ?? structure?.columns[inputs.address],
            entityRecords: entry.flatMap { entry in
                entry.entities?.digest == inputs.entities?.digest
                    ? entry.entityValues.map { EntityChunkRecords(values: $0, quarantined: entry.entityQuarantined, version: entry.entityVersion ?? .unknown) }
                    : nil
            })
        await cartography.offerCachedSource(request)
    }

    package func acceptCartographyEntities(
        _ values: [WorldEntity], at address: ColumnAddress, terrain: Data, entities: Data?, quarantined: [QuarantinedRecord]? = nil,
        version: EntityVersion? = nil
    ) {
        cartographySources.acceptEntities(values, at: address, terrain: terrain, entities: entities, quarantined: quarantined, version: version)
    }

    package func refresh(_ persistence: any DocumentBacking, affected: Set<ColumnAddress>? = nil) async {
        let affected = persistence.isWorld ? affected : nil
        if affected == nil { epoch &+= 1 }
        cachedRevision &+= 1
        for (address, scope) in scopes where affected?.contains(address) ?? true {
            scope.valid = false
            scopes[address] = nil
        }
        for (address, read) in sources where affected?.contains(address) ?? true {
            read.task.cancel()
            sources[address] = nil
        }
        for (version, task) in decoded where affected?.contains(version.address) ?? true {
            task.cancel()
            decoded[version] = nil
        }
        for (version, task) in terrainDecoded where affected?.contains(version.address) ?? true {
            task.cancel()
            terrainDecoded[version] = nil
        }
        sourceGeneration &+= 1
        catalogTask?.cancel()
        catalogTask = nil
        catalog = nil
        if let affected {
            for address in affected {
                if cartographySources.contains(address),
                    cartographyKnowledge[address] != nil || mapMaterials != nil && entries[address]?.terrain != nil
                {
                    cartographyKnowledge[address] = .needsReload
                }
                bytes -= entries.removeValue(forKey: address)?.bytes ?? 0
                order.remove(address)
            }
            cartographySources.invalidate(affected)
            mapVolumes.invalidate(affected)
        } else {
            entries.removeAll()
            order.removeAll()
            bytes = 0
            cartographySources.invalidate(nil)
            cartographyKnowledge.removeAll()
            mapVolumes.invalidate(nil)
            if let source = DocumentPersistence.installedStructure(in: persistence) { structure = source }
        }
        await cartography?.invalidateSurfaceSources(in: affected)
    }

    package func setCartographyCenter(_ center: ColumnAddress) async {
        guard cartographySources.setCenter(center) else { return }
        cartographyKnowledge = cartographyKnowledge.filter { cartographySources.contains($0.key) }
        mapVolumes.setCenter(center)
        for (address, entry) in entries {
            if let source = entry.source { rememberVolume(source, entities: entry.entities, entitiesLoaded: entry.entitiesLoaded, at: address) }
        }
        await cartography?.setLocalCenter(center)
        let addresses = entries.keys.filter { cartographySources.contains($0) }.sorted {
            let a = abs($0.x - center.x) + abs($0.z - center.z)
            let b = abs($1.x - center.x) + abs($1.z - center.z)
            return a == b ? $0 < $1 : a < b
        }
        await prepareCartographySurface(addresses)
    }

    package func prepareCartographySurface(_ addresses: [ColumnAddress]) async {
        guard let cartography else { return }
        let generation = epoch
        let view = mapView
        for address in addresses {
            guard !Task.isCancelled, generation == epoch, view.revision == mapView.revision else { return }
            guard let source = cartographySources[address], !source.unavailable else { continue }
            let entry = entries[address].flatMap { $0.source?.digest == source.terrain.digest ? $0 : nil }
            let volume = mapVolumes.volume(at: address, digest: source.terrain.digest)
            let request = MapSurfaceSource(
                address: address, source: source.terrain, entities: source.entities, view: view, volume: volume,
                column: entry?.terrain ?? structure?.columns[address],
                entityRecords: source.entityValues.map {
                    EntityChunkRecords(values: $0, quarantined: source.entityQuarantined, version: source.entityVersion ?? .unknown)
                })
            await cartography.offerCachedSource(request, onlyMissing: true)
        }
    }

    private func rememberVolume(_ source: ChunkSource, entities: ChunkSource?, entitiesLoaded: Bool, at address: ColumnAddress) {
        guard mapMaterials != nil else { return }
        cartographySources.remember(source, entities: entities, entitiesLoaded: entitiesLoaded, at: address)
    }

    package var recordsCartography: Bool { cartography != nil }

    package func reportMapIssue(_ issue: MapIssue?) async {
        guard !Task.isCancelled, let issue else { return }
        await mapIssueHandler(issue)
    }

    private func reportMapIssue(_ issue: MapIssue?, configuration: UInt64) async {
        guard configuration == mapConfiguration else { return }
        await reportMapIssue(issue)
    }

    package func configureCartography(
        materials: MaterialLibrary, history: MapOverview, view: DocumentView,
        reportIssue: @escaping @MainActor @Sendable (MapIssue) -> Void = { _ in }
    ) async {
        mapConfiguration &+= 1
        let configuration = mapConfiguration
        mapIssueHandler = reportIssue
        mapMaterials = materials
        cartography = history
        await history.reportSurfaceIssues { [weak self] issue in
            guard let self else { return }
            await self.reportMapIssue(issue, configuration: configuration)
        }
        guard configuration == mapConfiguration else { return }
        for (address, entry) in entries {
            if let source = entry.source { rememberVolume(source, entities: entry.entities, entitiesLoaded: entry.entitiesLoaded, at: address) }
        }
        await updateCartography(view: view, affected: Set(entries.keys))
    }

    package func updateCartography(view: DocumentView, affected: Set<ColumnAddress>) async {
        mapView = view
        if !affected.isEmpty { cachedRevision &+= 1 }
        guard let materials = mapMaterials, let cartography else { return }
        let configuration = mapConfiguration
        let generation = epoch
        await cartography.invalidateSurfaceSources(in: affected)
        guard configuration == mapConfiguration, generation == epoch, mapView.revision == view.revision else { return }
        let columns = affected.compactMap { address in
            entries[address]?.column ?? view.created[address]
                ?? cartographySources[address].flatMap { mapVolumes.volume(at: address, digest: $0.terrain.digest)?.column() }
        }
        let scopes = columns.map { beginRead(at: $0.address) }
        defer { for (column, scope) in zip(columns, scopes) { endRead(scope, at: column.address) } }
        let ready = Set(columns.map(\.address))
        for address in affected.subtracting(ready) {
            guard configuration == mapConfiguration, generation == epoch, mapView.revision == view.revision else { return }
            if let source = cartographySources[address], !source.unavailable {
                await cartography.offerCachedSource(
                    MapSurfaceSource(address: address, source: source.terrain, entities: source.entities, view: view, column: structure?.columns[address]))
            }
        }
        for (column, scope) in zip(columns, scopes) {
            guard configuration == mapConfiguration, generation == epoch, mapView.revision == view.revision else { return }
            guard scope.valid else { continue }
            let source = cartographySources[column.address]
            if let source {
                guard !source.unavailable else { continue }
                await cartography.offerCachedSource(
                    MapSurfaceSource(
                        address: column.address, source: source.terrain, entities: source.entities, view: view,
                        volume: mapVolumes.volume(at: column.address, digest: source.terrain.digest), column: entries[column.address]?.terrain ?? column,
                        entityRecords: source.entityValues.map {
                            EntityChunkRecords(values: $0, quarantined: source.entityQuarantined, version: source.entityVersion ?? .unknown)
                        }))
                continue
            }
            let result: MapOverviewColumn
            do {
                result = try await io.run {
                    var colors: [BlockState: UInt32] = [:]
                    return try MapOverviewColumn.build(view.column(column), materials: materials, colors: &colors, includeVolume: false)
                }
            } catch is CancellationError { return } catch {
                guard configuration == mapConfiguration, generation == epoch, mapView.revision == view.revision, scope.valid,
                    cartographySources[column.address]?.revision == source?.revision
                else { continue }
                await reportMapIssue(MapIssue(error, at: column.address))
                continue
            }
            guard configuration == mapConfiguration, generation == epoch, mapView.revision == view.revision else { return }
            guard scope.valid, cartographySources[column.address]?.revision == source?.revision else { continue }
            await cartography.record(result, entities: column.entities)
        }
    }

    package func statistics() -> (reads: Int, hits: Int, bytes: Int, decodes: Int) { (reads, hits, bytes, decodes) }

    func discardFailedReceipt(terrain: Data, entities: Data? = nil, at address: ColumnAddress) {
        guard let entry = entries[address], entry.source?.digest == terrain, entities == nil || entry.entities?.digest == entities else { return }
        bytes -= entry.bytes
        entries[address] = nil
        order.remove(address)
        cachedRevision &+= 1
    }

    package func retain(_ entry: Entry, at address: ColumnAddress) {
        bytes += entry.bytes - (entries[address]?.bytes ?? 0)
        entries[address] = entry
        order.touch(address)
        trim()
    }

    package func retain(_ values: [ColumnAddress: Entry]) {
        for (address, entry) in values.sorted(by: { a, b in
            a.value.touched == b.value.touched ? a.key < b.key : a.value.touched < b.value.touched
        }) {
            bytes += entry.bytes - (entries[address]?.bytes ?? 0)
            entries[address] = entry
            order.touch(address)
        }
        trim()
    }

    private func trim() {
        while bytes > byteLimit, let victim = order.oldest {
            bytes -= entries.removeValue(forKey: victim)!.bytes
            order.remove(victim)
        }
    }

}

extension WorldStore {
    package func mapCatalog() async throws -> [ColumnAddress: Data] {
        if let structure { return structure.columns.mapValues { Data("\($0.fingerprint)".utf8) } }
        if let catalog { return catalog }
        let generation = sourceGeneration
        let task: Task<[ColumnAddress: Data], Error>
        if let pending = catalogTask {
            task = pending
        } else {
            let reader = reader
            let io = io
            task = Task { try await io.runCancellable { check in try reader.mapCatalog(check: check) } }
            catalogTask = task
        }
        defer { if generation == sourceGeneration { catalogTask = nil } }
        let result = try await task.value
        guard generation == sourceGeneration else { throw CancellationError() }
        catalog = result
        return result
    }
}
