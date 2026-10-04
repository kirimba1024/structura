import Foundation

extension MapOverview {
    func waitForHistoryNotice() async { await noticeTask?.value }

    func record(_ tile: MapOverviewColumn) async {
        guard surfaceRequestsAllowed,containsLocally(tile.address),tile.surface?.count == 256,tile.heights?.count == 256 else { return }
        if let previous = historyTiles[tile.address],previous.surface == tile.surface,previous.heights == tile.heights,previous.samples == tile.samples { return }
        historyRevision &+= 1
        if noticeTask == nil {
            noticeTask = Task {
                try? await Task.sleep(for: .milliseconds(200))
                guard !Task.isCancelled else { return }
                noticeTask = nil
                await changed()
            }
        }
        if historyTiles[tile.address] == nil { historyOrder.append(tile.address) }
        historyBytes += tile.byteCount-(historyTiles[tile.address]?.byteCount ?? 0)
        historyTiles[tile.address] = tile
        while historyBytes > 256 << 20,historyHead < historyOrder.count {
            let address = historyOrder[historyHead]
            historyHead += 1; historyBytes -= historyTiles.removeValue(forKey: address)?.byteCount ?? 0
        }
        if historyHead > 4096 { historyOrder.removeFirst(historyHead); historyHead = 0 }
    }

    func project(_ geometry: MapGeometry,view: DocumentView,revision: UInt64) async -> MapFrame? {
        guard surfaceRequestsAllowed,geometry.mode == .surface,geometry.projection == .top else { return nil }
        let tiles = historyTiles.values.filter { tile in
            let address = tile.address
            return address.x*16 <= geometry.high.x && address.x*16+15 >= geometry.low.x &&
                address.z*16 <= geometry.high.z && address.z*16+15 >= geometry.low.z
        }.sorted { $0.address < $1.address }
        let materials = materials,cache = tileCache
        guard var frame = try? await compute.runCancellable({ check in
            try MapHistoryRaster.build(tiles,geometry: geometry,materials: materials,check: check,nativeTextures: true,cache: cache)
        }),!Task.isCancelled,surfaceRequestsAllowed else { return nil }
        frame.revision = revision; frame.documentRevision = view.revision
        return frame
    }
}
