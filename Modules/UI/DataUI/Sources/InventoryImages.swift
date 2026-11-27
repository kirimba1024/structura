import Analysis
import Assets
import Concurrency
import CoreGraphics
import Foundation
import Meshing
import Observation
import PixelUI

@Observable @MainActor package final class InventoryImages {
    package typealias Loader = @Sendable (String, MaterialLibrary) throws -> RasterImage?
    package private(set) var images: [String: CGImage] = [:]
    package private(set) var prepared = Set<String>()
    private var fingerprint: Data?
    private var generation: UInt64 = 0
    private let worker: WorkPool
    private let loader: Loader

    package init(worker: WorkPool = .inventory, loader: @escaping Loader = ResourcePreview.image) {
        self.worker = worker
        self.loader = loader
    }

    package func refresh(_ names: [String], materials: MaterialLibrary?) async {
        generation &+= 1
        let ticket = generation
        if fingerprint != materials?.fingerprint {
            images = [:]
            prepared = []
            fingerprint = materials?.fingerprint
        }
        guard let materials else { return }
        let requested = Set(names.prefix(256))
        if prepared.union(requested).count > 256 {
            prepared.formIntersection(requested)
            images = images.filter { requested.contains($0.key) }
        }
        let pending = requested.subtracting(prepared).sorted()
        let loader = loader
        do {
            for offset in stride(from: 0, to: pending.count, by: 2) {
                let batch = Array(pending[offset..<min(offset + 2, pending.count)])
                let values = try await worker.runCancellable { check in
                    var values: [String: RasterImage] = [:]
                    for name in batch {
                        try check()
                        if let image = try? loader(name, materials) { values[name] = image }
                    }
                    return values
                }
                guard !Task.isCancelled, generation == ticket else { return }
                for (name, image) in values { images[name] = PixelImage.rgba(Data(image.pixels), width: image.width, height: image.height) }
                prepared.formUnion(batch)
                await Task.yield()
            }
        } catch {}
    }
}
