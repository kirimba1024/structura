import Foundation
import CryptoKit

extension MapOverview {
    func waitForHistoryNotice() async { await noticeTask?.value }

    func enableHistory() async {
        historyEnabled = true
        guard !historyLoaded else { return }
        historyLoaded = true
        if localPresentation { return }
        let key = Data(SHA256.hash(data: identity+Data("visited".utf8))),disk = historyDisk
        if let addresses = try? await compute.run({ () -> [ColumnAddress]? in
            guard let data = try disk?.read(key) else { return nil }
            let addresses = try PropertyListDecoder().decode([ColumnAddress].self,from: data)
            guard addresses.count <= 524288,addresses.allSatisfy({ (-1_875_000...1_875_000).contains($0.x) && (-1_875_000...1_875_000).contains($0.z) }) else { return nil }
            return addresses
        }) { visited = Set(addresses) }
    }

    func record(_ tile: MapOverviewColumn) async {
        guard historyEnabled,containsLocally(tile.address),tile.surface?.count == 256,tile.heights?.count == 256 else { return }
        if let previous = historyTiles[tile.address],previous.surface == tile.surface,previous.heights == tile.heights,previous.samples == tile.samples { return }
        historyRevision &+= 1
        if noticeTask == nil {
            noticeTask = Task {
                try? await Task.sleep(for: .milliseconds(200))
                guard !Task.isCancelled else { return }
                noticeTask = nil
                persistHistoryIndex()
                await changed()
            }
        }
        visited.insert(tile.address)
        if historyTiles[tile.address] == nil { historyOrder.append(tile.address) }
        historyBytes += tile.byteCount-(historyTiles[tile.address]?.byteCount ?? 0)
        historyTiles[tile.address] = tile
        while historyBytes > (localPresentation ? 256 : 64) << 20,historyHead < historyOrder.count {
            let address = historyOrder[historyHead]
            historyHead += 1; historyBytes -= historyTiles.removeValue(forKey: address)?.byteCount ?? 0
        }
        if historyHead > 4096 { historyOrder.removeFirst(historyHead); historyHead = 0 }
        if localPresentation { return }
        if let disk = historyDisk {
            let key = historyKey(tile.address)
            let write: @Sendable () -> Void = {
                let encoder = PropertyListEncoder(); encoder.outputFormat = .binary
                _ = try? disk.write(encoder.encode(tile),key: key)
            }
            if !writes.enqueue(key,bytes: tile.byteCount,preservingPending: true,operation: write) {
                await writes.waitUntilIdle()
                if let latest = historyTiles[tile.address],latest.surface != tile.surface || latest.heights != tile.heights || latest.samples != tile.samples { return }
                writes.enqueue(key,bytes: tile.byteCount,preservingPending: true,operation: write)
            }
        }
        let now = ProcessInfo.processInfo.systemUptime
        if now-indexWrittenAt >= 0.5 { indexWrittenAt = now; persistHistoryIndex() }
    }

    func persistHistoryIndex() {
        guard historyEnabled,!localPresentation,let disk = historyDisk,!visited.isEmpty else { return }
        let addresses = visited.sorted(),key = Data(SHA256.hash(data: identity+Data("visited".utf8)))
        writes.enqueue(key,bytes: addresses.count*16,preservingPending: true) {
            let encoder = PropertyListEncoder(); encoder.outputFormat = .binary
            _ = try? disk.write(encoder.encode(addresses),key: key)
        }
    }

    private func historyKey(_ address: ColumnAddress) -> Data {
        Data(SHA256.hash(data: identity+Data("surface:\(address.x),\(address.z)".utf8)))
    }

    func historyProjection(_ geometry: MapGeometry,view: DocumentView,revision: UInt64) async -> MapFrame? {
        let points = visited.filter { address in
            address.x*16 <= geometry.high.x && address.x*16+15 >= geometry.low.x &&
            address.z*16 <= geometry.high.z && address.z*16+15 >= geometry.low.z
        }.sorted()
        guard !points.isEmpty else {
            return MapFrame(origin: geometry.bounds.lower.column,width: geometry.width,pixels: Data(count: geometry.width*geometry.height*4),
                loaded: 0,total: 0,revision: revision,geometry: geometry,isApproximate: geometry.step > 1,
                known: Data(count: geometry.width*geometry.height),documentRevision: view.revision)
        }
        let cached = points.compactMap { historyTiles[$0] }
        let keys = points.filter { historyTiles[$0] == nil }.map { ($0,historyKey($0)) }
        let disk = historyDisk,materials = materials,local = localPresentation,cache = tileCache
        guard var frame = try? await compute.runCancellable({ check in
            var tiles = cached
            for (address,key) in keys {
                try check()
                guard let data = try disk?.read(key),let tile = try? PropertyListDecoder().decode(MapOverviewColumn.self,from: data),
                      tile.address == address,tile.surface?.count == 256,tile.heights?.count == 256 else { continue }
                tiles.append(tile)
            }
            var frame = try MapHistoryRaster.build(tiles,geometry: geometry,materials: materials,check: check,nativeTextures: local,cache: cache)
            frame.isComplete = tiles.count == points.count
            return frame
        }) else { return nil }
        frame.revision = revision; frame.documentRevision = view.revision
        return frame
    }
}
