import Analysis
import Meshing
import PixelUI
import WorldModel
import AppKit
import SwiftUI

struct IsolateProjectionImage: NSViewRepresentable {
    let image: CGImage
    let projection: ProjectionView
    let groundY: Int?
    let entities: [MapEntity]
    let icons: [String:CGImage]
    let selected: WorldEntity?
    let canSelect: Bool
    @Binding var viewport: ProjectionViewport
    let expand: () -> Void
    let select: (MapEntity) -> Void

    func makeNSView(context: Context) -> IsolateProjectionCanvas { IsolateProjectionCanvas(frame: .zero) }

    func updateNSView(_ view: IsolateProjectionCanvas, context: Context) {
        view.image = image
        view.projection = projection
        view.groundY = groundY
        view.entities = entities
        view.icons = icons
        view.selected = selected
        view.canSelect = canSelect
        view.viewport = viewport
        view.changed = { viewport = $0 }
        view.expand = expand
        view.select = select
        view.setAccessibilityLabel(projection.geometry.projection.title + " projection of the whole Isolate")
        view.setAccessibilityValue("Zoom \(Int((viewport.zoom * 100).rounded())) percent")
        view.needsDisplay = true
    }
}

@MainActor final class IsolateProjectionCanvas: NSView {
    var image: CGImage?
    var projection: ProjectionView?
    var groundY: Int?
    var entities: [MapEntity] = []
    var icons: [String:CGImage] = [:]
    var selected: WorldEntity?
    var canSelect = false
    var viewport = ProjectionViewport()
    var changed: (ProjectionViewport) -> Void = { _ in }
    var expand: () -> Void = {}
    var select: (MapEntity) -> Void = { _ in }
    private var previousPoint: CGPoint?
    private var pressedPoint: CGPoint?
    private var pressedEntity: WorldEntity?
    private var pressedImage: CGImage?
    private var dragged = false

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        toolTip = "Click an entity icon to select · Drag or two-finger scroll to pan · Wheel or pinch to zoom · Double-click to expand · 0 to fit"
        setAccessibilityHelp(toolTip)
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    private var imageSize: SIMD2<Int> { SIMD2(image?.width ?? 0, image?.height ?? 0) }
    private var viewportSize: SIMD2<Double> { SIMD2(Double(bounds.width), Double(bounds.height)) }

    var visibleMarkers: [MapMarkerLayout.Marker] {
        guard let projection else { return [] }
        return MapMarkerLayout.visible(entities,size: bounds.size,icons: true,selected: selected) { entity in
            viewport.point(entity.position,view: projection,in: viewportSize).map { CGPoint(x: $0.x,y: $0.y) }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor(Appearance.input).setFill()
        bounds.fill()
        guard let image else { return }
        let geometry = viewport.imageRect(image: imageSize, in: viewportSize)
        let rect = CGRect(x: geometry.origin.x, y: geometry.origin.y, width: geometry.size.x, height: geometry.size.y)
        NSGraphicsContext.current?.imageInterpolation = .none
        NSImage(cgImage: image, size: NSSize(width: CGFloat(image.width), height: CGFloat(image.height)))
            .draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        if let groundY, let projection, projection.geometry.projection.verticalAxis == 1 {
            let row = projection.geometry.coordinate(.init(x: projection.geometry.bounds.lower.x, y: groundY, z: projection.geometry.bounds.lower.z)).y
            if (0..<projection.geometry.height).contains(row) {
                let y = rect.minY + (Double(row) + 0.5) / Double(projection.geometry.height) * rect.height
                let line = NSBezierPath()
                line.move(to: CGPoint(x: rect.minX, y: y))
                line.line(to: CGPoint(x: rect.maxX, y: y))
                line.lineWidth = 1
                NSColor(Color.orange).setStroke()
                line.stroke()
            }
        }
        for marker in visibleMarkers {
            let point = marker.point
            if MapMarkerLayout.same(marker.entity.entity,selected) {
                let outline = NSBezierPath(rect: CGRect(x: point.x-14,y: point.y-14,width: 28,height: 28))
                outline.lineWidth = 4; NSColor.black.setStroke(); outline.stroke()
                outline.lineWidth = 2; NSColor.yellow.setStroke(); outline.stroke()
            }
            if let key = marker.entity.icon,let icon = icons[key] {
                let scale = 24/CGFloat(max(icon.width,icon.height)),size = CGSize(width: CGFloat(icon.width)*scale,height: CGFloat(icon.height)*scale)
                NSImage(cgImage: icon,size: size).draw(in: CGRect(x: point.x-size.width/2,y: point.y-size.height/2,width: size.width,height: size.height),
                    from: .zero,operation: .sourceOver,fraction: 1,respectFlipped: true,hints: nil)
            } else {
                let dot = NSBezierPath(rect: CGRect(x: floor(point.x)-2,y: floor(point.y)-2,width: 5,height: 5))
                NSColor.orange.setFill(); dot.fill(); NSColor(Appearance.ink).setStroke(); dot.stroke()
            }
        }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let point = convert(event.locationInWindow,from: nil)
        previousPoint = point; pressedPoint = point; dragged = event.clickCount > 1
        pressedEntity = canSelect ? MapMarkerLayout.hit(point,markers: visibleMarkers,icons: true)?.entity : nil
        pressedImage = image
        if event.clickCount == 2 { expand() }
    }

    override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let pressedPoint else { return }
        guard dragged || hypot(point.x-pressedPoint.x,point.y-pressedPoint.y) >= 4 else { return }
        dragged = true
        if let previousPoint {
            viewport.pan(by: SIMD2(Double(point.x - previousPoint.x), Double(point.y - previousPoint.y)), image: imageSize, in: viewportSize)
            publish()
        }
        previousPoint = point
    }

    override func mouseUp(with event: NSEvent) {
        defer { previousPoint = nil; pressedPoint = nil; pressedEntity = nil; pressedImage = nil; dragged = false }
        let point = convert(event.locationInWindow,from: nil)
        guard canSelect,!dragged,let image,let pressedImage,image === pressedImage,let pressedEntity,
              let marker = MapMarkerLayout.hit(point,markers: visibleMarkers,icons: true),MapMarkerLayout.same(marker.entity,pressedEntity) else { return }
        select(marker)
    }

    override func scrollWheel(with event: NSEvent) {
        if event.hasPreciseScrollingDeltas, !event.modifierFlags.contains(.option) {
            viewport.pan(by: SIMD2(-Double(event.scrollingDeltaX), -Double(event.scrollingDeltaY)), image: imageSize, in: viewportSize)
        } else {
            zoom(pow(1.12, Double(event.scrollingDeltaY)), at: convert(event.locationInWindow, from: nil))
            return
        }
        publish()
    }

    override func magnify(with event: NSEvent) {
        zoom(max(0.01, 1 + Double(event.magnification)), at: convert(event.locationInWindow, from: nil))
    }

    override func keyDown(with event: NSEvent) {
        switch event.charactersIgnoringModifiers {
        case "0": viewport.fit(); publish()
        case "+", "=": zoom(2)
        case "-": zoom(0.5)
        default: super.keyDown(with: event)
        }
    }

    private func zoom(_ factor: Double, at point: CGPoint? = nil) {
        viewport.magnify(by: factor, image: imageSize, in: viewportSize, at: point.map { SIMD2(Double($0.x), Double($0.y)) })
        publish()
    }

    private func publish() {
        needsDisplay = true
        changed(viewport)
    }
}
