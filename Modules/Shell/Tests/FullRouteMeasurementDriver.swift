import Assets
import Diagnostics
import Document
import Editing
import Foundation
import Maps
import MapsCore
import Meshing
import Metal
import Rendering
import Streaming
import Synchronization
import Voxel
import WorldModel
import XCTest

@testable import Shell

struct FullRouteFrameRecord: Codable, Sendable {
    let index: Int
    let slot: Int
    let action: String?
    let view: String
    let requestedAt: Double
    let completedAt: Double
    let submittedAt: Double?
    let rendererQueueMilliseconds: Double?
    let gpuMilliseconds: Double?
    let requestedDocumentRevision: UInt64
    let mapRenderID: UUID?
    let mapDocumentRevision: UInt64?
}

struct FullRouteMapReport: Codable, Sendable {
    let uploads: Int
    let textureAllocations: Int
    let uploadedBytes: Int
    let lastUploadBytes: Int
    let outputTextureBytes: Int
}

@MainActor final class FullRouteMeasurementDriver {
    let world: URL
    let session: DocumentSession
    let editing: EditingSession
    let renderer: MetalRenderer
    let texture: any MTLTexture
    private let textures: [any MTLTexture]
    private let viewport: MetalViewport
    private let mapRenderer: FullRouteMapRenderer
    private let presentationID = UUID()
    private(set) var frames: [FullRouteFrameRecord] = []
    private(set) var lastFrame: FullRouteFrameRecord?
    private var frameCount = 0
    private var availableSlots = Set(0..<RenderingResources.frameSlots)
    private var lastRequestedAt: Double?
    private(set) var lastRendererReport: [String: Any] = [:]
    let size: CGSize
    var hasWindow: Bool { viewport.window != nil }

    init(
        world: URL, materials: MaterialLibrary, output: URL, width: Int = 1280, height: Int = 720, cache: URL? = nil, issues: IssueLog? = nil
    ) async throws {
        let cacheOptions = cache.map { ["--cache", $0.path] } ?? ["--no-cache"]
        let opened = DocumentSession(options: try LaunchOptions(cacheOptions + ["--logs", output.appendingPathComponent("logs").path]), issues: issues)
        do {
            opened.open(world, preparedMaterials: materials)
            await opened.waitForOpening()
            guard let editing = opened.editing, let renderer = opened.renderer, let device = opened.device else {
                throw WorldError.invalid("The route renderer is unavailable: " + opened.details)
            }
            let backingURL = await editing.document.persistence?.url
            guard backingURL?.standardizedFileURL.resolvingSymlinksInPath() == world.standardizedFileURL.resolvingSymlinksInPath() else {
                throw WorldError.invalid("The route did not open its requested world")
            }
            let dimensions = CGSize(width: width, height: height)
            let targets = try (0..<RenderingResources.frameSlots).map { _ in try SceneCapture.texture(in: opened, width: width, height: height) }
            let view = MetalViewport(session: opened)
            view.setFrameSize(dimensions)
            let map = try FullRouteMapRenderer(deviceID: device.registryID, width: width, height: height)
            opened.startSelecting()
            self.world = world
            session = opened
            self.editing = editing
            self.renderer = renderer
            size = dimensions
            textures = targets
            texture = targets[0]
            viewport = view
            mapRenderer = map
        } catch {
            await opened.shutdown()
            throw error
        }
    }

    @discardableResult func draw(
        action: String?, record: Bool = true, delta: Double? = nil, tickSession: Bool = true, target: (any MTLTexture)? = nil
    ) async throws -> FullRouteFrameRecord {
        guard frameCount < 90_000 else { throw WorldError.invalid("The route frame trace exceeded its bound") }
        guard let slot = availableSlots.min() else { throw WorldError.invalid("The route exceeded the renderer frame admission bound") }
        let index = frameCount
        frameCount += 1
        availableSlots.remove(slot)
        defer { availableSlots.insert(slot) }
        let requested = ProcessInfo.processInfo.systemUptime
        let interval = lastRequestedAt.map { requested - $0 }
        lastRequestedAt = requested
        if tickSession { session.tick(at: requested, delta: delta ?? interval ?? 1.0 / 60, fast: false) }
        let requestedRevision = editing.documentRevision
        let submitted = FullRouteSubmission()
        let gpu: Double?
        let rendererQueue: Double?
        let mapID: UUID?
        let mapRevision: UInt64?
        let kind: String
        if !session.showsScene {
            let map = session.maps.frame
            kind = map == nil ? "waiting-map" : "map"
            mapID = map?.renderID
            mapRevision = map?.documentRevision
            gpu = try await mapRenderer.draw(map, region: session.maps.region(session.maps.projection), slot: slot, submitted: submitted)
            rendererQueue = nil
        } else {
            kind = session.showsScene ? "scene" : "waiting-map"
            mapID = nil
            mapRevision = nil
            let camera = CameraSnapshot(
                position: session.camera.position, forward: session.camera.forward,
                aspect: Float(size.width / size.height), inputAt: session.camera.inputAt)
            var frame = viewport.sceneFrame(texture: target ?? textures[slot], camera: camera)
            frame.presentationState = "Offscreen"
            frame.presentationID = presentationID
            frame.callbackAt = requested
            frame.requestInterval = interval.map { $0 * 1000 }
            frame.encoded = { submitted.mark() }
            let enqueuedAt = ProcessInfo.processInfo.systemUptime
            frame.requestedAt = enqueuedAt
            let ready = frame
            let result = await withCheckedContinuation { done in
                Task { await drawRouteScene(ready, using: renderer, enqueuedAt: enqueuedAt, done: done) }
            }
            if let error = result.error { throw WorldError.invalid(error) }
            gpu = result.gpu.isFinite && result.gpu > 0 ? result.gpu : nil
            rendererQueue = result.queue
        }
        let row = FullRouteFrameRecord(
            index: index, slot: slot, action: action, view: kind, requestedAt: requested,
            completedAt: ProcessInfo.processInfo.systemUptime, submittedAt: submitted.read(), rendererQueueMilliseconds: rendererQueue, gpuMilliseconds: gpu,
            requestedDocumentRevision: requestedRevision, mapRenderID: mapID, mapDocumentRevision: mapRevision)
        if lastFrame == nil || index > lastFrame!.index { lastFrame = row }
        if record { frames.append(row) }
        return row
    }

