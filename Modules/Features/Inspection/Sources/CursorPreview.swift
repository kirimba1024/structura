import Voxel
import Meshing
import Assets
import Document
import Diagnostics
import Concurrency
import WorldModel
import Foundation
import Combine
import CoreGraphics

@MainActor  package final class CursorPreview: ObservableObject {
    package init() {}

    private struct Key: Equatable, Sendable {
        let request: SelectionRequest
        let revision: UInt64
        let materials: Data
        let document: ObjectIdentifier
    }
    private enum ImageKey: Equatable, Sendable {
        case request(Key)
        case block(BlockState?,Int,Data)
    }
    private struct Entry { let key: ImageKey; let image: CGImage }
    @Published  package private(set) var image: CGImage?
    @Published  package private(set) var running = false
    @Published  package private(set) var message = ""
    package weak var issues: (any IssueSink)?
    private var key: Key?
    private var entries: [Entry] = []
    private let work = LatestTask()
    private let compute = WorkPool(name: "Cursor preview",count: 1,priority: .interactive)

    package func update(_ request: SelectionRequest,revision: UInt64,document: WorldDocument,materials: MaterialLibrary) {
        let key = Key(request: request,revision: revision,materials: materials.fingerprint,document: ObjectIdentifier(document))
        guard key != self.key else { return }
        work.cancel()
        self.key = key
        if !message.isEmpty { message = "" }
        if let cached = cachedImage(.request(key)) {
            if image !== cached { image = cached }
            if running { running = false }
            return
        }
        if !running { running = true }
        let compute = compute
        work.start { [weak self] ticket in
            guard let self else { return }
            var received = false
            defer {
                if work.accepts(ticket) {
                    if !received,image != nil { image = nil }
                    if running { running = false }
                }
            }
            do {
                let raster: RasterImage
                let imageKey: ImageKey
                if let entity = request.entity {
                    imageKey = .request(key)
                    raster = try await compute.runCancellable { check in
                        try OrthographicRaster.thumbnail(SurfaceMesh.build(entity: entity,materials: materials,check: check),materials: materials)
                    }
                } else {
                    let content = try await document.readSelection(request)
                    guard work.accepts(ticket) else { return }
                    imageKey = Self.blockKey(content.value,request: key)
                    guard await document.matches(content.dependencies,in: request.selection),work.accepts(ticket) else { return }
                    if let cached = cachedImage(imageKey) {
                        if image !== cached { image = cached }
                        received = true
                        return
                    }
                    raster = try await compute.runCancellable { check in
                        try OrthographicRaster.thumbnail(SurfaceMesh.build(content.value.withoutEntities,materials: materials,check: check),materials: materials)
                    }
                    guard await document.matches(content.dependencies,in: request.selection) else { return }
                }
                guard work.accepts(ticket) else { return }
                guard let image = PixelImage.rgba(Data(raster.pixels),width: raster.width,height: raster.height) else {
                    throw WorldError.invalid("The cursor preview image could not be prepared")
                }
                self.image = image
                received = true
                entries.append(Entry(key: imageKey,image: image))
                if entries.count > 16 { entries.removeFirst(entries.count-16) }
            } catch is CancellationError {}
            catch {
                guard work.accepts(ticket) else { return }
                let point = request.selection.lower
                message = "Cursor preview unavailable at X \(point.x), Y \(point.y), Z \(point.z): "+error.localizedDescription
                issues?.report(message,code: "inspection.preview",operation: nil)
            }
        }
    }

    private func cachedImage(_ key: ImageKey) -> CGImage? {
        guard let index = entries.firstIndex(where: { $0.key == key }) else { return nil }
        let entry = entries.remove(at: index)
        entries.append(entry)
        return entry.image
    }

    nonisolated private static func blockKey(_ value: BlockClipboard,request: Key) -> ImageKey {
        guard value.size == SIMD3<Int>(repeating: 1),value.objects.isEmpty else { return .request(request) }
        return .block(value.state(.zero),value.dataVersion,request.materials)
    }

    package func clear() {
        guard key != nil || image != nil || running || !message.isEmpty else { return }
        work.cancel(); key = nil
        if image != nil { image = nil }
        if running { running = false }
        if !message.isEmpty { message = "" }
    }
    package func reset() { clear(); entries = [] }
    package func waitUntilIdle() async { await work.wait() }
}
