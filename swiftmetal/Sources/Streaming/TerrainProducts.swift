import Foundation
import QuartzCore

struct PreparedTerrain: Sendable {
    let packet: TerrainPacket
    let readMilliseconds: Double
    let meshMilliseconds: Double
    let reused: Bool
    var documentRevision: UInt64 = 0
}

struct TerrainProductStatistics: Codable, Sendable {
    let sourceReads: Int
    let sourceReuse: Int
    let decodes: Int
    let sourceBytes: Int
    let meshBuilds: Int
    let cache: TerrainCacheStatistics?
}

actor TerrainProducts {
    private let store: WorldStore
    private let cpu = WorkPool(name: "Terrain computation",count: 2)
    private let materials: MaterialLibrary
    private let cache: TerrainCache?
    private let worldIdentity: Data
    private var meshBuilds = 0

    init(world: URL,materials: MaterialLibrary,cache: TerrainCache? = nil,store: WorldStore? = nil) {
        self.store = store ?? WorldStore(world: world); self.materials = materials; self.cache = cache
        worldIdentity = Data((world.standardizedFileURL.path+"\0").utf8)
    }

    func prepare(_ address: ColumnAddress,using view: DocumentView = DocumentView()) async throws -> PreparedTerrain? {
        let started = CACurrentMediaTime()
        guard let inputs = try await store.inputs(address) else { return nil }
        let key = view.key(inputs.key(world: worldIdentity,materials: materials.fingerprint),at: address)
        if let packet = try await cache?.read(key,address: address,layerCount: materials.textures.count,modelCount: materials.models?.quads.count ?? 0) {
            return PreparedTerrain(packet: packet,readMilliseconds: (CACurrentMediaTime()-started)*1000,
                                   meshMilliseconds: 0,reused: true,documentRevision: view.revision)
        }
        let (base,halo) = try await store.neighborhood(inputs)
        let column = view.column(base), neighbors = halo.mapValues { view.column($0) }
        try Task.checkCancellation()
        let meshStart = CACurrentMediaTime(), materials = materials
        let packet = try await cpu.run {
            let terrain = TerrainMesher.build(column,neighbors: neighbors,materials: materials)
            guard let objects = materials.objects else { return terrain }
            return try ObjectMesher(library: objects,materials: materials).attach(to: terrain,column: column)
        }
        try Task.checkCancellation()
        let meshTime = (CACurrentMediaTime()-meshStart)*1000
        meshBuilds += 1
        await cache?.offer(packet,key: key)
        return PreparedTerrain(packet: packet,readMilliseconds: (meshStart-started)*1000,
                               meshMilliseconds: meshTime,reused: false,documentRevision: view.revision)
    }

    func finish() async { await cache?.flush() }

    func statistics() async -> TerrainProductStatistics {
        let source = await store.statistics()
        return await TerrainProductStatistics(sourceReads: source.reads,sourceReuse: source.hits,decodes: source.decodes,
                                              sourceBytes: source.bytes,meshBuilds: meshBuilds,cache: cache?.statistics())
    }
}
