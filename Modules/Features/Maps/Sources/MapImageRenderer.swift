import Assets
import Concurrency
import CoreGraphics
import Foundation
import MapsCore
import Meshing
import WorldModel

@MainActor package final class MapImageRenderer {
    package init() {}
    private struct Source {
        let frame: MapFrame
        let height: WorldHeight
        let publish: @MainActor (MapFrame, CGImage?, Data) -> Void
    }
    private var sources: [OrthographicProjection: Source] = [:]
    private var work: [OrthographicProjection: LatestTask] = [:]
    private let compute = WorkPool(name: "Map colors", count: 1)
    private var style = MapColorStyle()

    package func update(_ style: MapColorStyle) {
        guard self.style != style else { return }
        self.style = style
        for (key, source) in sources { render(source, key: key) }
    }

    package func render(_ frame: MapFrame, key: OrthographicProjection, height: WorldHeight, publish: @escaping @MainActor (MapFrame, CGImage?, Data) -> Void) {
        let source = Source(frame: frame, height: height, publish: publish)
        sources[key] = source
        render(source, key: key)
    }

    private func render(_ source: Source, key: OrthographicProjection) {
        let task = work[key] ?? LatestTask()
        work[key] = task
        let frame = source.frame
        let style = style
        let height = source.height
        if style == MapColorStyle() || (frame.geometry?.mode != .surface || frame.geometry?.projection.depthAxis != 1) {
            task.cancel()
            source.publish(frame, PixelImage.rgba(frame.pixels, width: frame.imageWidth, height: frame.imageHeight), frame.pixels)
            return
        }
        let compute = compute
        task.start { ticket in
            guard
                let pixels = try? await compute.runCancellable({ check in
                    try style.pixels(frame, height: height, check: check)
                }), task.accepts(ticket)
            else { return }
            var colored = frame
            colored.renderID = UUID()
            colored.pixels = pixels
            colored.textures = nil
            source.publish(colored, PixelImage.rgba(pixels, width: frame.imageWidth, height: frame.imageHeight), pixels)
        }
    }

    package func reset() {
        for task in work.values { task.cancel() }
        work.removeAll()
        sources.removeAll()
    }

    package func waitUntilIdle() async {
        for task in work.values { await task.wait() }
    }
}
