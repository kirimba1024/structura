import Analysis
import DataUI
import PixelUI
import Voxel
import Meshing
import SwiftUI

struct ProjectionPanel: View {
    static let width = Appearance.panelWidth
    static let height = Appearance.controlHeight*2+200+36+12+16
    @ObservedObject var projections: ProjectionSession
    let session: DocumentSession
    var panelWidth: CGFloat = Self.width
    var previewHeight: CGFloat = 200
    var allowsExpansion = true
    var allowsRotation = true
    var compact = false
    var showsHeader = true
    @Environment(\.displayScale) private var displayScale
    @State private var focused: Int?

    var body: some View {
        VStack(alignment: .leading,spacing: 4) {
            if showsHeader { HStack(spacing: 4) {
                HStack(spacing: 4) {
                    ForEach(SelectionViewMode.allCases,id: \.self) { mode in
                        Button { projections.mode = mode } label: { Image(systemName: mode == .sides ? "square.stack.3d.up" : "cube") }
                            .buttonStyle(PixelButtonStyle(expands: true,selected: projections.mode == mode))
                            .frame(width: 28)
                            .hoverHint(mode == .sides ? "Six sides\nInspect orthographic views from above, below and the four sides. Click a face view to expand it." : "3D preview\nInspect the selected object in 3D. Drag to rotate; scroll or pinch to zoom.")
                    }
                }.buttonStyle(PixelButtonStyle(expands: true)).frame(width: 60)
                Spacer(minLength: 0)
                controls
            }.frame(height: Appearance.controlHeight) }
            ZStack {
                if projections.mode != .sides {
                    if projections.model != nil { SelectionModelView(session: session,projections: projections,allowsRotation: allowsRotation) }
                } else if let sheet = projections.sheet,sheet.views.count == projections.images.count {
                    if let focused,sheet.views.indices.contains(focused) {
                        ProjectionDetail(view: sheet.views[focused],image: projections.images[focused],groundY: sheet.groundY,session: session) { self.focused = nil }
                            .padding(4)
                    } else { views(sheet) }
                }
            }.frame(width: panelWidth-16,height: previewHeight).clipped().border(Appearance.muted,width: 1)
                .overlay(alignment: .topLeading) { if projections.running { ProgressView().controlSize(.mini).padding(4) } }
                .overlay(alignment: .bottomLeading) {
                    if compact,!projections.status.isEmpty {
                        Text(projections.status.components(separatedBy: " · ").first ?? projections.status).font(.system(size: 10)).lineLimit(1)
                            .padding(2).background(Appearance.paper.opacity(0.9)).padding(4).allowsHitTesting(false)
                    }
                }
            if showsLayers { ZStack(alignment: .leading) { if projections.mode == .sides,!projections.isEntity {
                HStack(spacing: 4) {
                    layer("Envelope",.envelope,color: Color(red: 190/255,green: 76/255,blue: 226/255))
                    layer("Aura",.aura,color: Color(red: 56/255,green: 192/255,blue: 224/255))
                    layer("Cavern",.cavern,color: Color(red: 88/255,green: 132/255,blue: 235/255))
                    layer("Ground",.ground,color: .black.opacity(0.45))
                }.disabled(projections.isEntity || projections.isSingleBlock)
            } }.frame(height: Appearance.controlHeight) }
            if !compact {
                ScrollView { PanelNote([!allowsRotation && projections.mode == .model ? "Scroll or pinch to zoom · Reset view restores the camera" : projections.status,projections.mode == .sides ? "Click to expand · double-click to look from a side." : ""].filter { !$0.isEmpty }.joined(separator: "\n")) }
                    .frame(height: 36)
            }
        }.font(Appearance.body).padding(8).frame(width: panelWidth,height: panelHeight,alignment: .leading)
            .background(Appearance.paper)
            .onChange(of: projections.images.count) { _,_ in focused = nil }
    }

    var controls: some View {
        ProjectionControls(projections: projections,session: session,panelWidth: panelWidth,allowsExpansion: allowsExpansion,compact: compact)
    }

    private var showsLayers: Bool { !projections.isEntity && (!compact || projections.mode == .sides && !projections.isSingleBlock) }
    private var panelHeight: CGFloat { (showsHeader ? Appearance.controlHeight : 0)+previewHeight+(compact ? 20 : 60)+(showsLayers ? Appearance.controlHeight+4 : 0) }

