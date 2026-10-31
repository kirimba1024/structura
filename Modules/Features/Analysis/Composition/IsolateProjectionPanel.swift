import Analysis
import Meshing
import PixelUI
import Voxel
import WorldModel
import SwiftUI

struct IsolateProjectionPanel: View {
    @ObservedObject var projections: ProjectionSession
    let height: CGFloat
    var active = true
    var selected: WorldEntity? = nil
    var select: (MapEntity) -> Void = { _ in }
    var animationAction: AnyView? = nil
    @State private var expanded: MapProjection?
    @State private var viewports: [MapProjection: ProjectionViewport] = [:]
    @State private var canvasSizes: [MapProjection: SIMD2<Double>] = [:]
    private var bounds: BlockSelection? { projections.requestedBounds }

    private let layers: [(ProjectionLayers, String, Color, String)] = [
        (.cavern, "Cavern", .blue, "Show the outer space reserved around the structure, cropped at its ground level."),
        (.envelope, "Envelope", .purple, "Show the closed shell around the structure, including enclosed empty space."),
        (.aura, "Aura", .cyan, "Show the narrow clearance outside the envelope."),
        (.ground, "Ground", .orange, "Show the inferred local ground level in the side views."),
    ]

    var body: some View {
        VStack(spacing: Appearance.grid) {
            header
            VStack(spacing: Appearance.grid) {
                ForEach(0..<2, id: \.self) { row in
                    HStack(spacing: Appearance.grid) {
                        ForEach(0..<2, id: \.self) { column in layerToggle(layers[row * 2 + column]) }
                    }
                }
            }
            if let expanded {
                projection(expanded, showsTitle: false)
            } else {
                let columns = height < 640 ? 3 : 2
                VStack(spacing: Appearance.grid) {
                    ForEach(0..<(6 / columns), id: \.self) { row in
                        HStack(spacing: Appearance.grid) {
                            ForEach(0..<columns, id: \.self) { column in
                                projection(SelectionProjections.order[row * columns + column], showsTitle: true)
                            }
                        }
                    }
                }
            }
            ScrollView {
                Text(note).font(Appearance.note).foregroundStyle(projections.failure == nil ? Appearance.secondaryInk : Color.red)
                    .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }.frame(height: 40).hoverHint(note).accessibilityLabel(note)
        }
        .padding(Appearance.panelPadding).frame(width: Appearance.panelWidth, height: height)
        .background(Appearance.paper).overlay(alignment: .leading) { Rectangle().fill(Appearance.muted).frame(width: 1) }
        .onAppear { projections.mode = .sides; projections.shown = active }
        .onChange(of: active) { _, value in projections.shown = value; if !value { projections.cancel() } }
        .onDisappear { projections.shown = false; projections.cancel() }
    }

    private var header: some View {
        HStack(spacing: Appearance.grid) {
            if expanded != nil {
                IconActionButton("arrow.left", title: "Back to six sides", detail: "Return to the six views. Each view keeps its own pan and zoom.") { expanded = nil }
                    .frame(width: Appearance.controlHeight)
            }
            Text(expanded?.title ?? "Six sides").lineLimit(1)
            Spacer(minLength: 0)
            if projections.running { ProgressView().controlSize(.mini) }
            if let expanded {
                IconActionButton("minus.magnifyingglass", title: "Zoom projection out", detail: "Zoom out toward Fit without changing the Isolate.") { zoom(expanded, by: 0.5) }
                    .frame(width: Appearance.controlHeight).disabled(viewports[expanded, default: ProjectionViewport()].zoom <= 1)
                IconActionButton("plus.magnifyingglass", title: "Zoom projection in", detail: "Zoom into this side without changing the Isolate.") { zoom(expanded, by: 2) }
                    .frame(width: Appearance.controlHeight).disabled(viewports[expanded, default: ProjectionViewport()].zoom >= ProjectionViewport.maximumZoom)
            } else if let dimensions = bounds?.dimensions {
                Text("\(dimensions.x)×\(dimensions.y)×\(dimensions.z)").font(Appearance.note).lineLimit(1)
                    .hoverHint("Whole Isolate dimensions\nLocal X × Y × Z in blocks. Selecting a block does not change these views.")
            }
            if let animationAction { animationAction }
            IconActionButton("arrow.up.left.and.down.right.magnifyingglass", title: expanded == nil ? "Fit all six views" : "Fit projection",
                detail: "Restore the full view and its true proportions. Document contents and history stay unchanged.") {
                if let expanded { viewports[expanded] = ProjectionViewport() }
                else { viewports.removeAll() }
            }.frame(width: Appearance.controlHeight)
        }.frame(height: Appearance.controlHeight)
    }