    func terrainReady() async throws -> Bool {
        guard let coordinator = session.coordinator else { throw WorldError.invalid("The route terrain coordinator is unavailable") }
        let status = await coordinator.statistics()
        guard status.failed == 0, status.errors.isEmpty else {
            throw WorldError.invalid("The route terrain has errors: " + status.errors.joined(separator: "; "))
        }
        return status.active == 0 && status.loaded + status.missing == status.requested
    }

    func exactReady(revision: UInt64) async throws -> Bool {
        await session.terrainDemand.wait()
        await session.coordinator?.update(position: session.camera.position)
        guard try await terrainReady() else { return false }
        let value = await renderer.report()
        lastRendererReport = try XCTUnwrap(JSONSerialization.jsonObject(with: value) as? [String: Any])
        guard let actual = (lastRendererReport["document_revision"] as? NSNumber)?.uint64Value,
            let pending = lastRendererReport["pending_replacements"] as? Int
        else {
            throw WorldError.invalid("The route renderer has no revision receipt")
        }
        return actual >= revision && pending == 0
    }

    func waitForInitialTerrain(timeout: Double = 180) async throws {
        await session.terrainDemand.wait()
        await session.coordinator?.update(position: session.camera.position)
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        while !(try await terrainReady()) {
            guard ProcessInfo.processInfo.systemUptime < deadline else { throw WorldError.invalid("The initial R512 terrain did not settle") }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    func close() async {
        await session.shutdown()
    }

    func mapReport() async -> FullRouteMapReport { await mapRenderer.report() }
}

private func drawRouteScene(
    _ frame: DrawableFrame, using renderer: isolated MetalRenderer, enqueuedAt: Double,
    done: CheckedContinuation<(gpu: Double, error: String?, queue: Double), Never>
) {
    let queue = (ProcessInfo.processInfo.systemUptime - enqueuedAt) * 1000
    renderer.draw(frame) { gpu, error in done.resume(returning: (gpu, error, queue)) }
}

private final class FullRouteSubmission: Sendable {
    private let storage = Mutex<Double?>(nil)
    func mark() { storage.withLock { $0 = ProcessInfo.processInfo.systemUptime } }
    func read() -> Double? { storage.withLock { $0 } }
}

private actor FullRouteMapRenderer {
    let renderer: MapMetalRenderer
    let textures: [any MTLTexture]

    init(deviceID: UInt64, width: Int, height: Int) throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.registryID == deviceID else {
            throw WorldError.invalid("The route map graphics device changed")
        }
        renderer = try MapMetalRenderer(device: device)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: width, height: height, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        textures = try (0..<RenderingResources.frameSlots).map { _ in
            guard let texture = device.makeTexture(descriptor: descriptor) else { throw WorldError.invalid("The route map target is unavailable") }
            return texture
        }
    }

    func draw(_ frame: MapFrame?, region: MapViewRegion, slot: Int, submitted: FullRouteSubmission) async throws -> Double? {
        let texture = textures[slot % textures.count]
        if let frame { try renderer.prepare(frame) }
        guard let command = renderer.queue.makeCommandBuffer() else { throw WorldError.invalid("The route map command is unavailable") }
        let descriptor = MTLRenderPassDescriptor()
        descriptor.colorAttachments[0].texture = texture
        descriptor.colorAttachments[0].loadAction = .clear
        descriptor.colorAttachments[0].storeAction = .store
        if let frame {
            guard
                renderer.encode(
                    frame: frame, region: region, size: CGSize(width: texture.width, height: texture.height),
                    descriptor: descriptor, command: command)
            else { throw WorldError.invalid("The route map frame could not be encoded") }
        } else {
            guard let encoder = command.makeRenderCommandEncoder(descriptor: descriptor) else { throw WorldError.invalid("The route map clear is unavailable") }
            encoder.endEncoding()
        }
        let result = await withCheckedContinuation { (done: CheckedContinuation<(Double?, String?), Never>) in
            command.addCompletedHandler { complete in
                let duration = (complete.gpuEndTime - complete.gpuStartTime) * 1000
                done.resume(returning: (duration.isFinite && duration > 0 ? duration : nil, complete.error?.localizedDescription))
            }
            submitted.mark()
            command.commit()
        }
        if let error = result.1 { throw WorldError.invalid(error) }
        return result.0
    }

    func report() -> FullRouteMapReport {
        FullRouteMapReport(
            uploads: renderer.uploads, textureAllocations: renderer.textureAllocations, uploadedBytes: renderer.uploadedBytes,
            lastUploadBytes: renderer.lastUploadBytes, outputTextureBytes: textures.reduce(0) { $0 + $1.allocatedSize })
    }
}
