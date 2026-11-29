import Document
import Foundation
import MapsCore
import Meshing
import Synchronization
import WorldFiles
import WorldModel

package final class MapSurfaceSource: Sendable {
    package struct Signature: Equatable, Sendable {
        package let digest: Data
        package let entities: Data?
        package let version: DocumentColumnVersion
        package init(digest: Data, entities: Data?, version: DocumentColumnVersion) {
            self.digest = digest
            self.entities = entities
            self.version = version
        }
        package init(terrain: ChunkSource, entities: ChunkSource?, view: DocumentView, at address: ColumnAddress) {
            self.init(digest: terrain.digest, entities: entities?.digest, version: view.version(at: address, entities: false))
        }
    }
    package let address: ColumnAddress
    package let source: ChunkSource
    package let entities: ChunkSource?
    package let view: DocumentView
    package let volume: MapColumnVolume?
    package let column: ChunkColumn?
    package let entityRecords: EntityChunkRecords?
    package init(
        address: ColumnAddress, source: ChunkSource, entities: ChunkSource? = nil, view: DocumentView, volume: MapColumnVolume? = nil,
        column: ChunkColumn? = nil, entityRecords: EntityChunkRecords? = nil
    ) {
        self.address = address
        self.source = source
        self.entities = entities
        self.view = view
        self.volume = volume
        self.column = column
        self.entityRecords = entityRecords
    }
    package var signature: Signature { Signature(terrain: source, entities: entities, view: view, at: address) }
    package var byteCount: Int {
        source.payload.count + (entities?.payload.count ?? 0) + (volume?.byteCount ?? 0) + (column?.byteCount ?? 0)
            + (entityRecords?.values.reduce(0) { $0 + $1.data.byteCount } ?? 0)
            + (entityRecords?.quarantined?.reduce(0) { $0 + $1.byteCount } ?? 0) + 128
    }
}

package struct MapSurfaceSourceMetrics: Codable, Sendable {
    package var prepared = 0
    package var failed = 0
    package var notGenerated = 0
    package var dropped = 0
    package var pending = 0
    package var pendingBytes = 0
    package var peakPendingBytes = 0
    package var decodeMilliseconds = 0.0
    package var surfaceMilliseconds = 0.0
    package var reusedVolumes = 0
    package var reusedColumns: Int? = 0
    package var lastQueueMilliseconds: Double? = nil
    package var lastPreparationMilliseconds: Double? = nil
    package init(
        prepared: Int = 0, failed: Int = 0, notGenerated: Int = 0, dropped: Int = 0, pending: Int = 0, pendingBytes: Int = 0, peakPendingBytes: Int = 0,
        decodeMilliseconds: Double = 0.0, surfaceMilliseconds: Double = 0.0, reusedVolumes: Int = 0, reusedColumns: Int? = 0,
        lastQueueMilliseconds: Double? = nil,
        lastPreparationMilliseconds: Double? = nil
    ) {
        self.prepared = prepared
        self.failed = failed
        self.notGenerated = notGenerated
        self.dropped = dropped
        self.pending = pending
        self.pendingBytes = pendingBytes
        self.peakPendingBytes = peakPendingBytes
        self.decodeMilliseconds = decodeMilliseconds
        self.surfaceMilliseconds = surfaceMilliseconds
        self.reusedVolumes = reusedVolumes
        self.reusedColumns = reusedColumns
        self.lastQueueMilliseconds = lastQueueMilliseconds
        self.lastPreparationMilliseconds = lastPreparationMilliseconds
    }
}

private enum MapSurfaceDecodeFailure: Equatable, Sendable { case terrain, entities }

