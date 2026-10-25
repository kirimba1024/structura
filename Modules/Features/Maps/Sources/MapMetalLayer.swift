import PixelUI
import Meshing
import MapsCore
import Concurrency
import SwiftUI
import MetalKit

package struct MapMetalLayer: NSViewRepresentable {
    package let frame: MapFrame
    package let region: MapViewRegion
    package let publish: @MainActor (MapFrame) -> Void

    package func makeNSView(context: Context) -> MapMetalView { MapMetalView() }

    package func updateNSView(_ view: MapMetalView,context: Context) {
        view.update(frame,region: region,publish: publish)
    }
    package init(frame: MapFrame, region: MapViewRegion, publish: @escaping @MainActor (MapFrame) -> Void) {
        self.frame = frame
        self.region = region
        self.publish = publish
    }
}

package class MapMetalView: MTKView,MTKViewDelegate {
    private var mapRenderer: MapMetalRenderer?
    private let compute = WorkPool(name: "Map texture changes",count: 1,priority: .interactive)
    private let preparation = LatestTask()
    private var graphicsSetup: Task<Void,Never>?
    private var requestedID: UUID?
    private var latestFrame: MapFrame?
    private var frameData: MapFrame?
    private var region: MapViewRegion?
    private var publish: @MainActor (MapFrame) -> Void = { _ in }

    package init(preparePipeline: @escaping @Sendable (any MTLDevice) throws -> MapMetalRenderer.Pipeline = MapMetalRenderer.preparePipeline) {
        let device = MTLCreateSystemDefaultDevice()
        super.init(frame: .zero,device: device)
        colorPixelFormat = .bgra8Unorm_srgb
        let color = NSColor(Appearance.highlight).usingColorSpace(.sRGB)!
        clearColor = MTLClearColorMake(color.redComponent,color.greenComponent,color.blueComponent,1)
        isPaused = true; enableSetNeedsDisplay = true; delegate = self
        guard let device else { return }
        let compute = compute
        graphicsSetup = Task { [weak self] in
            guard let pipeline = try? await compute.run({ try preparePipeline(device) }),let self else { return }
            self.mapRenderer = try? MapMetalRenderer(device: device,pipeline: pipeline)
            if let frame = self.latestFrame,let region = self.region {
                self.update(frame,region: region,publish: self.publish)
            }
        }
    }

    package required init(coder: NSCoder) { fatalError("Map views are created programmatically") }

    package func update(_ frame: MapFrame,region: MapViewRegion,publish: @escaping @MainActor (MapFrame) -> Void) {
        let changed = latestFrame?.renderID != frame.renderID || self.region != region
        latestFrame = frame
        self.region = region
        self.publish = publish
        if changed { setNeedsDisplay(bounds) }
        guard requestedID != frame.renderID,let mapRenderer else { return }
        requestedID = frame.renderID
        let previous = mapRenderer.textureState,compute = compute,preparation = preparation
        preparation.start { [weak self] ticket in
            do {
                let result = try await compute.runCancellable { check in
                    var state = previous
                    let update = try state.update(frame,check: check)
                    return (state,update)
                }
                guard preparation.accepts(ticket),let self else { return }
                try mapRenderer.prepare(result.1,state: result.0)
                self.frameData = frame
                self.publish(frame)
                self.setNeedsDisplay(self.bounds)
            } catch {
                guard preparation.accepts(ticket) else { return }
                self?.requestedID = nil
            }
        }
    }

    package func waitUntilIdle() async {
        await graphicsSetup?.value
        await preparation.wait()
    }

    package func mtkView(_ view: MTKView,drawableSizeWillChange size: CGSize) {}

    package func draw(in view: MTKView) {
        guard let frameData,let region,let mapRenderer,
              let drawable = currentDrawable,let descriptor = currentRenderPassDescriptor,
              let command = mapRenderer.queue.makeCommandBuffer() else { return }
        mapRenderer.encode(frame: frameData,region: region,size: drawableSize,descriptor: descriptor,command: command)
        command.present(drawable); command.commit()
    }
}
