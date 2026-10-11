import WorldModel
import Foundation

final class MapSurfaceSource: Sendable {
    struct Signature: Equatable,Sendable {
        let digest: Data
        let entities: Data?
        let version: DocumentColumnVersion
    }
    let address: ColumnAddress
    let source: ChunkSource
    let entities: ChunkSource?
    let view: DocumentView
    let volume: MapColumnVolume?
    init(address: ColumnAddress,source: ChunkSource,entities: ChunkSource? = nil,view: DocumentView,volume: MapColumnVolume? = nil) {
        self.address = address; self.source = source; self.entities = entities
        self.view = view; self.volume = volume
    }
    var signature: Signature { Signature(digest: source.digest,entities: entities?.digest,version: view.version(at: address,entities: false)) }
    var byteCount: Int { source.payload.count+(entities?.payload.count ?? 0)+(volume?.byteCount ?? 0)+128 }
}

struct MapSurfaceSourceMetrics: Codable,Sendable {
    var prepared = 0
    var failed = 0
    var dropped = 0
    var pending = 0
    var pendingBytes = 0
    var peakPendingBytes = 0
    var decodeMilliseconds = 0.0
    var surfaceMilliseconds = 0.0
    var reusedVolumes = 0
    var lastQueueMilliseconds: Double? = nil
    var lastPreparationMilliseconds: Double? = nil
}

extension MapOverview {
    func offerCachedSource(_ request: MapSurfaceSource,onlyMissing: Bool = false) async {
        let address = request.address
        guard !Task.isCancelled,surfaceRequestsAllowed,containsLocally(address) else { return }
        guard !onlyMissing || !surfaceTiles.contains(address) else { return }
        let signature = request.signature
        guard surfaceSourceSignatures[address] != signature else { return }
        surfaceSourceSignatures[address] = signature
        if let retained = surfaceTiles.reusable(at: address,signature: signature) {
            surfaceSourceBytes -= surfaceSources.removeValue(forKey: address)?.byteCount ?? 0
            surfaceQueuedAt[address] = nil
            await store.acceptCartographyEntities(retained.entities,at: address,terrain: signature.digest,entities: signature.entities)
            if let volume = request.volume { await store.acceptCartographyVolume(volume,terrain: signature.digest) }
            guard !Task.isCancelled,surfaceRequestsAllowed,containsLocally(address),surfaceSourceSignatures[address] == signature else {
                if surfaceSourceSignatures[address] == signature { surfaceSourceSignatures[address] = nil }
                return
            }
            if surfaceTiles.restore(retained) { surfaceDidChange() }
            return
        }
        if surfaceSources[address] == nil { surfaceSourceOrder.append(address) }
        surfaceSourceBytes += request.byteCount-(surfaceSources[address]?.byteCount ?? 0)
        surfaceSources[address] = request
        surfaceQueuedAt[address] = ProcessInfo.processInfo.systemUptime
        while surfaceSourceBytes+surfaceSourceActiveBytes > 64 << 20,
              let address = surfaceSources.keys.max(by: { distanceFromCenter($0) < distanceFromCenter($1) }),
              let old = surfaceSources.removeValue(forKey: address) {
            surfaceSourceBytes -= old.byteCount
            surfaceSourceSignatures[address] = nil; surfaceQueuedAt[address] = nil
            surfaceSourceMetrics.dropped += 1
        }
        surfaceSourceMetrics.peakPendingBytes = max(surfaceSourceMetrics.peakPendingBytes,surfaceSourceBytes+surfaceSourceActiveBytes)
        guard surfaceSourceTask == nil,!surfaceSources.isEmpty else { return }
        surfaceSourceTask = Task { await prepareSurfaceSources() }
    }

    func invalidateSurfaceSources(in addresses: Set<ColumnAddress>?) {
        surfaceTiles.invalidate(addresses)
        discardSurfaceRequests(in: addresses)
    }

