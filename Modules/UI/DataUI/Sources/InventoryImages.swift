import Analysis
import Assets
import Concurrency
import CoreGraphics
import Foundation
import Meshing
import Observation
import PixelUI
import WorldModel

@Observable @MainActor package final class InventoryImages {
    package typealias Loader = @Sendable (String, MaterialLibrary) throws -> RasterImage?
    package private(set) var images: [String: CGImage] = [:]
    package private(set) var failures: [String: String] = [:]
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
            failures = [:]
            prepared = []
            fingerprint = materials?.fingerprint
        }
        guard let materials else { return }
        let requested = Set(names.prefix(256))
        if prepared.union(failures.keys).union(requested).count > 256 {
            prepared.formIntersection(requested)
            images = images.filter { requested.contains($0.key) }
            failures = failures.filter { requested.contains($0.key) }
        }
        let pending = requested.subtracting(prepared).sorted()
        let loader = loader
        do {
            for offset in stride(from: 0, to: pending.count, by: 2) {
                let batch = Array(pending[offset..<min(offset + 2, pending.count)])
                let values = try await worker.runCancellable { check in
                    var values: [String: Result<RasterImage?, Error>] = [:]
                    for name in batch {
                        try check()
                        do { values[name] = .success(try loader(name, materials)) } catch is CancellationError {
                            throw CancellationError()
                        } catch { values[name] = .failure(error) }
                    }
                    return values
                }
                guard !Task.isCancelled, generation == ticket else { return }
                for (name, result) in values {
                    do {
                        images[name] = try result.get().map { image in
                            guard let ready = PixelImage.rgba(Data(image.pixels), width: image.width, height: image.height) else {
                                throw WorldError.invalid("The inventory icon has invalid pixels")
                            }
                            return ready
                        }
                        prepared.insert(name)
                        failures[name] = nil
                    } catch {
                        images[name] = nil
                        failures[name] = error.localizedDescription
                    }
                }
                await Task.yield()
            }
        } catch is CancellationError {} catch {
            guard !Task.isCancelled, generation == ticket else { return }
            for name in pending where !prepared.contains(name) { failures[name] = error.localizedDescription }
        }
    }
}
