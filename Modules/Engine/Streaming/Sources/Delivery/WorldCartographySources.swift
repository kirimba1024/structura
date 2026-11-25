import Foundation
import Meshing
import WorldFiles
import WorldModel

package struct WorldCartographySources {
    package struct Source: Sendable {
        package let terrain: ChunkSource
        package let entities: ChunkSource?
        package let entitiesLoaded: Bool
        package let revision: UInt64
        package var entityValues: [WorldEntity]?
        package var entityQuarantined: [QuarantinedRecord]?
        package var entityVersion: EntityVersion?
        package var terrainFingerprint: UInt32?
        package var unavailable = false

        package var bytes: Int {
            terrain.payload.count + (entities?.payload.count ?? 0) + 128 + (entityValues?.reduce(0) { $0 + $1.data.byteCount } ?? 0)
                + (entityQuarantined?.reduce(0) { $0 + $1.byteCount } ?? 0) + RecencyOrder<ColumnAddress>.entryBytes
        }
        package init(
            terrain: ChunkSource, entities: ChunkSource?, entitiesLoaded: Bool, revision: UInt64, entityValues: [WorldEntity]? = nil, unavailable: Bool = false,
            entityQuarantined: [QuarantinedRecord]? = nil, terrainFingerprint: UInt32? = nil, entityVersion: EntityVersion? = nil
        ) {
            self.terrain = terrain
            self.entities = entities
            self.entitiesLoaded = entitiesLoaded
            self.revision = revision
            self.entityValues = entityValues
            self.entityQuarantined = entityQuarantined
            self.entityVersion = entityVersion
            self.unavailable = unavailable
            self.terrainFingerprint = terrainFingerprint
        }
    }

    private var sources: [ColumnAddress: Source] = [:]
    private var center = ColumnAddress(x: 0, z: 0)
    private var revision: UInt64 = 0
    private var order = RecencyOrder<ColumnAddress>()
    private let byteLimit: Int
    package private(set) var bytes = 0

    package init(byteLimit: Int = 64 << 20) { self.byteLimit = max(0, byteLimit) }

    package subscript(address: ColumnAddress) -> Source? { sources[address] }
    package var count: Int { sources.count }

    package mutating func remember(_ terrain: ChunkSource, entities: ChunkSource?, entitiesLoaded: Bool, at address: ColumnAddress) {
        guard contains(address) else { return }
        let previous = sources[address]
        let sameTerrain = previous?.terrain.digest == terrain.digest
        let entities = entitiesLoaded ? entities : (sameTerrain ? previous?.entities : nil)
        let entitiesLoaded = entitiesLoaded || sameTerrain && previous?.entitiesLoaded == true
        let sameEntities = previous?.entities?.digest == entities?.digest
        if sameTerrain, sameEntities, previous?.entitiesLoaded == entitiesLoaded { return }
        revision &+= 1
        let values = sameTerrain && sameEntities ? previous?.entityValues : nil
        retain(
            Source(
                terrain: terrain, entities: entities, entitiesLoaded: entitiesLoaded, revision: revision, entityValues: values,
                unavailable: sameTerrain && sameEntities && previous?.unavailable == true,
                entityQuarantined: sameTerrain && sameEntities ? previous?.entityQuarantined : nil,
                terrainFingerprint: sameTerrain ? previous?.terrainFingerprint : nil, entityVersion: sameTerrain && sameEntities ? previous?.entityVersion : nil
            ), at: address)
    }

    package mutating func acceptFingerprint(_ fingerprint: UInt32, at address: ColumnAddress, terrain: Data) {
        guard let source = sources[address], source.terrain.digest == terrain, source.terrainFingerprint != fingerprint else { return }
        revision &+= 1
        retain(
            Source(
                terrain: source.terrain, entities: source.entities,
                entitiesLoaded: source.entitiesLoaded, revision: revision, entityValues: source.entityValues, unavailable: source.unavailable,
                entityQuarantined: source.entityQuarantined, terrainFingerprint: fingerprint, entityVersion: source.entityVersion), at: address)
    }

    package mutating func markUnavailable(at address: ColumnAddress, revision: UInt64) {
        guard var source = sources[address], source.revision == revision else { return }
        source.unavailable = true
        sources[address] = source
    }

    package mutating func acceptEntities(
        _ values: [WorldEntity], at address: ColumnAddress, terrain: Data, entities: Data?, quarantined: [QuarantinedRecord]? = nil,
        version: EntityVersion? = nil
    ) {
        guard var source = sources[address], source.terrain.digest == terrain, source.entities?.digest == entities else { return }
        source.entityValues = values
        source.entityQuarantined = quarantined
        source.entityVersion = version
        retain(source, at: address)
    }

    @discardableResult package mutating func setCenter(_ center: ColumnAddress) -> Bool {
        guard self.center != center else { return false }
        self.center = center
        for address in Array(sources.keys) where !contains(address) { remove(address) }
        return true
    }

    package mutating func invalidate(_ addresses: Set<ColumnAddress>?) {
        guard let addresses else {
            sources.removeAll()
            order.removeAll()
            bytes = 0
            return
        }
        for address in addresses { remove(address) }
    }

    package func signature(_ addresses: [ColumnAddress]) -> UInt64 {
        addresses.reduce(UInt64(14_695_981_039_346_656_037)) { ($0 ^ (sources[$1]?.revision ?? 0)) &* 1_099_511_628_211 }
    }

    package func contains(_ address: ColumnAddress) -> Bool {
        abs(address.x - center.x) <= TerrainRange.chunks + 2 && abs(address.z - center.z) <= TerrainRange.chunks + 2
    }

    private mutating func retain(_ source: Source, at address: ColumnAddress) {
        bytes += source.bytes - (sources[address]?.bytes ?? 0)
        if sources[address]?.revision != source.revision { order.touch(address) }
        sources[address] = source
        while bytes > byteLimit, let oldest = order.oldest {
            remove(oldest)
        }
    }

    private mutating func remove(_ address: ColumnAddress) {
        bytes -= sources.removeValue(forKey: address)?.bytes ?? 0
        order.remove(address)
    }
}