extension MapOverview {
    package func offerCachedSource(_ request: MapSurfaceSource, onlyMissing: Bool = false) async {
        let address = request.address
        guard !Task.isCancelled, surfaceRequestsAllowed, containsLocally(address) else { return }
        guard !onlyMissing || !surfaceTiles.contains(address) else { return }
        let signature = request.signature
        guard surfaceSourceSignatures[address] != signature else { return }
        surfaceSourceSignatures[address] = signature
        if let retained = surfaceTiles.reusable(at: address, signature: signature) {
            surfaceSourceBytes -= surfaceSources.removeValue(forKey: address)?.byteCount ?? 0
            surfaceQueuedAt[address] = nil
            await store.acceptCartographyEntities(
                retained.entities, at: address, terrain: signature.digest, entities: signature.entities, version: retained.entityVersion)
            if let fingerprint = retained.sourceFingerprint { await store.acceptCartographyFingerprint(fingerprint, at: address, terrain: signature.digest) }
            if let volume = request.volume { await store.acceptCartographyVolume(volume, terrain: signature.digest) }
            guard !Task.isCancelled, surfaceRequestsAllowed, containsLocally(address), surfaceSourceSignatures[address] == signature else {
                if surfaceSourceSignatures[address] == signature { surfaceSourceSignatures[address] = nil }
                return
            }
            let added = surfaceTiles.contains(address) ? nil : address
            if surfaceTiles.restore(retained) { await surfaceDidChange(added: added) }
            return
        }
        if surfaceSources[address] == nil { surfaceSourceOrder.append(address) }
        surfaceSourceBytes += request.byteCount - (surfaceSources[address]?.byteCount ?? 0)
        surfaceSources[address] = request
        surfaceQueuedAt[address] = ProcessInfo.processInfo.systemUptime
        while surfaceSourceBytes + surfaceSourceActiveBytes > 64 << 20,
            let address = surfaceSources.keys.max(by: { distanceFromCenter($0) < distanceFromCenter($1) }),
            let old = surfaceSources.removeValue(forKey: address)
        {
            surfaceSourceBytes -= old.byteCount
            surfaceSourceSignatures[address] = nil
            surfaceQueuedAt[address] = nil
            surfaceSourceMetrics.dropped += 1
        }
        surfaceSourceMetrics.peakPendingBytes = max(surfaceSourceMetrics.peakPendingBytes, surfaceSourceBytes + surfaceSourceActiveBytes)
        guard surfaceSourceTask == nil, !surfaceSources.isEmpty else { return }
        surfaceSourceTask = Task { await prepareSurfaceSources() }
    }

    package func invalidateSurfaceSources(in addresses: Set<ColumnAddress>?) {
        surfaceTiles.invalidate(addresses)
        discardSurfaceRequests(in: addresses)
    }

    package func discardSurfaceRequests(in addresses: Set<ColumnAddress>?) {
        guard let addresses else {
            surfaceSources.removeAll()
            surfaceSourceOrder.removeAll()
            surfaceSourceHead = 0
            surfaceSourceBytes = 0
            surfaceSourceSignatures.removeAll()
            surfaceQueuedAt.removeAll()
            return
        }
        for address in addresses {
            surfaceSourceBytes -= surfaceSources.removeValue(forKey: address)?.byteCount ?? 0
            surfaceSourceSignatures[address] = nil
            surfaceQueuedAt[address] = nil
        }
    }

    package func cachedSurfaceStatistics() -> MapSurfaceSourceMetrics {
        var value = surfaceSourceMetrics
        value.pending = surfaceSources.count + surfaceSourceActiveCount
        value.pendingBytes = surfaceSourceBytes + surfaceSourceActiveBytes
        return value
    }

    private func nextSurfaceSource() -> MapSurfaceSource? {
        while surfaceSourceHead < surfaceSourceOrder.count {
            let address = surfaceSourceOrder[surfaceSourceHead]
            surfaceSourceHead += 1
            if surfaceSourceHead > 4096 {
                surfaceSourceOrder.removeFirst(surfaceSourceHead)
                surfaceSourceHead = 0
            }
            if let request = surfaceSources.removeValue(forKey: address) {
                surfaceSourceBytes -= request.byteCount
                if let started = surfaceQueuedAt.removeValue(forKey: address) {
                    surfaceSourceMetrics.lastQueueMilliseconds = (ProcessInfo.processInfo.systemUptime - started) * 1000
                }
                return request
            }
        }
        surfaceSourceOrder.removeAll()
        surfaceSourceHead = 0
        return nil
    }

    private func prepareSurfaceSources() async {
        defer {
            surfaceSourceTask = nil
            if !Task.isCancelled, surfaceRequestsAllowed, !surfaceSources.isEmpty {
                surfaceSourceTask = Task { await prepareSurfaceSources() }
            }
        }
        await withTaskGroup(of: Void.self) { group in
            var active = 0
            while !Task.isCancelled, surfaceRequestsAllowed {
                while active < Self.surfacePreparationConcurrency, let request = nextSurfaceSource() {
                    surfaceSourceActiveBytes += request.byteCount
                    surfaceSourceActiveCount += 1
                    group.addTask { await self.prepareSurfaceSource(request) }
                    active += 1
                }
                guard active > 0 else { break }
                await group.next()
                active -= 1
            }
            group.cancelAll()
        }
    }

