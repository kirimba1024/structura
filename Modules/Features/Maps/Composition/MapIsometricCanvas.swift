import Maps
import PixelUI
import Voxel
import Meshing
import MapsCore
import Formats
import Rendering
import WorldModel
import SwiftUI
import MetalKit

struct MapIsometricCanvas: View {
    @Bindable var session: DocumentSession
    @GestureState private var translation = CGSize.zero
    @GestureState private var magnification = 1.0
    @GestureState private var anchor = UnitPoint.center
    @State private var picking = MapIsometricPicking()

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let base = session.maps.isometricRegion(size: size)
            let zoomed = base.zoomed(by: magnification,at: SIMD2(anchor.x,anchor.y))
            let region = IsometricMapRegion(center: zoomed.panned(SIMD2(translation.width/max(1,size.width),translation.height/max(1,size.height))),
                span: zoomed.span,turn: zoomed.turn,aspect: zoomed.aspect)
            IsometricMetalLayer(renderer: session.renderer,region: region,selection: session.editing?.overlay,preview: session.editing?.presentedPreview?.render,
                entityShapes: [session.editing?.sceneEntityShape,session.scenePlayer.selectedShape].compactMap { $0 },hover: picking.hoverBox,entityKeys: visibleEntityKeys,marker: session.maps.marker,grid: session.maps.chunkGrid,height: session.maps.mapHeightRange)
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let point):
                        var ray = IsometricMetalView.camera(region).ray(x: point.x/size.width*2-1,y: 1-point.y/size.height*2)
                        ray.includesFluids = NSEvent.modifierFlags.contains(.option)
                        picking.hover(ray,in: session)
                    case .ended: picking.clearHover()
                    }
                }
                .background(MapScrollInput(enabled: true,zoomOnly: false,click: { point,size,count,flags in
                    click(point,size: size,region: region,teleport: count > 1,extending: flags.contains(.shift),fluids: flags.contains(.option))
                }) { motion,point,size in
                    session.maps.scroll(motion,size: size,projection: .top,anchor: SIMD2(point.x/size.width,point.y/size.height))
                })
                .simultaneousGesture(DragGesture(minimumDistance: 4).updating($translation) { value,state,_ in state = value.translation }
                    .onEnded { session.maps.pan($0.translation,size: size) })
                .simultaneousGesture(MagnifyGesture().updating($magnification) { value,state,_ in
                    let factor = Double(value.magnification)
                    if factor.isFinite,factor > 0 { state = factor }
                }.updating($anchor) { value,state,_ in state = value.startAnchor }.onEnded { value in
                    session.maps.scroll(.zoom(Double(value.magnification)),size: size,projection: .top,anchor: SIMD2(value.startAnchor.x,value.startAnchor.y))
                })
                .onChange(of: region) { picking.cancel() }
                .onDisappear { picking.cancel() }
                .overlay(alignment: .topLeading) {
                    VStack(alignment: .leading,spacing: 4) {
                        if !picking.hoverLabel.isEmpty { Text(picking.hoverLabel) }
                        Text(selectionLabel)
                    }.font(Appearance.note).padding(8).background(Appearance.paper).allowsHitTesting(false)
                }
        }.clipped()
    }

    private var selectionLabel: String {
        if let player = session.scenePlayer.selected { return player.name }
        guard let editing = session.editing,let identity = editing.selectionIdentity else { return "Isometric · Loaded terrain" }
        return "Selected: "+identity.title+" · "+identity.kind
    }

    private var visibleEntityKeys: Set<Data>? {
        guard session.maps.creatureFamily != .all,let frame = session.maps.contents[.top]?.frame else { return nil }
        return Set(session.maps.visibleEntities(frame).compactMap { $0.entity }.compactMap { try? EntityTree.digest(EntityTree.renderNode($0.data)) })
    }

    private func click(_ point: CGPoint,size: CGSize,region: IsometricMapRegion,teleport: Bool,extending: Bool,fluids: Bool) {
        guard MapInteraction.contains(point,size: size) else { return }
        let camera = IsometricMetalView.camera(region)
        var ray = camera.ray(x: point.x/size.width*2-1,y: 1-point.y/size.height*2)
        ray.includesFluids = fluids
        picking.pick(ray,in: session,teleport: teleport,extending: extending)
    }
}

private struct IsometricMetalLayer: NSViewRepresentable {
    let renderer: MetalRenderer?
    let region: IsometricMapRegion
    let selection: SelectionOverlay?
    let preview: RenderPreview?
    let entityShapes: [EntityShape]
    let hover: OutlineBox?
    let entityKeys: Set<Data>?
    let marker: BlockPosition?
    let grid: Bool
    let height: WorldHeight

    func makeNSView(context: Context) -> IsometricMetalView { IsometricMetalView() }
    func updateNSView(_ view: IsometricMetalView,context: Context) {
        view.renderer = renderer; view.region = region; view.selection = selection; view.marker = marker
        view.preview = preview; view.entityShapes = entityShapes; view.hover = hover; view.entityKeys = entityKeys
        view.guides = nil
        view.grid = grid
        view.refresh()
    }
}

final class IsometricMetalView: MTKView,MTKViewDelegate {
    var renderer: MetalRenderer?
    var region: IsometricMapRegion?
    var selection: SelectionOverlay?
    var preview: RenderPreview?
    var entityShapes: [EntityShape] = []
    var hover: OutlineBox?
    var entityKeys: Set<Data>?
    var marker: BlockPosition?
    var guides: GuideLines?
    var grid = false
    private var submitting = false
    private var dirty = false

    init() {
        super.init(frame: .zero,device: MTLCreateSystemDefaultDevice())
        colorPixelFormat = .bgra8Unorm_srgb
        framebufferOnly = false
        isPaused = true; enableSetNeedsDisplay = true; delegate = self
    }
    required init(coder: NSCoder) { fatalError("Map views are created programmatically") }

    static func camera(_ region: IsometricMapRegion) -> CameraSnapshot {
        CameraSnapshot(position: region.eye,forward: SIMD3<Float>(region.forward),aspect: Float(region.aspect),inputAt: nil,orthographicSpan: Float(region.span/region.aspect))
    }

    func refresh() { dirty = true; setNeedsDisplay(bounds) }
    func mtkView(_ view: MTKView,drawableSizeWillChange size: CGSize) { refresh() }

    func draw(in view: MTKView) {
        guard !submitting,let renderer,let drawable = currentDrawable,let frame = sceneFrame(texture: drawable.texture,drawable: drawable) else { return }
        submitting = true; dirty = false
        Task { [weak self] in
            await renderer.draw(frame) { [weak self] _,_ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    submitting = false
                    if dirty { setNeedsDisplay(bounds) }
                }
            }
        }
    }

    func sceneFrame(texture: any MTLTexture,drawable: (any CAMetalDrawable)? = nil) -> DrawableFrame? {
        guard let region else { return nil }
        var frame = DrawableFrame(texture: texture,drawable: drawable,camera: Self.camera(region),selection: selection,preview: preview,
            auras: entityShapes.map { EntityAura(shape: $0,selected: true) },guides: guides)
        frame.view.animatedTextures = false
        frame.view.surfaceGrid = grid
        frame.visibleEntityKeys = entityKeys
        frame.hover = hover ?? marker.map { OutlineBox(BlockSelection($0,$0)) }
        return frame
    }
}
