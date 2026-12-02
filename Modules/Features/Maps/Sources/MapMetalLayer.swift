import Concurrency
import MapsCore
import Meshing
import MetalKit
import PixelUI
import SwiftUI

package struct MapMetalLayer: NSViewRepresentable {
    package let frame: MapFrame
    package let region: MapViewRegion
    package let publish: @MainActor (MapFrame) -> Void
    package let reportIssue: @MainActor (String) -> Void

    package func makeNSView(context: Context) -> MapMetalView { MapMetalView(reportIssue: reportIssue) }

    package func updateNSView(_ view: MapMetalView, context: Context) {
        view.reportIssue = reportIssue
        view.update(frame, region: region, publish: publish)
    }
    package init(
        frame: MapFrame, region: MapViewRegion, reportIssue: @escaping @MainActor (String) -> Void = { _ in }, publish: @escaping @MainActor (MapFrame) -> Void
    ) {
        self.frame = frame
        self.region = region
        self.publish = publish
        self.reportIssue = reportIssue
    }
}

package class MapMetalView: MTKView, MTKViewDelegate {
    private var mapRenderer: MapMetalRenderer?
    private let compute = WorkPool(name: "Map texture changes", count: 1, priority: .interactive)
    private let preparation = LatestTask()
    private var graphicsSetup: Task<Void, Never>?
    private var requestedID: UUID?
    private var latestFrame: MapFrame?
    private var frameData: MapFrame?
    private var region: MapViewRegion?
    package var displayedFrame: MapFrame? {
        guard let frameData, let latestFrame, let region else { return nil }
        let presentation = MapPresentation(frameData)
        guard presentation == MapPresentation(latestFrame), presentation.projection == region.projection else { return nil }
        return frameData
    }
    private var publish: @MainActor (MapFrame) -> Void = { _ in }
    package var reportIssue: @MainActor (String) -> Void
    private var lastFailure: String?

    package init(
        reportIssue: @escaping @MainActor (String) -> Void = { _ in },
        preparePipeline: @escaping @Sendable (any MTLDevice) throws -> MapMetalRenderer.Pipeline = MapMetalRenderer.preparePipeline
    ) {
        let device = MTLCreateSystemDefaultDevice()
        self.reportIssue = reportIssue
        super.init(frame: .zero, device: device)
        MetalSurface.configureOnDemand(self)
        delegate = self
        guard let device else {
            fail("Map graphics are unavailable")
            return
        }
        let compute = compute
        graphicsSetup = Task { [weak self] in
            do {
                let pipeline = try await compute.run({ try preparePipeline(device) })
                guard let self else { return }
                self.mapRenderer = try MapMetalRenderer(device: device, pipeline: pipeline)
                if let frame = self.latestFrame, let region = self.region {
                    self.update(frame, region: region, publish: self.publish)
                }
            } catch is CancellationError {
            } catch {
                self?.fail("Unable to prepare map graphics: " + error.localizedDescription)
            }
        }
    }

    package required init(coder: NSCoder) { fatalError("Map views are created programmatically") }

    package func update(_ frame: MapFrame, region: MapViewRegion, publish: @escaping @MainActor (MapFrame) -> Void) {
        let displayedID = displayedFrame?.renderID
        let moved = self.region != region
        latestFrame = frame
        self.region = region
        self.publish = publish
        if moved || displayedID != displayedFrame?.renderID { setNeedsDisplay(bounds) }
        guard requestedID != frame.renderID, let mapRenderer else { return }
        requestedID = frame.renderID
        if frameData?.renderID == frame.renderID {
            preparation.cancel()
            return
        }
        let previous = mapRenderer.textureState
        let source = mapRenderer.uploadSource
        let compute = compute
        let preparation = preparation
        preparation.start { [weak self] ticket in
            do {
                let result = try await compute.runCancellable { check in
                    var state = previous
                    let update = try state.update(frame, check: check)
                    return try source.prepare(update, state: state, check: check)
                }
                guard preparation.accepts(ticket), let self else { return }
                let renderID = frame.renderID
                try mapRenderer.install(result) { [weak self] error in
                    Task { @MainActor [weak self] in self?.fail(error, renderID: renderID) }
                }
                self.frameData = frame
                self.lastFailure = nil
                self.publish(frame)
                self.setNeedsDisplay(self.bounds)
            } catch is CancellationError {
            } catch {
                guard preparation.accepts(ticket) else { return }
                self?.requestedID = nil
                self?.fail("Unable to prepare the map image: " + error.localizedDescription)
            }
        }
    }

    package func waitUntilIdle() async {
        await graphicsSetup?.value
        await preparation.wait()
    }

    package func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    package func draw(in view: MTKView) {
        guard let region, let mapRenderer,
            let drawable = currentDrawable, let descriptor = currentRenderPassDescriptor
        else { return }
        guard let command = mapRenderer.queue.makeCommandBuffer() else {
            fail("Unable to encode the map image")
            return
        }
        let frame = displayedFrame
        if let frame {
            guard mapRenderer.encode(frame: frame, region: region, size: drawableSize, descriptor: descriptor, command: command) else {
                fail("Unable to encode the map image")
                return
            }
        } else {
            descriptor.colorAttachments[0].clearColor = MapMetalRenderer.clearColor(for: region.projection)
            guard let encoder = command.makeRenderCommandEncoder(descriptor: descriptor) else {
                fail("Unable to clear the map image")
                return
            }
            encoder.endEncoding()
        }
        let renderID = frame?.renderID
        command.addCompletedHandler { [weak self] completed in
            guard let error = completed.error?.localizedDescription else { return }
            Task { @MainActor [weak self] in self?.fail("Unable to display the map: " + error, renderID: renderID) }
        }
        command.present(drawable)
        command.commit()
    }

    private func fail(_ message: String, renderID: UUID? = nil) {
        if let renderID, requestedID != renderID && frameData?.renderID != renderID { return }
        guard lastFailure != message else { return }
        lastFailure = message
        reportIssue(message)
    }
}
