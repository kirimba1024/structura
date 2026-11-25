import Document
import Foundation
import MapsCore
import Meshing
import Minecraft
import WorldFiles
import WorldModel

extension WorldStore {
    package func cachedCartographyColumn(_ address: ColumnAddress) -> ChunkColumn? {
        guard let source = cartographySources[address] else {
            return mapMaterials == nil || cartographySources.contains(address) ? entries[address]?.column : nil
        }
        guard !source.unavailable else { return nil }
        let entry = entries[address].flatMap { $0.source?.digest == source.terrain.digest ? $0 : nil }
        if let column = entry?.column(using: source.entities) { return column }
        guard var column = mapVolumes.volume(at: address, digest: source.terrain.digest)?.column() ?? entry?.terrain else { return nil }
        if let entities = source.entities {
            guard let values = source.entityValues ?? entry.flatMap({ $0.entities?.digest == entities.digest ? $0.entityValues : nil }) else { return nil }
            let quarantined = source.entityValues != nil ? source.entityQuarantined : entry?.entityQuarantined
            let version = source.entityValues != nil ? source.entityVersion : entry?.entityVersion
            column = EntityChunkRecords(values: values, quarantined: quarantined, version: version ?? .unknown).applying(to: column)
        }
        return column
    }

    private struct CartographyRequest: Sendable {
        let address: ColumnAddress
        let source: WorldCartographySources.Source
        let cached: Entry
        let volume: MapColumnVolume?
    }
    package func cartographySignature(_ addresses: [ColumnAddress]) -> UInt64 {
        addresses.reduce(cartographySources.signature(addresses)) { ($0 ^ UInt64(cartographyKnowledge[$1] ?? 0)) &* 1_099_511_628_211 }
    }

    package func cartographyFingerprints(_ addresses: [ColumnAddress]) -> [ColumnAddress: UInt32] {
        var result: [ColumnAddress: UInt32] = [:]
        for address in addresses {
            if let source = cartographySources[address] {
                guard !source.unavailable else { continue }
                let cached = entries[address].flatMap { $0.source?.digest == source.terrain.digest ? $0.terrain?.fingerprint : nil }
                result[address] = source.terrainFingerprint ?? cached ?? mapVolumes.volume(at: address, digest: source.terrain.digest)?.fingerprint
            } else if mapMaterials == nil || cartographySources.contains(address) {
                result[address] = entries[address]?.column?.fingerprint ?? cartographyKnowledge[address]
            }
        }
        return result
    }

    package func pendingCartographyColumns(_ addresses: [ColumnAddress]) -> [ColumnAddress] {
        let fingerprints = cartographyFingerprints(addresses)
        return addresses.filter { address in
            cartographyKnowledge[address] != nil && fingerprints[address] == nil && cartographySources[address].map { !$0.unavailable } == true
        }
    }