    func discardSurfaceRequests(in addresses: Set<ColumnAddress>?) {
        guard let addresses else {
            surfaceSources.removeAll(); surfaceSourceOrder.removeAll(); surfaceSourceHead = 0
            surfaceSourceBytes = 0; surfaceSourceSignatures.removeAll()
            surfaceQueuedAt.removeAll()
            return
        }
        for address in addresses {
            surfaceSourceBytes -= surfaceSources.removeValue(forKey: address)?.byteCount ?? 0
            surfaceSourceSignatures[address] = nil
            surfaceQueuedAt[address] = nil
        }
    }

    func cachedSurfaceStatistics() -> MapSurfaceSourceMetrics {
        var value = surfaceSourceMetrics
        value.pending = surfaceSources.count+(surfaceSourceActiveBytes > 0 ? 1 : 0)
        value.pendingBytes = surfaceSourceBytes+surfaceSourceActiveBytes
        return value
    }

    private func nextSurfaceSource() -> MapSurfaceSource? {
        while surfaceSourceHead < surfaceSourceOrder.count {
            let address = surfaceSourceOrder[surfaceSourceHead]
            surfaceSourceHead += 1
            if surfaceSourceHead > 4096 { surfaceSourceOrder.removeFirst(surfaceSourceHead); surfaceSourceHead = 0 }
            if let request = surfaceSources.removeValue(forKey: address) {
                surfaceSourceBytes -= request.byteCount
                if let started = surfaceQueuedAt.removeValue(forKey: address) {
                    surfaceSourceMetrics.lastQueueMilliseconds = (ProcessInfo.processInfo.systemUptime-started)*1000
                }
                return request
            }
        }
        surfaceSourceOrder.removeAll(); surfaceSourceHead = 0
        return nil
    }

    private func prepareSurfaceSources() async {
        defer { surfaceSourceTask = nil }
        let materials = materials
        while !Task.isCancelled,surfaceRequestsAllowed,let request = nextSurfaceSource() {
            surfaceSourceActiveBytes = request.byteCount
            defer { surfaceSourceActiveBytes = 0 }
            let signature = request.signature
            do {
                let result = try await compute.runCancellable { check in
                    let started = ProcessInfo.processInfo.systemUptime
                    var column = try request.volume?.column() ?? AnvilReader.decode(request.source,address: request.address)
                    let volume = request.volume ?? MapColumnVolume(column)
                    if let entities = request.entities { column.entities = try AnvilReader.entities(entities,address: request.address) }
                    try check()
                    let decoded = ProcessInfo.processInfo.systemUptime
                    var colors: [BlockState: UInt32] = [:]
                    let tile = MapOverviewColumn.build(request.view.column(column),materials: materials,colors: &colors,includeVolume: false)
                    try check()
                    return (tile,(decoded-started)*1000,(ProcessInfo.processInfo.systemUptime-decoded)*1000,column.entities,volume)
                }
                guard !Task.isCancelled,surfaceRequestsAllowed,containsLocally(request.address),
                      surfaceSourceSignatures[request.address] == signature else { continue }
                surfaceSourceMetrics.prepared += 1
                if request.volume != nil { surfaceSourceMetrics.reusedVolumes += 1 }
                surfaceSourceMetrics.decodeMilliseconds += result.1
                surfaceSourceMetrics.surfaceMilliseconds += result.2
                surfaceSourceMetrics.lastPreparationMilliseconds = result.1+result.2
                await store.acceptCartographyEntities(result.3,at: request.address,terrain: signature.digest,entities: signature.entities)
                await store.acceptCartographyVolume(result.4,terrain: signature.digest)
                guard !Task.isCancelled,surfaceRequestsAllowed,surfaceSourceSignatures[request.address] == signature else { continue }
                record(result.0,signature: signature,entities: result.3)
            } catch is CancellationError { return }
            catch {
                guard surfaceSourceSignatures[request.address] == signature else { continue }
                surfaceSourceSignatures[request.address] = nil
                surfaceSourceMetrics.failed += 1
                if readIssues.count < 16 { readIssues[request.address] = error.localizedDescription }
            }
        }
    }
}
