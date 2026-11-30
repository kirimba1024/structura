import Assets
import Concurrency
import Document
import Foundation
import MapsCore
import Meshing
import QuartzCore
import WorldModel

package struct PreparedTerrain: Sendable {
    package let packet: TerrainPacket
    package let readMilliseconds: Double
    package let meshMilliseconds: Double
    package let reused: Bool
    package var documentRevision: UInt64 = 0
    package init(packet: TerrainPacket, readMilliseconds: Double, meshMilliseconds: Double, reused: Bool, documentRevision: UInt64 = 0) {
        self.packet = packet
        self.readMilliseconds = readMilliseconds
        self.meshMilliseconds = meshMilliseconds
        self.reused = reused
        self.documentRevision = documentRevision
    }
}

package struct TerrainProductStatistics: Codable, Sendable {
    package let sourceReads: Int
    package let sourceReuse: Int
    package let decodes: Int
    package let sourceBytes: Int
    package let meshBuilds: Int
    package let meshSections: Int
    package let cache: TerrainCacheStatistics?
    package init(sourceReads: Int, sourceReuse: Int, decodes: Int, sourceBytes: Int, meshBuilds: Int, cache: TerrainCacheStatistics?, meshSections: Int = 0) {
        self.sourceReads = sourceReads
        self.sourceReuse = sourceReuse
        self.decodes = decodes
        self.sourceBytes = sourceBytes
        self.meshBuilds = meshBuilds
        self.meshSections = meshSections
        self.cache = cache
    }
}

package actor TerrainProducts {
    private let store: WorldStore
    private let cpu = WorkPool(name: "Terrain computation", count: 4)
    private let materials: MaterialLibrary
    private let blocks: RenderBlockCache
    private let cache: TerrainCache?
    private let worldIdentity: Data
    private var meshBuilds = 0
    private var meshSections = 0

    package init(world: URL, materials: MaterialLibrary, cache: TerrainCache? = nil, store: WorldStore? = nil) {
        self.store = store ?? WorldStore(world: world)
        self.materials = materials
        self.cache = cache
        blocks = RenderBlockCache(materials: materials)
        worldIdentity = Data((world.standardizedFileURL.path + "\0").utf8)
    }

    package func prepare(_ address: ColumnAddress, using view: DocumentView = DocumentView()) async throws -> PreparedTerrain? {
        let started = CACurrentMediaTime()
        let cache = cache
        return try await store.withTerrainRead(address, includeAbsent: view.created[address] != nil) { store, read -> PreparedTerrain? in
            let base: ChunkColumn
            var halo: [ColumnAddress: ChunkColumn] = [:]
            let key: Data?
            if let inputs = read.inputs {
                let (inputKey, cached) = try await self.lookup(inputs, view: view)
                key = inputKey
                if let packet = cached {
                    try await store.prepareCachedCartography(read)
                    return PreparedTerrain(
                        packet: packet, readMilliseconds: (CACurrentMediaTime() - started) * 1000,
                        meshMilliseconds: 0, reused: true, documentRevision: view.revision)
                }
                do {
                    let (source, neighbors) = try await store.neighborhood(read)
                    guard let source else { return nil }
                    base = source
                    halo = neighbors
                } catch WorldError.notGenerated { return nil }
            } else {
                guard let source = view.created[address] else { return nil }
                base = source
                key = nil
                for neighbor in address.neighbors {
                    try read.check(in: store)
                    halo[neighbor] = try await store.read(neighbor)
                }
            }
            try read.check(in: store)
            let prepared = try await self.build(base, halo: halo, view: view, started: started, measureRead: key != nil)
            try read.check(in: store)
            if let key { await cache?.offer(prepared.packet, key: key) }
            return prepared
        }
    }

    private func lookup(_ inputs: TerrainInputs, view: DocumentView) async throws -> (Data, TerrainPacket?) {
        let key = view.key(inputs.key(world: worldIdentity, materials: materials.fingerprint), at: inputs.address)
        let packet = try await cache?.read(key, address: inputs.address, layerCount: materials.textures.count, modelCount: materials.models?.quads.count ?? 0)
        return (key, packet)
    }

    private func build(
        _ base: ChunkColumn, halo: [ColumnAddress: ChunkColumn], view: DocumentView, started: Double, measureRead: Bool
    ) async throws -> PreparedTerrain {
        let column = view.column(base)
        var neighbors = halo.mapValues { view.column($0) }
        for address in base.address.neighbors where neighbors[address] == nil {
            if let created = view.created[address] { neighbors[address] = view.column(created) }
        }
        try Task.checkCancellation()
        let meshStart = measureRead ? CACurrentMediaTime() : started
        let materials = materials
        let blocks = blocks
        let meshNeighbors = neighbors
        let packet = try await cpu.runCancellable { check in
            let terrain = try TerrainMesher.build(column, neighbors: meshNeighbors, materials: materials, blocks: blocks, check: check)
            guard let objects = materials.objects else { return terrain }
            return try ObjectMesher(library: objects, materials: materials).attach(to: terrain, column: column, neighbors: meshNeighbors, check: check)
        }
        try Task.checkCancellation()
        let meshTime = (CACurrentMediaTime() - meshStart) * 1000
        meshBuilds += 1
        meshSections += packet.meshedSections
        return PreparedTerrain(
            packet: packet, readMilliseconds: (meshStart - started) * 1000,
            meshMilliseconds: meshTime, reused: false, documentRevision: view.revision)
    }

    package func finish() async { await cache?.flush() }

    package func statistics() async -> TerrainProductStatistics {
        let source = await store.statistics()
        return await TerrainProductStatistics(
            sourceReads: source.reads, sourceReuse: source.hits, decodes: source.decodes,
            sourceBytes: source.bytes, meshBuilds: meshBuilds, cache: cache?.statistics(), meshSections: meshSections)
    }
}
