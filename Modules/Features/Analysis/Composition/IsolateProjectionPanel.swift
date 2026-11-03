import Analysis
import Meshing
import PixelUI
import SwiftUI
import Voxel
import WorldModel

struct IsolateProjectionPanel: View {
    @Bindable var projections: ProjectionSession
    let height: CGFloat
    var active = true
    var animationAction: AnyView? = nil
    @State private var viewports: [MapProjection: ProjectionViewport] = [:]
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
            let columns = height < 640 ? 3 : 2
            VStack(spacing: Appearance.grid) {
                ForEach(0..<(6 / columns), id: \.self) { row in
                    HStack(spacing: Appearance.grid) {
                        ForEach(0..<columns, id: \.self) { column in
                            projection(SelectionProjections.order[row * columns + column])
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
        .onAppear {
            projections.mode = .sides
            projections.shown = active
        }
        .onChange(of: active) { _, value in
            projections.shown = value
            if !value { projections.cancel() }
        }
        .onDisappear {
            projections.shown = false
            projections.cancel()
        }
    }

    private var header: some View {
        HStack(spacing: Appearance.grid) {
            Text("Six sides").lineLimit(1)
            Spacer(minLength: 0)
            if projections.running { ProgressView().controlSize(.mini) }
            if let dimensions = bounds?.dimensions {
                Text("\(dimensions.x)×\(dimensions.y)×\(dimensions.z)").font(Appearance.note).lineLimit(1)
                    .hoverHint("Whole Isolate dimensions\nLocal X × Y × Z in blocks. Selecting a block does not change these views.")
            }
            if let animationAction { animationAction }
            IconActionButton(
                "arrow.up.left.and.down.right.magnifyingglass", title: "Fit all six views",
                detail: "Restore the full view and its true proportions. Document contents and history stay unchanged."
            ) {
                viewports.removeAll()
            }.frame(width: Appearance.controlHeight)
        }.frame(height: Appearance.controlHeight)
    }

    private func layerToggle(_ descriptor: (ProjectionLayers, String, Color, String)) -> some View {
        let (layer, title, color, detail) = descriptor
        let reason = layersUnavailable
        return Toggle(
            isOn: Binding(
                get: { projections.layers.contains(layer) },
                set: { enabled in
                    if enabled { projections.layers.insert(layer) } else { projections.layers.remove(layer) }
                })
        ) {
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
            return "This Isolate has no blocks. Add blocks to inspect volume layers."
        }
        return nil
    }

    private var note: String {
        if let failure = projections.failure { return failure }
        if projections.running { return "Updating the whole Isolate…" }
        if projections.composition?.blocks == 0, projections.composition?.entities == 0 {
            return "This Isolate is empty. Add blocks or entities to see its shape."
        }
        if !projections.status.isEmpty { return projections.status }
        return "Six sides of the whole Isolate · Drag to pan · Wheel or pinch to zoom."
    }

    private func projection(_ side: MapProjection) -> some View {
        let sheet = projections.sheet
        let images = projections.images
        return VStack(spacing: 0) {
            Text(side.title).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, Appearance.grid).frame(height: Appearance.controlHeight)
            ZStack {
                Appearance.input
                if let sheet, let index = sheet.views.firstIndex(where: { $0.geometry.projection == side }), images.indices.contains(index) {
                    GeometryReader { geometry in
                        let view = sheet.views[index]
                        let dimensions = SIMD2(view.pixelWidth, view.pixelHeight)
                        IsolateProjectionImage(
                            image: images[index], projection: view, groundY: projections.layers.contains(.ground) ? sheet.groundY : nil,
                            viewport: Binding(get: { viewports[side, default: ProjectionViewport()] }, set: { viewports[side] = $0 })
                        )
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

    private func resize(_ side: MapProjection, image: SIMD2<Int>, size: CGSize) {
        let available = SIMD2<Double>(size.width, size.height)
        var state = viewports[side, default: ProjectionViewport()]
        state.resize(image: image, in: available)
        if viewports[side] != state { viewports[side] = state }
    }
}
