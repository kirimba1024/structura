import Foundation
import CryptoKit

extension MapOverview {
    func project(_ geometry: MapGeometry,view: DocumentView,revision: UInt64) async -> MapFrame? {
        if historyEnabled { return await historyProjection(geometry,view: view,revision: revision) }
        guard let catalog = try? await store.mapCatalog(),!Task.isCancelled else { return nil }
        if geometry.mode != .surface || geometry.projection != .top {
            let points = MapOverviewProjection.columns(geometry).filter { catalog[$0] != nil || view.created[$0] != nil }
            return await exactProjection(geometry,points: points.sorted(),view: view,revision: revision)
        }
        let points = Set(catalog.keys).union(view.created.keys).filter { address in
            address.x*16 <= geometry.high.x && address.x*16+15 >= geometry.low.x &&
            address.z*16 <= geometry.high.z && address.z*16+15 >= geometry.low.z
        }.sorted()
        guard !points.isEmpty else {
            return MapFrame(origin: geometry.bounds.lower.column,width: geometry.width,pixels: Data(count: geometry.width*geometry.height*4),
                loaded: 0,total: 0,revision: revision,geometry: geometry,isApproximate: true,known: Data(repeating: 255,count: geometry.width*geometry.height),coverage: [MapPixelRect(x: 0,y: 0,width: geometry.width,height: geometry.height)])
        }
        let pass = points.map { MapOverviewSample(address: $0,lower: $0,size: 1) }
        let height = WorldHeight(minimum: geometry.low.y,height: geometry.bounds.dimensions.y)
        let atlas = MapOverviewAtlas(points: points,height: height,geometry: geometry)
        var colors: [BlockState: UInt32] = [:]
        var complete = true
        for sample in pass {
            guard !Task.isCancelled else { return nil }
            let value = await summary(sample.address,stamp: catalog[sample.address],view: view,colors: colors)
            colors = value.colors
            complete = complete && value.readable
            if let column = value.column { _ = try? await compute.run { atlas.install(column,sample: sample) } }
            else if value.empty,sample.size == 1 {
                let empty = MapOverviewColumn(address: sample.address,sections: [:],surface: Array(repeating: 0,count: 256),heights: Array(repeating: Int32.min,count: 256))
                _ = try? await compute.run { atlas.install(empty,sample: sample) }
            }
        }
        guard var frame = try? await compute.run({ atlas.frames(loaded: pass.count,total: pass.count).first }),!Task.isCancelled else { return nil }
        frame.revision = revision
        frame.isComplete = complete
        return frame
    }

    func describe(view: DocumentView) async {
        let points: [ColumnAddress]
        if historyEnabled { points = Array(visited) }
        else {
            guard let catalog = try? await store.mapCatalog(),!Task.isCancelled else { return }
            points = Array(Set(catalog.keys).union(view.created.keys))
        }
        guard !points.isEmpty else { return }
        let height = (view.extent ?? view.initialExtent).map { WorldHeight(minimum: $0.lower.y,height: $0.dimensions.y) } ?? self.height
        guard let frame = try? await compute.run({ () -> MapFrame in
            var frame = MapOverviewAtlas(points: points,height: height).frames(loaded: 0,total: points.count)[0]
            frame.revision = view.revision
            frame.isComplete = false
            return frame
        }) else { return }
        await publish([frame])
    }

    func summary(_ address: ColumnAddress,stamp: Data?,view: DocumentView,colors: [BlockState: UInt32]) async -> (column: MapOverviewColumn?,colors: [BlockState: UInt32],readable: Bool,empty: Bool) {
        let disk = disk,materials = materials
        let created = view.created[address].map { DocumentSource.vacant(address,version: $0.dataVersion).digest } ?? Data()
        let key = Data(SHA256.hash(data: identity+Data("\(address.x),\(address.z)".utf8)+(stamp ?? Data())+(view.digests[address] ?? Data())+(view.baselineDigests[address] ?? Data())+created))
        if let cached = summaries[key] { return (cached.column,colors,true,cached.empty) }
        if let disk,let cached = try? await compute.run({ () -> MapOverviewColumn? in
            guard let data = try disk.read(key) else { return nil }
            let column = try PropertyListDecoder().decode(MapOverviewColumn.self,from: data)
            guard column.address == address,column.surface?.count == 256,column.heights?.count == 256,column.sections.allSatisfy({ (-128...127).contains($0.key) && $0.value.count == 64 }) else { return nil }
            return column
        }) { remember(cached,key: key); return (cached,colors,true,false) }
        guard !Task.isCancelled else { return (nil,colors,false,false) }
        let source: ChunkColumn?
        do { source = try await store.readTerrain(address) ?? view.created[address] }
        catch WorldError.notGenerated {
            if !Task.isCancelled { remember(nil,key: key,empty: false) }
            return (nil,colors,!Task.isCancelled,false)
        }
        catch { failedReads += 1; if readIssues.count < 16 { readIssues[address] = error.localizedDescription }; return (nil,colors,false,false) }
        guard let source else {
            if !Task.isCancelled { remember(nil,key: key) }
            return (nil,colors,!Task.isCancelled,!Task.isCancelled)
        }
        let column = view.column(source)
        let result = try? await compute.run {
            var colors = colors
            let value = MapOverviewColumn.build(column,materials: materials,colors: &colors,includeVolume: false)
            return (value,colors)
        }
        if let result,!Task.isCancelled {
            remember(result.0,key: key)
            if let disk {
                let value = result.0
                writes.enqueue(key,bytes: Summary(column: value).bytes) {
                    let encoder = PropertyListEncoder(); encoder.outputFormat = .binary
                    _ = try? disk.write(encoder.encode(value),key: key)
                }
            }
        }
        return (result?.0,result?.1 ?? colors,result != nil && !Task.isCancelled,false)
    }

    private func remember(_ column: MapOverviewColumn?,key: Data,empty: Bool = true) {
        guard summaries[key] == nil else { return }
        let entry = Summary(column: column,empty: column == nil && empty)
        summaries[key] = entry; summaryOrder.append(key); summaryBytes += entry.bytes
        while summaryBytes > 64 << 20 || summaries.count > 32768 {
            let oldest = summaryOrder.removeFirst()
            summaryBytes -= summaries.removeValue(forKey: oldest)?.bytes ?? 0
        }
    }

}
