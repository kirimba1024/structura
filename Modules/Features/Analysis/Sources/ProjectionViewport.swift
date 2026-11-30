import Foundation
import MapsCore
import Meshing
import WorldModel

package struct ProjectionViewport: Equatable, Sendable {
    private struct Fit: Equatable, Sendable {
        let content: MapGeometry
        let frame: MapGeometry
        let pixelsPerBlock: Int
    }

    package struct Rect: Equatable, Sendable {
        package let origin: SIMD2<Double>
        package let size: SIMD2<Double>
    }

    package static let maximumZoom = 32.0
    package private(set) var zoom = 1.0
    package private(set) var center = SIMD2<Double>(repeating: 0.5)
    private var explicitFit: Fit?

    package init() {}

    package func point(_ position: BlockPosition, view: ProjectionView, in viewport: SIMD2<Double>) -> SIMD2<Double>? {
        let coordinate = view.geometry.coordinate(position)
        guard (0..<view.geometry.width).contains(coordinate.x), (0..<view.geometry.height).contains(coordinate.y),
            (0..<view.geometry.depth).contains(coordinate.z)
        else { return nil }
        let rect = imageRect(for: view, in: viewport)
        guard rect.size.x > 0, rect.size.y > 0 else { return nil }
        let unit = (SIMD2(Double(coordinate.x), Double(coordinate.y)) + 0.5) / SIMD2(Double(view.geometry.width), Double(view.geometry.height))
        return rect.origin + unit * rect.size
    }

    package func frameSize(for view: ProjectionView) -> SIMD2<Int> {
        let (frame, density) = framing(for: view)
        return SIMD2(frame.width * density, frame.height * density)
    }

    package func imageRect(for view: ProjectionView, in viewport: SIMD2<Double>) -> Rect {
        let (frame, _) = framing(for: view)
        let rect = imageRect(image: frameSize(for: view), in: viewport)
        let cell = rect.size / SIMD2(Double(frame.width), Double(frame.height))
        let offset = view.geometry.coordinate(frame.position(x: 0, y: 0, depth: 0))
        return Rect(
            origin: rect.origin - SIMD2(Double(offset.x), Double(offset.y)) * cell,
            size: SIMD2(Double(view.geometry.width), Double(view.geometry.height)) * cell)
    }

    private func framing(for view: ProjectionView) -> (MapGeometry, Int) {
        if let explicitFit, explicitFit.content == view.contentGeometry { return (explicitFit.frame, explicitFit.pixelsPerBlock) }
        return (view.contentGeometry, view.contentPixelsPerBlock)
    }

    package func imageRect(image: SIMD2<Int>, in viewport: SIMD2<Double>) -> Rect {
        guard image.x > 0, image.y > 0, viewport.x > 0, viewport.y > 0,
            viewport.x.isFinite, viewport.y.isFinite
        else { return Rect(origin: .zero, size: .zero) }
        let dimensions = SIMD2<Double>(Double(image.x), Double(image.y))
        let fitted = min(viewport.x / dimensions.x, viewport.y / dimensions.y)
        let scale = (fitted >= 1 ? floor(fitted) : fitted) * zoom
        let size = dimensions * scale
        return Rect(origin: viewport / 2 - center * size, size: size)
    }

    package mutating func fit(_ view: ProjectionView? = nil) {
        zoom = 1
        center = SIMD2(repeating: 0.5)
        if let view, view.contentGeometry != view.geometry {
            explicitFit = Fit(content: view.contentGeometry, frame: view.geometry, pixelsPerBlock: view.pixelsPerBlock)
        } else {
            explicitFit = nil
        }
    }

    package mutating func magnify(by factor: Double, image: SIMD2<Int>, in viewport: SIMD2<Double>, at anchor: SIMD2<Double>? = nil) {
        guard factor.isFinite, factor > 0 else { return }
        let before = imageRect(image: image, in: viewport)
        guard before.size.x > 0, before.size.y > 0 else { return }
        let anchor = anchor ?? viewport / 2
        guard anchor.x.isFinite, anchor.y.isFinite else { return }
        let point = (anchor - before.origin) / before.size
        zoom = min(Self.maximumZoom, max(1, zoom * factor))
        let size = imageRect(image: image, in: viewport).size
        center = point - (anchor - viewport / 2) / size
        constrain(image: image, in: viewport)
    }

    package mutating func pan(by delta: SIMD2<Double>, image: SIMD2<Int>, in viewport: SIMD2<Double>) {
        guard delta.x.isFinite, delta.y.isFinite else { return }
        let rect = imageRect(image: image, in: viewport)
        guard rect.size.x > 0, rect.size.y > 0 else { return }
        center -= delta / rect.size
        constrain(image: image, in: viewport)
    }

    package mutating func resize(image: SIMD2<Int>, in viewport: SIMD2<Double>) {
        let rect = imageRect(image: image, in: viewport)
        guard rect.size.x > 0, rect.size.y > 0 else { return }
        constrain(image: image, in: viewport)
    }

    private mutating func constrain(image: SIMD2<Int>, in viewport: SIMD2<Double>) {
        let size = imageRect(image: image, in: viewport).size
        for axis in 0..<2 {
            let margin = max(0, 1 - viewport[axis] / size[axis]) / 2
            center[axis] = min(0.5 + margin, max(0.5 - margin, center[axis]))
        }
    }
}
