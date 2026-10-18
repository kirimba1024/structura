import Analysis
import Maps
import PixelUI
import Voxel
import Meshing
import MapsCore
import WorldModel
import SwiftUI

struct ProjectionDetail: View {
    let view: ProjectionView
    let image: CGImage
    let groundY: Int?
    let session: DocumentSession
    let back: () -> Void
    @State private var span: Double
    @State private var center: SIMD3<Double>
    @GestureState private var drag = CGSize.zero

    init(view: ProjectionView,image: CGImage,groundY: Int?,session: DocumentSession,back: @escaping () -> Void) {
        self.view = view; self.image = image; self.groundY = groundY; self.session = session; self.back = back
        let lower = view.geometry.bounds.lower.vector,upper = view.geometry.bounds.upper.vector+1
        _center = State(initialValue: (lower+upper)/2)
        _span = State(initialValue: Double(max(view.geometry.width,view.geometry.height)))
    }

    var body: some View {
        VStack(spacing: 4) {
            HStack {
                IconActionButton("arrow.left",title: "All sides",detail: "Return to the six side views without changing the selection.") { back() }.frame(width: 28)
                Text(view.geometry.projection.viewLabel).font(Appearance.note)
                Spacer(minLength: 0)
                Button("−") { span = min(4_194_304,span*2) }
                    .hoverHint("Zoom out\nShow more of this side view. The selected object's size stays unchanged.").accessibilityLabel("Zoom out")
                Button("+") { span = max(0.25,span/2) }
                    .hoverHint("Zoom in\nEnlarge this side view to inspect individual blocks.").accessibilityLabel("Zoom in")
            }.buttonStyle(PixelButtonStyle())
            GeometryReader { geometry in
                let region = region(geometry.size)
                let source = MapViewRegion(center: (view.geometry.bounds.lower.vector+view.geometry.bounds.upper.vector+1)/2,
                    span: Double(view.geometry.width),projection: view.geometry.projection,verticalSpan: Double(view.geometry.height))
                let p = region.coordinates(source.center)
                let width = geometry.size.width*source.span/region.span,height = geometry.size.height*source.height/region.height
                ZStack {
                    Appearance.paper
                    Image(decorative: image,scale: 1).resizable().interpolation(.none)
                        .frame(width: width,height: height)
                        .overlay { ProjectionGroundLine(view: view,groundY: groundY) }
                        .position(x: p.x*geometry.size.width+drag.width,y: p.y*geometry.size.height+drag.height)
                }.clipped().contentShape(Rectangle())
                    .overlay { MapScrollInput(enabled: true,zoomOnly: true) { motion,point,size in
                        navigate(motion,size: size,anchor: SIMD2(point.x/size.width,point.y/size.height))
                    } }
                    .gesture(DragGesture(minimumDistance: 3).updating($drag) { value,state,_ in state = value.translation }
                        .onEnded { value in navigate(.pan(SIMD2(value.translation.width,value.translation.height)),size: geometry.size,anchor: SIMD2(repeating: 0.5)) })
                    .simultaneousGesture(MagnifyGesture().onEnded { value in navigate(.zoom(value.magnification),size: geometry.size,anchor: SIMD2(repeating: 0.5)) })
                    .onTapGesture(count: 2) { point in
                        let world = region.position(SIMD2(point.x/geometry.size.width,point.y/geometry.size.height))
                        let cell = view.geometry.coordinate(BlockPosition(x: Int(floor(world.x)),y: Int(floor(world.y)),z: Int(floor(world.z))))
                        if let block = view.block(x: cell.x,y: cell.y) { session.look(at: block,from: view.geometry.projection) }
                    }
            }
        }
    }

    private func region(_ size: CGSize) -> MapViewRegion {
        MapViewRegion(center: center,span: span,projection: view.geometry.projection,verticalSpan: span*Double(size.height/max(1,size.width)))
    }

    private func navigate(_ motion: MapScrollMotion,size: CGSize,anchor: SIMD2<Double>) {
        guard size.width > 0,size.height > 0 else { return }
        let region = region(size)
        switch motion {
        case .pan(let delta): center = region.panned(SIMD2(delta.x/size.width,delta.y/size.height))
        case .zoom(let factor):
            let next = region.zoomed(by: factor,at: anchor,minimumSpan: 0.25)
            span = next.span; center = next.center
        }
    }
}

struct ProjectionGroundLine: View {
    let view: ProjectionView
    let groundY: Int?
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        GeometryReader { geometry in
            if let groundY,view.geometry.projection.verticalAxis == 1 {
                let y = Double(view.geometry.bounds.upper.y-groundY)/Double(view.geometry.bounds.dimensions.y)
                if (0...1).contains(y) {
                    Rectangle().fill(Appearance.ink).frame(height: 1/displayScale)
                        .position(x: geometry.size.width/2,y: (y*geometry.size.height*displayScale).rounded()/displayScale)
                }
            }
        }.allowsHitTesting(false)
    }
}
