import Document
import Foundation
import MapsCore
import Meshing
import WorldModel

package struct MapSurfaceVersions: Equatable, Sendable {
    private struct Tile: Equatable, Sendable {
        let address: ColumnAddress
        let revision: UInt64
    }

    private let source: UUID
    private let tiles: [Tile]

    init(source: UUID, snapshots: some Sequence<MapSurfaceSnapshot>) {
        self.source = source
        tiles = snapshots.map { Tile(address: $0.tile.address, revision: $0.revision) }
    }

    var byteCount: Int { tiles.count * MemoryLayout<Tile>.stride }
}

extension MapOverview {
    package func waitForHistoryNotice() async { await noticeTask?.value }

    package func record(
        _ tile: MapOverviewColumn, source: (signature: MapSurfaceSource.Signature, fingerprint: UInt32)? = nil, entities: [WorldEntity] = [],
        entityVersion: EntityVersion? = nil
    ) async {
        guard surfaceRequestsAllowed, containsLocally(tile.address), tile.surface?.count == 256, tile.heights?.count == 256 else { return }
        let added = surfaceTiles.contains(tile.address) ? nil : tile.address
        guard
            surfaceTiles.record(
                tile, revision: historyRevision + 1, signature: source?.signature, entities: entities, sourceFingerprint: source?.fingerprint,
                entityVersion: entityVersion)
        else {
            return
        }
        await surfaceDidChange(added: added)
    }

    func surfaceDidChange(added: ColumnAddress?) async {
        historyRevision &+= 1
        if noticeTask == nil {
            noticeTask = Task {
                try? await waitForNotice()
                guard !Task.isCancelled else { return }
                noticeTask = nil
                let early = earlyNoticeRevision
                earlyNoticeRevision = nil
                if early != historyRevision { await changed() }
            }
        }
        guard earlyNoticeRevision == nil, let added, let visibleSurface else { return }
        let lower = visibleSurface.lower.column
        let upper = visibleSurface.upper.column
        guard (lower.x...upper.x).contains(added.x), (lower.z...upper.z).contains(added.z) else { return }
        earlyNoticeRevision = historyRevision
        await changed()
    }

    func surfaceVersions(in columns: [ColumnAddress]) -> MapSurfaceVersions? {
        guard surfaceRequestsAllowed else { return nil }
        let snapshots = columns.lazy.compactMap { self.surfaceTiles.activeSnapshot(at: $0) }
        return MapSurfaceVersions(source: surfaceSourceID, snapshots: snapshots)
    }

    package func project(_ geometry: MapGeometry, view: DocumentView, revision: UInt64) async -> MapFrame? {
        await projectSurface(geometry, columns: geometry.columns, view: view, revision: revision)?.frame
    }

    func projectSurface(_ geometry: MapGeometry, columns: [ColumnAddress], view: DocumentView, revision: UInt64) async
        -> (frame: MapFrame, versions: MapSurfaceVersions)?
    {
        guard surfaceRequestsAllowed, geometry.mode == .surface, geometry.projection == .top else { return nil }
        let reportIssue = reportSurfaceIssue
        let requested = columns.filter { !surfaceTiles.contains($0) }
        if !requested.isEmpty { await store.prepareCartographySurface(requested) }
        guard !Task.isCancelled, surfaceRequestsAllowed else { return nil }
        var missing: [ColumnAddress] = []
        let snapshots = columns.compactMap { address in
            let snapshot = surfaceTiles.activeSnapshot(at: address)
            if snapshot == nil { missing.append(address) }
            return snapshot
        }
        let versions = MapSurfaceVersions(source: surfaceSourceID, snapshots: snapshots)
        let missingKnown = await store.knownCartographySources(missing)
        guard !Task.isCancelled, surfaceRequestsAllowed else { return nil }
        let tiles = snapshots.sorted { $0.tile.address < $1.tile.address }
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
        lastMissingColumns = missing.count
        lastMissingSources = missingKnown
        frame.revision = revision
        frame.documentRevision = view.revision
        return (frame, versions)
    }
}