    private func prepareSurfaceSource(_ request: MapSurfaceSource) async {
        defer {
            surfaceSourceActiveBytes -= request.byteCount
            surfaceSourceActiveCount -= 1
        }
        let materials = materials
        let signature = request.signature
        let reportIssue = reportSurfaceIssue
        let decodeFailure = Mutex<MapSurfaceDecodeFailure?>(nil)
        do {
            let result = try await compute.runCancellable { check in
                let started = ProcessInfo.processInfo.systemUptime
                var phase: MapSurfaceDecodeFailure? = .terrain
                defer { if let phase { decodeFailure.withLock { $0 = phase } } }
                do {
                    var column = try request.volume?.column() ?? request.column ?? AnvilReader.decode(request.source, address: request.address)
                    let volume = request.volume ?? MapColumnVolume(column)
                    phase = .entities
                    let entities = try request.entityRecords ?? request.entities.map { try AnvilReader.entityRecords($0, address: request.address) }
                    if let entities { column = entities.applying(to: column) }
                    phase = nil
                    try check()
                    let decoded = ProcessInfo.processInfo.systemUptime
                    var colors: [BlockState: UInt32] = [:]
                    let tile = try MapOverviewColumn.build(request.view.column(column), materials: materials, colors: &colors, includeVolume: false)
                    try check()
                    return Optional(
                        (
                            tile: tile, decodeMilliseconds: (decoded - started) * 1000,
                            surfaceMilliseconds: (ProcessInfo.processInfo.systemUptime - decoded) * 1000,
                            entities: column.entities, volume: volume, quarantined: entities?.quarantined, entityVersion: entities?.version
                        ))
                } catch WorldError.notGenerated {
                    phase = nil
                    try check()
                    return nil
                }
            }
            guard !Task.isCancelled, surfaceRequestsAllowed, containsLocally(request.address),
                surfaceSourceSignatures[request.address] == signature
            else { return }
            guard let result else {
                surfaceSourceMetrics.notGenerated += 1
                await store.markCartographyUnavailable(at: request.address, terrain: signature.digest)
                return
            }
            surfaceSourceMetrics.prepared += 1
            if request.volume != nil {
                surfaceSourceMetrics.reusedVolumes += 1
            } else if request.column != nil {
                surfaceSourceMetrics.reusedColumns = (surfaceSourceMetrics.reusedColumns ?? 0) + 1
            }
            surfaceSourceMetrics.decodeMilliseconds += result.decodeMilliseconds
            surfaceSourceMetrics.surfaceMilliseconds += result.surfaceMilliseconds
            surfaceSourceMetrics.lastPreparationMilliseconds = result.decodeMilliseconds + result.surfaceMilliseconds
            await store.acceptCartographyEntities(
                result.entities, at: request.address, terrain: signature.digest, entities: signature.entities, quarantined: result.quarantined,
                version: result.entityVersion)
            await store.acceptCartographyVolume(result.volume, terrain: signature.digest)
            guard !Task.isCancelled, surfaceRequestsAllowed, surfaceSourceSignatures[request.address] == signature else { return }
            await record(result.tile, source: (signature, result.volume.fingerprint), entities: result.entities, entityVersion: result.entityVersion)
        } catch is CancellationError { return } catch {
            guard !Task.isCancelled, surfaceRequestsAllowed, surfaceSourceSignatures[request.address] == signature else { return }
            if let phase = decodeFailure.withLock({ $0 }), error is WorldError {
                let entities = phase == .entities ? signature.entities : nil
                await store.discardFailedReceipt(terrain: signature.digest, entities: entities, at: request.address)
                await store.markCartographyUnavailable(at: request.address, terrain: signature.digest, entities: entities)
                guard !Task.isCancelled, surfaceRequestsAllowed, surfaceSourceSignatures[request.address] == signature else { return }
            } else {
                surfaceSourceSignatures[request.address] = nil
            }
            surfaceSourceMetrics.failed += 1
            await reportIssue(MapIssue(error, at: request.address))
        }
    }
}
