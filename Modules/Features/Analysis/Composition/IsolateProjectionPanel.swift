import Analysis
import Meshing
import PixelUI
import SwiftUI
import Voxel
import WorldModel

struct IsolateProjectionPanel: View {
    @Bindable var projections: ProjectionSession
    let height: CGFloat
    var width = Appearance.panelWidth
    var showsTitle = true
    @State private var viewports: [OrthographicProjection: ProjectionViewport] = [:]
    private var bounds: BlockSelection? { projections.requestedBounds }

    private let layers: [(ProjectionLayers, String, String)] = [
        (.envelope, "Envelope", "Show protected cells, including interior air, as a translucent pink block mesh."),
        (.aura, "Aura", "Show the narrow clearance outside the envelope as a translucent cyan block mesh."),
        (.cavern, "Cavern", "Show reserved exterior cells as a translucent blue block mesh, cropped at ground level."),
        (.ground, "Ground guide", "Show the inferred local ground level. This guide does not generate or change blocks."),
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
        .padding(Appearance.panelPadding).frame(width: width, height: height)
        .background(Appearance.paper).overlay(alignment: .leading) { Rectangle().fill(Appearance.muted).frame(width: 1) }
        .onAppear {
            projections.mode = .sides
            projections.shown = true
        }
        .onDisappear {
            projections.shown = false
        }
    }

    private var header: some View {
        HStack(spacing: Appearance.grid) {
            if showsTitle { Text("Projections").lineLimit(1) }
            Spacer(minLength: 0)
            if projections.running { ProgressView().controlSize(.mini) }
            if let dimensions = bounds?.dimensions {
                Text("\(dimensions.x)×\(dimensions.y)×\(dimensions.z)").font(Appearance.note).lineLimit(1)
                    .hoverHint("Whole Isolate dimensions\nLocal X × Y × Z in blocks. Selecting a block does not change these views.")
            }
            IconActionButton(
                "arrow.up.left.and.down.right.magnifyingglass", title: "Fit all six views",
                detail: "Restore the full view and its true proportions. Document contents and history stay unchanged."
            ) {
                viewports = Dictionary(
                    uniqueKeysWithValues: (projections.sheet?.views ?? []).map { view in
                        var viewport = ProjectionViewport()
                        viewport.fit(view)
                        return (view.geometry.projection, viewport)
                    })
            }.frame(width: Appearance.controlHeight)
        }.frame(height: Appearance.controlHeight)
    }

    private func layerToggle(_ descriptor: (ProjectionLayers, String, String)) -> some View {
        let (layer, title, detail) = descriptor
        let color =
            SelectionProjections.styles.first { $0.layer == layer }.map {
                Color(red: $0.color.x / 255, green: $0.color.y / 255, blue: $0.color.z / 255)
            } ?? .orange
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
        }.hoverHint(title + "\n" + detail + " Applies to the 3D scene and all six views.").accessibilityLabel(title)
            .disabled(reason: projections.layers.contains(layer) ? nil : reason)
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
        if projections.composition?.blocks == 0 {
            return "Volume layers need blocks. The six views show all entities in this structure."
        }
        if !projections.status.isEmpty { return projections.status }
        return "Six sides of the whole Isolate · Drag to pan · Wheel or pinch to zoom."
    }

    private func projection(_ side: OrthographicProjection) -> some View {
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
                        let dimensions = viewports[side, default: ProjectionViewport()].frameSize(for: view)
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

    private func resize(_ side: OrthographicProjection, image: SIMD2<Int>, size: CGSize) {
        let available = SIMD2<Double>(size.width, size.height)
        var state = viewports[side, default: ProjectionViewport()]
        state.resize(image: image, in: available)
        if viewports[side] != state { viewports[side] = state }
    }
}
