import Document
import Foundation
import MapsCore
import Meshing
import WorldModel

extension MapOverview {
    package func waitForHistoryNotice() async { await noticeTask?.value }

    package func record(
        _ tile: MapOverviewColumn, source: (signature: MapSurfaceSource.Signature, fingerprint: UInt32)? = nil, entities: [WorldEntity] = [],
        entityVersion: EntityVersion? = nil
    ) {
        guard surfaceRequestsAllowed, containsLocally(tile.address), tile.surface?.count == 256, tile.heights?.count == 256 else { return }
        guard
            surfaceTiles.record(
                tile, revision: historyRevision + 1, signature: source?.signature, entities: entities, sourceFingerprint: source?.fingerprint,
                entityVersion: entityVersion)
        else {
            return
        }
        surfaceDidChange()
    }

    package func surfaceDidChange() {
        historyRevision &+= 1
        if noticeTask == nil {
            noticeTask = Task {
                try? await waitForNotice()
                guard !Task.isCancelled else { return }
                noticeTask = nil
                await changed()
            }
        }
    }

    package func project(_ geometry: MapGeometry, view: DocumentView, revision: UInt64) async -> MapFrame? {
        guard surfaceRequestsAllowed, geometry.mode == .surface, geometry.projection == .top else { return nil }
        let reportIssue = reportSurfaceIssue
        let missing = geometry.columns.filter { !surfaceTiles.contains($0) }
        lastMissingColumns = missing.count
        lastMissingSources = await store.knownCartographySources(missing)
        if !missing.isEmpty { await store.prepareCartographySurface(missing) }
        guard !Task.isCancelled, surfaceRequestsAllowed else { return nil }
        let tiles = historyTiles.values.filter { tile in
            let address = tile.tile.address
            return address.x * 16 <= geometry.high.x && address.x * 16 + 15 >= geometry.low.x && address.z * 16 <= geometry.high.z
                && address.z * 16 + 15 >= geometry.low.z
        }.sorted { $0.tile.address < $1.tile.address }
        let materials = materials
        let cache = tileCache
        let rasters = rasterCache
        var frame: MapFrame
        do {
            frame = try await compute.runCancellable { check in
                try rasters.build(tiles, geometry: geometry, materials: materials, tiles: cache, check: check)
            }
        } catch {
            if !Task.isCancelled, surfaceRequestsAllowed { await reportIssue(MapIssue(error)) }
            return nil
        }
        guard !Task.isCancelled, surfaceRequestsAllowed else { return nil }
        frame.revision = revision
        frame.documentRevision = view.revision
        return frame
    }
}
