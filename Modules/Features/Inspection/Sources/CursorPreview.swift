import Assets
import Concurrency
import CoreGraphics
import Diagnostics
import Document
import Formats
import Foundation
import Meshing
import Observation
import Voxel
import WorldModel

@Observable @MainActor package final class CursorPreview {
    package init() {}

    private struct Key: Equatable, Sendable {
        let request: SelectionRequest
        let revision: UInt64
        let materials: Data
        let document: ObjectIdentifier
        var prepared: PreparedBlock?

        func matches(_ next: Self) -> Bool {
            request == next.request && revision == next.revision && materials == next.materials && document == next.document
                && (next.prepared == nil || prepared == next.prepared)
        }
    }
    private struct PreparedBlock: Equatable, Sendable {
        let state: BlockState?
        let dataVersion: Int
        let objects: [BlockEntity]

        init(_ clipboard: BlockClipboard) {
            state = clipboard.state(.zero)
            dataVersion = clipboard.dataVersion
            objects = clipboard.objects
        }
    }
    private enum ImageKey: Equatable, Sendable {
        case request(Key)
        case block(BlockState?, Int, Data)
    }
    private struct Prepared: Sendable {
        let raster: RasterImage
        let model: SelectionModel?
    }
    private struct Entry {
        let key: ImageKey
        let image: CGImage
        let model: SelectionModel?
        var id = UUID()
        var bytes: Int {
            let vertices = (model?.opaque.count ?? 0) + (model?.translucent.count ?? 0) + (model?.overlays.count ?? 0)
            return image.bytesPerRow * image.height + vertices * MemoryLayout<PreviewVertex>.stride
        }
    }
    package private(set) var image: CGImage?
    package private(set) var model: SelectionModel?
    package private(set) var modelID = UUID()
    package private(set) var running = false
    package private(set) var message = ""
    package weak var issues: (any IssueSink)?
    private var key: Key?
    private var entries: [Entry] = []
    private let work = LatestTask()
    private let compute = WorkPool(name: "Cursor preview", count: 1, priority: .interactive)

    package func update(_ request: SelectionRequest, revision: UInt64, document: WorldDocument, materials: MaterialLibrary, prepared: BlockClipboard? = nil) {
        let content = prepared.map(PreparedBlock.init)
        let key = Key(request: request, revision: revision, materials: materials.fingerprint, document: ObjectIdentifier(document), prepared: content)
        guard self.key?.matches(key) != true else { return }
        work.cancel()
        self.key = key
        if !message.isEmpty { message = "" }
        let readyKey: ImageKey
        if request.entity == nil, let prepared { readyKey = Self.blockKey(prepared, request: key) } else { readyKey = .request(key) }
        if let cached = cached(readyKey) {
            show(cached)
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
                    if !received {
                        image = nil
                        model = nil
                        modelID = UUID()
                    }
                    if running { running = false }
                }
            }
            do {
                let preparedModel: Prepared?
                let imageKey: ImageKey
                if let entity = request.entity {
                    imageKey = .request(key)
                    preparedModel = try await compute.runCancellable { check -> Prepared? in
                        if let effect = try EntityEffect.read(entity) { return Prepared(raster: EffectThumbnail.image(effect), model: nil) }
                        let mesh = try SurfaceMesh.build(entity: EntityTransform.aligned(entity), materials: materials, check: check)
                        guard !mesh.limitations.contains(MeshApproximation.entity(entity.id)) else { return nil }
                        return try Self.prepare(mesh, materials: materials, check: check)
                    }
                } else if let prepared {
                    imageKey = Self.blockKey(prepared, request: key)
                    if let cached = cached(imageKey) {
                        show(cached)
                        received = true
                        return
                    }
                    preparedModel = try await compute.runCancellable { check in
                        try Self.prepare(SurfaceMesh.build(prepared, materials: materials, check: check), materials: materials, check: check)
                    }
                    guard await document.revision == revision else { return }
                } else {
                    let content = try await document.readSelection(request)
                    guard work.accepts(ticket) else { return }
                    guard await document.matches(content.dependencies, in: request.selection), work.accepts(ticket) else { return }
                    var resolved = key
                    resolved.prepared = PreparedBlock(content.value)
                    self.key = resolved
                    imageKey = Self.blockKey(content.value, request: resolved)
                    if let cached = cached(imageKey) {
                        show(cached)
                        received = true
                        return
                    }
                    preparedModel = try await compute.runCancellable { check in
                        try Self.prepare(
                            SurfaceMesh.build(content.value.withoutEntities, materials: materials, check: check), materials: materials, check: check)
                    }
                    guard await document.matches(content.dependencies, in: request.selection) else { return }
                }
                guard work.accepts(ticket) else { return }
                guard let preparedModel, stride(from: 3, to: preparedModel.raster.pixels.count, by: 4).contains(where: { preparedModel.raster.pixels[$0] != 0 })
                else {
                    image = nil
                    model = nil
                    modelID = UUID()
                    received = true
                    return
                }
                let raster = preparedModel.raster
                guard let image = PixelImage.rgba(Data(raster.pixels), width: raster.width, height: raster.height) else {
                    throw WorldError.invalid("The cursor preview image could not be prepared")
                }
                let entry = Entry(key: imageKey, image: image, model: preparedModel.model)
                show(entry)
                received = true
                entries.append(entry)
                while entries.count > 16 || entries.reduce(0, { $0 + $1.bytes }) > 2_097_152 { entries.removeFirst() }
            } catch is CancellationError {} catch {
                guard work.accepts(ticket) else { return }
                let point = request.selection.lower
                message = "Cursor preview unavailable at X \(point.x), Y \(point.y), Z \(point.z): " + error.localizedDescription
                issues?.report(message, code: "inspection.preview", operation: nil)
            }
        }
    }

    private func cached(_ key: ImageKey) -> Entry? {
        guard let index = entries.firstIndex(where: { $0.key == key }) else { return nil }
        let entry = entries.remove(at: index)
        entries.append(entry)
        return entry
    }

    private func show(_ entry: Entry) {
        if image !== entry.image { image = entry.image }
        if modelID != entry.id {
            model = entry.model
            modelID = entry.id
        }
    }

    nonisolated private static func prepare(_ mesh: SurfaceMesh, materials: MaterialLibrary, check: @Sendable () throws -> Void) throws -> Prepared? {
        guard !mesh.faces.isEmpty, mesh.faces.count <= 4096 else { return nil }
        let raster = try OrthographicRaster.thumbnail(mesh, materials: materials, fit: true)
        let model = mesh.limitations.isEmpty ? try SelectionModel.build(mesh, materials: materials, check: check) : nil
        return Prepared(raster: raster, model: model)
    }

    nonisolated private static func blockKey(_ value: BlockClipboard, request: Key) -> ImageKey {
        guard value.size == SIMD3<Int>(repeating: 1), value.objects.isEmpty else { return .request(request) }
        return .block(value.state(.zero), value.dataVersion, request.materials)
    }

    package func clear() {
        guard key != nil || image != nil || model != nil || running || !message.isEmpty else { return }
        work.cancel()
        key = nil
        if image != nil { image = nil }
        if model != nil {
            model = nil
            modelID = UUID()
        }
        if running { running = false }
        if !message.isEmpty { message = "" }
    }
    package func reset() {
        clear()
        entries = []
    }
    package func modelFailed(_ message: String, id: UUID) {
        guard modelID == id, !running, model != nil else { return }
        if let index = entries.firstIndex(where: { $0.id == id }) { entries[index].id = UUID() }
        model = nil
        self.message = "Unable to display the target model: " + message
        issues?.report(self.message, code: "inspection.preview", operation: nil)
    }
    package func waitUntilIdle() async { await work.wait() }
}