    package func cartographyColumns(_ addresses: [ColumnAddress]) async throws -> [ColumnAddress: ChunkColumn] {
        var result: [ColumnAddress: ChunkColumn] = [:]
        var missing: [CartographyRequest] = []
        var evicted: [ColumnAddress] = []
        for address in addresses {
            guard let source = cartographySources[address] else {
                guard mapMaterials == nil || cartographySources.contains(address),
                    var entry = entries[address], let column = entry.column
                else {
                    if cartographyKnowledge[address] != nil, cartographySources.contains(address) { evicted.append(address) }
                    continue
                }
                clock &+= 1
                entry.touched = clock
                entries[address] = entry
                order.touch(address)
                result[address] = column
                continue
            }
            guard !source.unavailable else { continue }
            clock &+= 1
            let entry = Entry(
                source: source.terrain, entities: source.entities, entitiesLoaded: source.entitiesLoaded, touched: clock, reusing: entries[address])
            if let column = entry.column {
                result[address] = column
                retain(entry, at: address)
            } else {
                missing.append(
                    CartographyRequest(
                        address: address, source: source, cached: entry,
                        volume: mapVolumes.volume(at: address, digest: source.terrain.digest)))
            }
        }
        let epoch = epoch
        for address in evicted {
            try Task.checkCancellation()
            do { if let column = try await read(address) { result[address] = column } } catch is CancellationError { throw CancellationError() } catch {
                cartographyKnowledge[address] = nil
                await reportMapIssue(MapIssue(error, at: address))
            }
            guard self.epoch == epoch, cartographySources.contains(address) else { throw CancellationError() }
        }
        guard !missing.isEmpty else { return result }
        let scopes = missing.map { beginRead(at: $0.address) }
        defer { for (request, scope) in zip(missing, scopes) { endRead(scope, at: request.address) } }
        volumeDecodes += missing.filter { $0.cached.terrain == nil && $0.volume == nil }.count
        let structure = structure
        let generation = epoch
        let decoded = try await mapIO.runCancellable { [missing] check in
            var columns: [ColumnAddress: Entry] = [:]
            var volumes: [ColumnAddress: MapColumnVolume] = [:]
            var unavailable = Set<ColumnAddress>()
            var failed = Set<ColumnAddress>()
            var issues: [MapIssue] = []
            for request in missing {
                try check()
                var entry = request.cached
                do {
                    if entry.terrain == nil {
                        entry.terrain =
                            try request.volume?.column() ?? structure?.columns[request.address]
                            ?? AnvilReader.decode(request.source.terrain, address: request.address)
                    }
                    if let entities = request.source.entities {
                        let records = try AnvilReader.entityRecords(entities, address: request.address)
                        entry.entityValues = records.values
                        entry.entityQuarantined = records.quarantined
                        entry.entityVersion = records.version
                    }
                    if request.volume == nil, let terrain = entry.terrain { volumes[request.address] = MapColumnVolume(terrain) }
                    columns[request.address] = entry
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    unavailable.insert(request.address)
                    if let issue = MapIssue(error, at: request.address) {
                        failed.insert(request.address)
                        issues.append(issue)
                    }
                }
            }
            return (columns: columns, volumes: volumes, unavailable: unavailable, failed: failed, issues: issues)
        }
        try Task.checkCancellation()
        guard generation == epoch else { throw CancellationError() }
        guard
            zip(missing, scopes).allSatisfy({ request, scope in
                scope.valid && cartographySources.contains(request.address) && cartographySources[request.address]?.revision == request.source.revision
            })
        else { throw CancellationError() }
        var retained: [ColumnAddress: Entry] = [:]
        for request in missing {
            if decoded.unavailable.contains(request.address) {
                if decoded.failed.contains(request.address) {
                    discardFailedReceipt(terrain: request.source.terrain.digest, entities: request.source.entities?.digest, at: request.address)
                }
                cartographySources.markUnavailable(at: request.address, revision: request.source.revision)
                continue
            }
            guard var entry = decoded.columns[request.address], let column = entry.column else {
                throw CancellationError()
            }
            clock &+= 1
            entry.touched = clock
            result[request.address] = column
            if cartographySources[request.address]?.revision == request.source.revision {
                if let volume = decoded.volumes[request.address] { acceptCartographyVolume(volume, terrain: request.source.terrain.digest) }
                retained[request.address] = entry
            }
            if request.source.entitiesLoaded {
                acceptCartographyEntities(
                    column.entities, at: request.address, terrain: request.source.terrain.digest, entities: request.source.entities?.digest,
                    quarantined: entry.entityQuarantined, version: entry.entityVersion)
            }
        }
        retain(retained)
        cachedRevision &+= 1
        for issue in decoded.issues {
            guard generation == epoch, !Task.isCancelled else { throw CancellationError() }
            await reportMapIssue(issue)
        }
        return result
    }

    package func cartographyEntities(_ addresses: [ColumnAddress], view: DocumentView) -> [WorldEntity] {
        addresses.flatMap { address in
            let column = ChunkColumn(
                address: address, dataVersion: MinecraftTarget.dataVersion, sections: [:], sourceBytes: 0, fingerprint: 0,
                entities: cartographySources[address]?.entityValues ?? entries[address]?.column?.entities ?? [])
            return view.column(column).entities
        }
    }

    package func cartographyStatistics() -> (sources: Int, bytes: Int, decodes: Int) {
        (cartographySources.count, cartographySources.bytes, volumeDecodes)
    }

    package func knownCartographySources(_ addresses: [ColumnAddress]) -> Int {
        addresses.reduce(0) { count, address in
            count + (cartographySources[address].map { $0.unavailable ? 0 : 1 } ?? (entries[address]?.source == nil ? 0 : 1))
        }
    }

    package func markCartographyUnavailable(at address: ColumnAddress, terrain: Data, entities: Data? = nil) {
        guard let source = cartographySources[address], source.terrain.digest == terrain, entities == nil || source.entities?.digest == entities else { return }
        cartographySources.markUnavailable(at: address, revision: source.revision)
    }

    package func acceptCartographyFingerprint(_ fingerprint: UInt32, at address: ColumnAddress, terrain: Data) {
        guard let source = cartographySources[address], source.terrain.digest == terrain else { return }
        if mapMaterials != nil, cartographySources.contains(address) { cartographyKnowledge[address] = fingerprint }
        cartographySources.acceptFingerprint(fingerprint, at: address, terrain: terrain)
    }

    package func acceptCartographyVolume(_ volume: MapColumnVolume, terrain: Data) {
        if mapMaterials != nil, cartographySources.contains(volume.address) { cartographyKnowledge[volume.address] = volume.fingerprint }
        guard cartographySources.contains(volume.address), let source = cartographySources[volume.address], source.terrain.digest == terrain else { return }
        cartographySources.acceptFingerprint(volume.fingerprint, at: volume.address, terrain: terrain)
        mapVolumes.remember(volume, digest: terrain)
        clock &+= 1
        var entry = Entry(
            source: source.terrain, entities: source.entities, entitiesLoaded: source.entitiesLoaded, touched: clock, reusing: entries[volume.address])
        if entry.terrain == nil { entry.terrain = volume.column() }
        if source.entitiesLoaded, let values = source.entityValues {
            entry.entityValues = values
            entry.entityQuarantined = source.entityQuarantined ?? entry.entityQuarantined
            entry.entityVersion = source.entityVersion
        }
        retain(entry, at: volume.address)
    }

    package func cartographyVolumeStatistics() -> (entries: Int, bytes: Int, hits: Int) { mapVolumes.statistics }

}
