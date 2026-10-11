import Voxel
import Meshing
import MapsCore
import Assets
import Document
import Concurrency
import Foundation
import Combine
import CoreGraphics

@MainActor  package final class CursorPreview: ObservableObject {
    package init() {}

    private struct Key: Equatable {
        let request: SelectionRequest
        let revision: UInt64
    }
    private struct Entry { let key: Key; let image: CGImage }
    @Published  package private(set) var image: CGImage?
    @Published  package private(set) var running = false
    private var key: Key?
    private var entries: [Entry] = []
    private let work = LatestTask()
    private let compute = WorkPool(name: "Cursor preview",count: 1,priority: .interactive)

    package func update(_ request: SelectionRequest,revision: UInt64,document: WorldDocument,materials: MaterialLibrary) {
        let key = Key(request: request,revision: revision)
        guard key != self.key else { return }
        work.cancel()
        self.key = key
        image = nil
        running = false
        if let index = entries.firstIndex(where: { $0.key == key }) {
            let entry = entries.remove(at: index)
            entries.append(entry)
            image = entry.image
            return
        }
        running = true
        let compute = compute
        work.start { [weak self] ticket in
            guard let self else { return }
            defer { if work.accepts(ticket) { running = false } }
            do {
                let raster: RasterImage
                if let entity = request.entity {
                    raster = try await compute.runCancellable { check in
                        try OrthographicRaster.thumbnail(SurfaceMesh.build(entity: entity,materials: materials,check: check),materials: materials)
                    }
                } else {
                    let content = try await document.readSelection(request)
                    guard work.accepts(ticket) else { return }
                    raster = try await compute.runCancellable { check in
                        try OrthographicRaster.thumbnail(SurfaceMesh.build(content.value.withoutEntities,materials: materials,check: check),materials: materials)
                    }
                    guard await document.matches(content.dependencies,in: request.selection) else { return }
                }
                guard work.accepts(ticket),let image = PixelImage.rgba(Data(raster.pixels),width: raster.width,height: raster.height) else { return }
                self.image = image
                entries.append(Entry(key: key,image: image))
                if entries.count > 16 { entries.removeFirst(entries.count-16) }
            } catch {}
        }
    }

    package func clear() {
        guard key != nil || image != nil || running else { return }
        work.cancel(); key = nil
        if image != nil { image = nil }
        if running { running = false }
    }
    package func reset() { clear(); entries = [] }
    package func waitUntilIdle() async { await work.wait() }
}