    private func layerToggle(_ descriptor: (ProjectionLayers, String, Color, String)) -> some View {
        let (layer, title, color, detail) = descriptor
        let reason = layersUnavailable
        return Toggle(isOn: Binding(get: { projections.layers.contains(layer) }, set: { enabled in
            if enabled { projections.layers.insert(layer) }
            else { projections.layers.remove(layer) }
        })) {
            HStack(spacing: Appearance.grid) {
                Rectangle().fill(color).frame(width: 5, height: 12)
                Text(title).lineLimit(1)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.disabled(reason != nil && !projections.layers.contains(layer))
            .hoverHint(title + "\n" + (reason ?? detail)).accessibilityLabel(title).accessibilityHint(reason ?? detail)
    }

    private var layersUnavailable: String? {
        guard let composition = projections.composition else { return projections.failure ?? "Preparing the whole Isolate." }
        if composition.blocks == 0 {
            return composition.entities == 0 ? "This Isolate has no blocks. Add blocks to inspect volume layers." : "Diagnostic layers require blocks; entity views keep their saved pose."
        }
        if bounds?.volume == 1, composition.entities == 0 { return "Diagnostic layers are unavailable for a single-block texture view." }
        return nil
    }

    private var note: String {
        if let failure = projections.failure { return failure }
        if projections.running { return "Updating the whole Isolate…" }
        if projections.composition?.blocks == 0, projections.composition?.entities == 0 { return "This Isolate is empty. Add blocks or entities to see its shape." }
        if !projections.status.isEmpty { return projections.status }
        return expanded == nil ? "Six sides of the whole Isolate · Expand a side to inspect it." : "Drag to pan · Wheel or pinch to zoom · Fit restores the full view."
    }

    private func projection(_ side: MapProjection, showsTitle: Bool) -> some View {
        let sheet = projections.sheet,images = projections.images,icons = projections.icons
        return VStack(spacing: 0) {
            if showsTitle {
                HStack(spacing: Appearance.grid) {
                    Text(side.title).lineLimit(1)
                    Spacer(minLength: 0)
                    IconActionButton("arrow.up.left.and.arrow.down.right", title: "Expand " + side.title + " projection",
                        detail: "Inspect this side of the whole Isolate. Pan, zoom and Fit only change the view.") { expanded = side }
                        .frame(width: Appearance.controlHeight)
                }.padding(.leading, Appearance.grid).frame(height: Appearance.controlHeight)
            }
            ZStack {
                Appearance.input
                if let sheet,let index = sheet.views.firstIndex(where: { $0.geometry.projection == side }),images.indices.contains(index) {
                    GeometryReader { geometry in
                        let view = sheet.views[index], dimensions = SIMD2(view.pixelWidth, view.pixelHeight)
                        IsolateProjectionImage(image: images[index], projection: view, groundY: projections.layers.contains(.ground) ? sheet.groundY : nil,
                            entities: sheet.entities,icons: icons,selected: selected,canSelect: active && projections.markersAreCurrent,
                            viewport: Binding(get: { viewports[side, default: ProjectionViewport()] }, set: { viewports[side] = $0 }),expand: { expanded = side },select: { marker in
                                guard active,projections.markersAreCurrent,projections.sheet?.id == sheet.id else { return }
                                select(marker)
                            })
                            .onChange(of: geometry.size, initial: true) { _, size in resize(side, image: dimensions, size: size) }
                            .onChange(of: dimensions) { _, value in resize(side, image: value, size: geometry.size) }
                    }
                } else {
                    ActionIcon("square.dashed").foregroundStyle(Appearance.muted).accessibilityLabel(side.title + " projection is not ready")
                }
                if projections.failure != nil, projections.sheet != nil {
                    Text("Previous view").font(Appearance.note).padding(2).background(Appearance.paper)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading).padding(Appearance.grid).allowsHitTesting(false)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
        }.frame(maxWidth: .infinity, maxHeight: .infinity).border(Appearance.muted, width: 1)
    }

    private func zoom(_ side: MapProjection, by factor: Double) {
        guard let view = projections.sheet?.views.first(where: { $0.geometry.projection == side }) else { return }
        guard let available = canvasSizes[side] else { return }
        var state = viewports[side, default: ProjectionViewport()]
        state.magnify(by: factor, image: SIMD2(view.pixelWidth, view.pixelHeight), in: available)
        viewports[side] = state
    }

    private func resize(_ side: MapProjection, image: SIMD2<Int>, size: CGSize) {
        let available = SIMD2<Double>(size.width, size.height)
        canvasSizes[side] = available
        var state = viewports[side, default: ProjectionViewport()]
        state.resize(image: image, in: available)
        if viewports[side] != state { viewports[side] = state }
    }
}