    private func views(_ sheet: ProjectionSheet) -> some View {
        GeometryReader { geometry in
            let dimensions = sheet.views.map { SIMD2($0.geometry.width,$0.geometry.height) }
            let tiles = ProjectionPacking.fit(dimensions,in: SIMD2(geometry.size.width,geometry.size.height))
            ZStack(alignment: .topLeading) {
                ForEach(tiles,id: \.index) { tile in
                    side(sheet.views[tile.index],image: projections.images[tile.index],scale: tile.scale,density: 1,groundY: sheet.groundY,index: tile.index)
                        .frame(width: tile.size.x,height: tile.size.y,alignment: .topLeading)
                        .offset(x: tile.origin.x,y: tile.origin.y)
                }
            }
        }
    }

    private func side(_ view: ProjectionView,image: CGImage,scale: CGFloat,density: CGFloat,groundY: Int?,index: Int) -> some View {
        VStack(alignment: .leading,spacing: 2) {
            Text(view.geometry.projection.viewLabel).font(Appearance.note).lineLimit(1).fixedSize()
            Image(decorative: image,scale: density).resizable().interpolation(.none)
                .frame(width: CGFloat(view.geometry.width)*scale,height: CGFloat(view.geometry.height)*scale)
                .overlay { ProjectionGroundLine(view: view,groundY: groundY) }
                .border(Appearance.muted,width: 1)
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { location in
                    guard !projections.running else { return }
                    guard let block = view.block(x: Int(location.x/scale),y: Int(location.y/scale)) else { return }
                    session.look(at: block,from: view.geometry.projection)
                }
                .onTapGesture { focused = index }
        }
    }

    private func layer(_ title: String,_ layer: ProjectionLayers,color: Color) -> some View {
        let selected = projections.layers.contains(layer)
        return Button {
            if selected { projections.layers.remove(layer) } else { projections.layers.insert(layer) }
        } label: {
            HStack(spacing: 3) {
                Rectangle().fill(color).frame(width: 8,height: 8)
                Text(title).font(Appearance.note).fixedSize()
            }
        }.buttonStyle(PixelButtonStyle(expands: true,selected: selected))
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct ProjectionControls: View {
    @ObservedObject var projections: ProjectionSession
    let session: DocumentSession
    let panelWidth: CGFloat
    let allowsExpansion: Bool
    let compact: Bool

    var body: some View {
        HStack(spacing: 4) {
                if panelWidth <= ProjectionPanel.width,allowsExpansion {
                    Button {
                        projections.rotationPaused = true
                        session.isolateSelection(toggle: false)
                    } label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }
                        .frame(width: 24).disabled(!session.canIsolateSelection)
                        .hoverHint("Inspect in Isolate\nShow this object in the main scene with the world hidden. Orbit, zoom and inspect it there; Show world returns to the document.")
                        .accessibilityLabel("Inspect in Isolate")
                }
                if projections.mode == .model {
                    Button { projections.orbit = ModelOrbit() } label: { Image(systemName: "arrow.counterclockwise") }
                        .frame(width: 24).hoverHint("Reset view\nRestore the preview camera and zoom without changing the object.").accessibilityLabel("Reset view")
                    Button { projections.rotationPaused.toggle() } label: { Image(systemName: projections.rotationPaused ? "play.fill" : "pause.fill") }
                        .frame(width: 24).hoverHint(projections.rotationPaused ? "Resume preview rotation\nTurn the preview automatically. The saved object stays unchanged." : "Pause preview rotation\nKeep the preview still for inspection. Drag can still turn it by hand.")
                        .accessibilityLabel(projections.rotationPaused ? "Resume rotation" : "Pause rotation")
                }
                if projections.mode == .sides,panelWidth > ProjectionPanel.width {
                    PixelPicker(title: "",selection: $projections.coloring,values: ProjectionColoring.allCases,label: { $0.title }).frame(width: 108).disabled(projections.isEntity || projections.isSingleBlock)
                } else if projections.mode == .sides,!projections.isEntity,!projections.isSingleBlock {
                    Menu {
                        ForEach(ProjectionColoring.allCases,id: \.self) { coloring in
                            Button(coloring.title) { projections.coloring = coloring }
                        }
                    } label: { Image(systemName: "paintpalette") }.frame(width: 24).hoverHint("Projection colors: "+projections.coloring.title)
                }
        }.frame(height: Appearance.controlHeight)
    }

}
