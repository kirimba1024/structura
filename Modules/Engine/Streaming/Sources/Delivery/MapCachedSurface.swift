import Voxel
import Meshing
import MapsCore
import Document
import WorldFiles
import WorldModel
import Foundation

package final class MapSurfaceSource: Sendable {
    package struct Signature: Equatable,Sendable {
        package let digest: Data
        package let entities: Data?
        package let version: DocumentColumnVersion
        package init(digest: Data, entities: Data?, version: DocumentColumnVersion) {
            self.digest = digest
            self.entities = entities
            self.version = version
        }
    }
    package let address: ColumnAddress
    package let source: ChunkSource
    package let entities: ChunkSource?
    package let view: DocumentView
    package let volume: MapColumnVolume?
    package let entityValues: [WorldEntity]?
    package init(address: ColumnAddress,source: ChunkSource,entities: ChunkSource? = nil,view: DocumentView,volume: MapColumnVolume? = nil,
                 entityValues: [WorldEntity]? = nil) {
        self.address = address; self.source = source; self.entities = entities
        self.view = view; self.volume = volume
        self.entityValues = entityValues
    }
    package var signature: Signature { Signature(digest: source.digest,entities: entities?.digest,version: view.version(at: address,entities: false)) }
    package var byteCount: Int {
        source.payload.count+(entities?.payload.count ?? 0)+(volume?.byteCount ?? 0)+(entityValues?.reduce(0) { $0+$1.data.byteCount } ?? 0)+128
    }
}

package struct MapSurfaceSourceMetrics: Codable,Sendable {
    package var prepared = 0
    package var failed = 0
    package var dropped = 0
    package var pending = 0
    package var pendingBytes = 0
    package var peakPendingBytes = 0
    package var decodeMilliseconds = 0.0
    package var surfaceMilliseconds = 0.0
    package var reusedVolumes = 0
    package var lastQueueMilliseconds: Double? = nil
    package var lastPreparationMilliseconds: Double? = nil
    package init(prepared: Int = 0, failed: Int = 0, dropped: Int = 0, pending: Int = 0, pendingBytes: Int = 0, peakPendingBytes: Int = 0, decodeMilliseconds: Double = 0.0, surfaceMilliseconds: Double = 0.0, reusedVolumes: Int = 0, lastQueueMilliseconds: Double? = nil, lastPreparationMilliseconds: Double? = nil) {
        self.prepared = prepared
        self.failed = failed
        self.dropped = dropped
        self.pending = pending
        self.pendingBytes = pendingBytes
        self.peakPendingBytes = peakPendingBytes
        self.decodeMilliseconds = decodeMilliseconds
        self.surfaceMilliseconds = surfaceMilliseconds
        self.reusedVolumes = reusedVolumes
        self.lastQueueMilliseconds = lastQueueMilliseconds
        self.lastPreparationMilliseconds = lastPreparationMilliseconds
    }
}

extension MapOverview {
    package nonisolated func enqueueCachedSource(_ request: MapSurfaceSource) {
        guard !Task.isCancelled else { return }
        surfaceQueue.offer(request) { Task { await self.prepareSurfaceSources() } }
    }

    package func offerCachedSource(_ request: MapSurfaceSource,onlyMissing: Bool = false) async {
        guard !onlyMissing || !surfaceTiles.contains(request.address) else { return }
        enqueueCachedSource(request)
    }

    package func invalidateSurfaceSources(in addresses: Set<ColumnAddress>?) {
        surfaceTiles.invalidate(addresses)
        discardSurfaceRequests(in: addresses)
    }

    package func discardSurfaceRequests(in addresses: Set<ColumnAddress>?) {
        surfaceQueue.invalidate(addresses)
    }

    package func cachedSurfaceStatistics() -> MapSurfaceSourceMetrics {
        var value = surfaceSourceMetrics
        let queue = surfaceQueue.statistics
        value.pending = queue.pending; value.pendingBytes = queue.pendingBytes
        value.peakPendingBytes = queue.peakPendingBytes; value.dropped = queue.dropped
        value.lastQueueMilliseconds = queue.lastQueueMilliseconds
        return value
    }

    private func prepareSurfaceSources() async {
        let materials = materials
        while let queued = surfaceQueue.next() {
            guard surfaceQueue.accepts(queued) else { continue }
            let request = queued.source,signature = queued.signature
            if let retained = surfaceTiles.reusable(at: request.address,signature: signature) {
                await store.acceptCartographyEntities(retained.entities,at: request.address,terrain: signature.digest,entities: signature.entities)
                if let volume = request.volume { await store.acceptCartographyVolume(volume,terrain: signature.digest) }
                surfaceQueue.publish(queued) { if surfaceTiles.restore(retained) { surfaceDidChange() } }
                continue
            }
            do {
                let result = try await compute.runCancellable { check in
                    let started = ProcessInfo.processInfo.systemUptime
                    var column = try request.volume?.column() ?? AnvilReader.decode(request.source,address: request.address)
                    let volume = request.volume ?? MapColumnVolume(column)
                    if let values = request.entityValues { column.entities = values }
                    else if let entities = request.entities { column.entities = try AnvilReader.entities(entities,address: request.address) }
                    try check()
                    let decoded = ProcessInfo.processInfo.systemUptime
                    var colors: [BlockState: UInt32] = [:]
                    let tile = MapOverviewColumn.build(request.view.column(column),materials: materials,colors: &colors,includeVolume: false)
                    try check()
                    return (tile,(decoded-started)*1000,(ProcessInfo.processInfo.systemUptime-decoded)*1000,column.entities,volume)
                }
                guard surfaceQueue.accepts(queued) else { continue }
                surfaceSourceMetrics.prepared += 1
                if request.volume != nil { surfaceSourceMetrics.reusedVolumes += 1 }
                surfaceSourceMetrics.decodeMilliseconds += result.1
                surfaceSourceMetrics.surfaceMilliseconds += result.2
                surfaceSourceMetrics.lastPreparationMilliseconds = result.1+result.2
                await store.acceptCartographyEntities(result.3,at: request.address,terrain: signature.digest,entities: signature.entities)
                await store.acceptCartographyVolume(result.4,terrain: signature.digest)
                surfaceQueue.publish(queued) { record(result.0,signature: signature,entities: result.3) }
            } catch is CancellationError { continue }
            catch {
                guard surfaceQueue.accepts(queued) else { continue }
                surfaceQueue.failed(queued)
                surfaceSourceMetrics.failed += 1
                if readIssues.count < 16 { readIssues[request.address] = error.localizedDescription }
            }
        }
    }
}
