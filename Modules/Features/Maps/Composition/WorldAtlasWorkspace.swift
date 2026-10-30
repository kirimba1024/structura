import AppKit
import Atlas
import PixelUI
import SwiftUI

struct WorldAtlasWorkspace: View {
    @Bindable var session: DocumentSession
    @State private var pointer: CGPoint?
    @State private var canvasSize = CGSize(width: 720, height: 480)
    @State private var drawables: [WorldAtlasDrawable] = []

    private var atlas: WorldAtlasSession { session.atlas }
    var body: some View {
        VStack(spacing: 0) {
            PixelActionGroup {
                IconActionButton(
                    "arrow.left", title: "Back · Esc", detail: "Return to the previous view. Atlas preparation stops and the visible coverage stays cached."
                ) { session.closeAtlas() }
                IconActionButton(
                    "arrow.clockwise", title: "Refresh saved world", detail: "Check this dimension's saved regions and prepare a fresh world overview.",
                    disabledReason: atlas.running ? "The atlas is already being prepared" : nil
                ) { atlas.refresh() }
                IconActionButton(
                    "stop.fill", title: "Stop atlas", detail: "Stop the background atlas worker and retain the last visible coverage.",
                    disabledReason: atlas.running ? nil : "No atlas preparation is running"
                ) { atlas.cancel() }
                IconActionButton(
                    "viewfinder", title: "Fit saved world", detail: "Fit all indexed saved chunks without moving the scene camera.",
                    disabledReason: atlas.index == nil ? "Wait for the saved chunk index" : nil
                ) { atlas.fit() }
                IconActionButton("minus.magnifyingglass", title: "Zoom atlas out", detail: "Show a wider part of the saved world.") { atlas.zoom(0.5) }
                IconActionButton("plus.magnifyingglass", title: "Zoom atlas in", detail: "Inspect the saved overview at a larger scale.") { atlas.zoom(2) }
                IconActionButton(
                    "trash", title: "Clear atlas cache", detail: "Remove only the derived atlas cache. The saved world, edits and history remain available.",
                    disabledReason: atlas.running ? "Stop atlas preparation before clearing the derived cache" : nil
                ) { atlas.clearCache() }
            }.padding(8).frame(maxWidth: .infinity)
            HStack(spacing: 8) {
                Text("World atlas").font(Appearance.body)
                Text(atlas.status).font(Appearance.note).lineLimit(2)
                if atlas.running {
                    if let progress = atlas.progress, let total = progress.total, total > 0 {
                        ProgressView(value: Double(progress.completed), total: Double(total)).frame(width: 80)
                    } else {
                        ProgressView().controlSize(.small)
                    }
                }
            }.padding(.horizontal, 8).padding(.bottom, 8).frame(maxWidth: .infinity)
            GeometryReader { geometry in
                Canvas { context, size in
                    context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Appearance.paper))
                    for y in stride(from: 0.0, to: size.height, by: 24) {
                        for x in stride(from: 0.0, to: size.width, by: 24) where Int(x / 24 + y / 24) & 1 == 0 {
                            context.fill(Path(CGRect(x: x, y: y, width: 24, height: 24)), with: .color(Appearance.muted.opacity(0.12)))
                        }
                    }
                    for drawable in drawables {
                        let image = drawable.image
                        let key = image.key
                        let scale = atlas.viewport.blocksPerPoint
                        let rect = CGRect(
                            x: size.width / 2 + (Double(key.x * key.span) - atlas.viewport.center.x) / scale,
                            y: size.height / 2 + (Double(key.z * key.span) - atlas.viewport.center.y) / scale,
                            width: Double(key.span) / scale, height: Double(key.span) / scale)
                        if let mask = drawable.mask {
                            context.withCGContext { draw in
                                draw.saveGState()
                                let flip = CGAffineTransform(translationX: 0, y: rect.minY + rect.maxY).scaledBy(x: 1, y: -1)
                                draw.concatenate(flip)
                                draw.clip(to: rect, mask: mask)
                                draw.concatenate(flip)
                                draw.setFillColor(NSColor(Appearance.paper).cgColor)
                                draw.fill(rect)
                                draw.restoreGState()
                            }
                        }
                        if let bitmap = drawable.bitmap { context.draw(Image(decorative: bitmap, scale: 1).interpolation(.none), in: rect) }
                    }
                }.overlay {
                    WorldAtlasInput(
                        pan: { atlas.pan($0) }, zoom: { factor, point in atlas.zoom(factor, at: SIMD2(Double(point.x), Double(point.y))) },
                        navigate: { session.goToAtlasPoint(SIMD2(Double($0.x), Double($0.y))) }, hover: { pointer = $0 }, back: { session.closeAtlas() })
                }
                .onChange(of: geometry.size, initial: true) { _, value in
                    canvasSize = value
                    atlas.resize(SIMD2(Double(value.width), Double(value.height)))
                }
                .hoverHint(
                    "World atlas\nDrag to pan. Scroll or pinch to zoom. Double-click verified saved terrain to move the scene camera. Esc returns to the previous view."
                )
            }
            .overlay(alignment: .top) { Rectangle().fill(Appearance.muted).frame(height: 1) }
            .overlay(alignment: .bottom) { Rectangle().fill(Appearance.muted).frame(height: 1) }
            HStack(spacing: 8) {
                if let message = atlas.pointFailure {
                    Text(message).lineLimit(2)
                } else {
                    Text("Saved terrain · checkerboard is unknown coverage")
                    if let pointer {
                        let point = atlas.viewport.world(
                            at: SIMD2(Double(pointer.x), Double(pointer.y)), size: SIMD2(Double(canvasSize.width), Double(canvasSize.height)))
                        Text("X \(Int(point.x))  Z \(Int(point.y))").monospacedDigit()
                    }
                }
            }.font(Appearance.note).padding(8).frame(maxWidth: .infinity)
        }.background(Appearance.paper).frame(maxWidth: .infinity, maxHeight: .infinity)
            .onChange(of: atlas.imageRevision, initial: true) { _, _ in
                let cached = Dictionary(uniqueKeysWithValues: drawables.map { ($0.image.id, $0) })
                drawables = atlas.images.values.map { cached[$0.id] ?? WorldAtlasDrawable(image: $0, bitmap: Self.bitmap($0), mask: Self.mask($0)) }
            }
    }

    private static func bitmap(_ image: WorldAtlasImage) -> CGImage? {
        guard let provider = CGDataProvider(data: image.rgba as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(
            width: image.key.side, height: image.key.side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: image.key.side * 4,
            space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue), provider: provider,
            decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
    private static func mask(_ image: WorldAtlasImage) -> CGImage? {
        guard let provider = CGDataProvider(data: image.known as CFData) else { return nil }
        return CGImage(
            maskWidth: image.key.side, height: image.key.side, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: image.key.side,
            provider: provider, decode: [1, 0], shouldInterpolate: false)
    }
}

private struct WorldAtlasDrawable {
    let image: WorldAtlasImage
    let bitmap: CGImage?
    let mask: CGImage?
}

private struct WorldAtlasInput: NSViewRepresentable {
    let pan: (SIMD2<Double>) -> Void
    let zoom: (Double, CGPoint) -> Void
    let navigate: (CGPoint) -> Void
    let hover: (CGPoint?) -> Void
    let back: () -> Void

    func makeNSView(context: Context) -> WorldAtlasPointerView { WorldAtlasPointerView() }
    func updateNSView(_ view: WorldAtlasPointerView, context: Context) {
        view.pan = pan
        view.zoom = zoom
        view.navigate = navigate
        view.hover = hover
        view.back = back
    }
}

private final class WorldAtlasPointerView: NSView {
    var pan: ((SIMD2<Double>) -> Void)?
    var zoom: ((Double, CGPoint) -> Void)?
    var navigate: ((CGPoint) -> Void)?
    var hover: ((CGPoint?) -> Void)?
    var back: (() -> Void)?
    private var previous: CGPoint?
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.activeInKeyWindow, .mouseMoved, .mouseEnteredAndExited, .inVisibleRect], owner: self))
    }
    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let point = convert(event.locationInWindow, from: nil)
        if event.clickCount == 2 { navigate?(point) } else { previous = point }
    }
    override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let previous { pan?(SIMD2(Double(point.x - previous.x), Double(point.y - previous.y))) }
        previous = point
    }
    override func mouseUp(with event: NSEvent) { previous = nil }
    override func mouseMoved(with event: NSEvent) { hover?(convert(event.locationInWindow, from: nil)) }
    override func mouseExited(with event: NSEvent) { hover?(nil) }
    override func scrollWheel(with event: NSEvent) { zoom?(pow(1.02, -event.scrollingDeltaY), convert(event.locationInWindow, from: nil)) }
    override func magnify(with event: NSEvent) { zoom?(max(0.1, 1 + event.magnification), convert(event.locationInWindow, from: nil)) }
    override func keyDown(with event: NSEvent) { if event.keyCode == 53 { back?() } else { super.keyDown(with: event) } }
}
