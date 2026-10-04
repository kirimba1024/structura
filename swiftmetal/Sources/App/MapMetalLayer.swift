import SwiftUI
import MetalKit

struct MapMetalLayer: NSViewRepresentable {
    let frame: MapFrame
    let region: MapViewRegion

    func makeNSView(context: Context) -> MapMetalView { MapMetalView() }

    func updateNSView(_ view: MapMetalView,context: Context) {
        view.frameData = frame; view.region = region
        view.setNeedsDisplay(view.bounds)
    }
}

final class MapMetalView: MTKView,MTKViewDelegate {
    private let mapRenderer: MapMetalRenderer?
    var frameData: MapFrame?
    var region: MapViewRegion?

    init() {
        let device = MTLCreateSystemDefaultDevice()
        mapRenderer = device.flatMap { try? MapMetalRenderer(device: $0) }
        super.init(frame: .zero,device: device)
        colorPixelFormat = .bgra8Unorm_srgb
        let color = NSColor(Appearance.highlight).usingColorSpace(.sRGB)!
        clearColor = MTLClearColorMake(color.redComponent,color.greenComponent,color.blueComponent,1)
        isPaused = true; enableSetNeedsDisplay = true; delegate = self
    }

    required init(coder: NSCoder) { fatalError("Map views are created programmatically") }

    func mtkView(_ view: MTKView,drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard let frameData,let region,let mapRenderer,(try? mapRenderer.prepare(frameData)) != nil,
              let drawable = currentDrawable,let descriptor = currentRenderPassDescriptor,
              let command = mapRenderer.queue.makeCommandBuffer() else { return }
        mapRenderer.encode(frame: frameData,region: region,size: drawableSize,descriptor: descriptor,command: command)
        command.present(drawable); command.commit()
    }
}
