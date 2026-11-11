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
    var active = true
    @State private var viewports: [OrthographicProjection: ProjectionViewport] = [:]
    private var bounds: BlockSelection? { projections.requestedBounds }

    private let layers: [(ProjectionLayers, String, Color, String)] = [
        (.envelope, "Envelope", .purple, "Fill protected space with violet fog while keeping the structure visible."),
        (.aura, "Aura", .cyan, "Show the narrow clearance outside the envelope as cyan fog."),
        (.cavern, "Cavern", .blue, "Show the reserved exterior space as blue fog, cropped at its ground level."),
        (.ground, "Ground guide", .orange, "Show the inferred local ground level. This guide does not generate or change blocks."),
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
            densityControl
            sectionControls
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
            projections.shown = active
        }
        .onChange(of: active) { _, value in
            projections.shown = value
        }
        .onDisappear {
            projections.shown = false
        }
        .onChange(of: bounds) { _, _ in
            guard let section = projections.section else { return }
            guard let range = sectionRange(axis: section.axis) else {
                projections.section = sectionAxes.first.flatMap { centeredSection(axis: $0) }
                return
            }
            var value = section
            value.position = min(range.upperBound, max(range.lowerBound, value.position))
            projections.section = value
        }
    }

    private var densityControl: some View {
        HStack(spacing: Appearance.grid) {
            Text("Volume fog")
            Slider(value: $projections.volumeDensity, in: VolumeOverlay.densityRange, step: 0.01)
                .accessibilityLabel("Volume fog")
                .accessibilityValue("\(Int((projections.volumeDensity * 100).rounded())) percent")
                .accessibilityIdentifier("volumeFogDensity")
            Text("\(Int((projections.volumeDensity * 100).rounded()))%")
                .monospacedDigit().frame(width: 36, alignment: .trailing).accessibilityHidden(true)
        }
        .frame(height: Appearance.controlHeight)
        .hoverHint("Volume fog\nAdjust the colored Envelope, Aura and Cavern fog in the 3D scene. The six side images keep their fixed colors.")
        .disabled(
            reason: layersUnavailable ?? (projections.layers.isDisjoint(with: .volumes) ? "Enable Envelope, Aura or Cavern first. Ground has no fog." : nil))
    }

    private var sectionControls: some View {
        VStack(spacing: Appearance.grid) {
            HStack(spacing: Appearance.grid) {
                Toggle(
                    "Cutaway",
                    isOn: Binding(
                        get: { projections.section != nil },
                        set: { projections.section = $0 ? centeredSection(axis: sectionAxes.contains(1) ? 1 : sectionAxes.first ?? 1) : nil })
                )
                .accessibilityIdentifier("volumeCutaway")
                .hoverHint(
                    "3D cutaway\nHide one side of the structure at an internal block boundary to look inside. This changes the 3D view only; blocks, entities and saved data stay unchanged."
                )
                .disabled(reason: projections.section == nil ? sectionUnavailable : nil)
                Spacer(minLength: Appearance.grid)
                Toggle("Contours", isOn: $projections.volumeContours)
                    .hoverHint("Volume contours\nAdd exact visible boundaries and faint dashed contours behind the structure.")
                    .disabled(
                        reason: projections.volumeContours
                            ? nil : layersUnavailable ?? (projections.layers.isDisjoint(with: .volumes) ? "Enable Envelope, Aura or Cavern first." : nil))
            }
            if let section = projections.section, let range = sectionRange(axis: section.axis) {
                HStack(spacing: Appearance.grid) {
                    PixelChoiceMenu(
                        selection: Binding(get: { section.axis }, set: { projections.section = centeredSection(axis: $0) }),
                        values: sectionAxes, label: { ["X", "Y", "Z"][$0] }
                    ).frame(width: 48).accessibilityLabel("Cutaway axis")
                        .hoverHint("Cutaway axis\nChoose an axis with at least two block layers. The cut stays between blocks.")
                    if range.lowerBound < range.upperBound {
                        Slider(
                            value: Binding(
                                get: { Double(min(range.upperBound, max(range.lowerBound, section.position))) },
                                set: { projections.section = VolumeSection(axis: section.axis, position: Int($0.rounded()), reversed: section.reversed) }),
                            in: Double(range.lowerBound)...Double(range.upperBound), step: 1
                        )
                        .accessibilityLabel("Cutaway boundary").accessibilityValue(sectionDescription(section))
                        .hoverHint("Cutaway boundary · blocks\n" + sectionDescription(section) + ". Move the plane between whole block layers.")
                    } else {
                        Spacer(minLength: 0)
                    }
                    Text(sectionDescription(section)).monospacedDigit().fixedSize()
                        .hoverHint("Visible side of the 3D cutaway\n" + sectionDescription(section) + ". Coordinates are local block boundaries.")
                    IconActionButton(
                        "arrow.left.arrow.right", title: "Flip section", detail: "Keep the other side of the section plane. The document stays unchanged."
                    ) {
                        var value = section
                        value.reversed.toggle()
                        projections.section = value
                    }
                }.frame(height: Appearance.controlHeight)
            }
        }
    }

    private func centeredSection(axis: Int) -> VolumeSection? {
        guard let bounds, sectionRange(axis: axis) != nil else { return nil }
        let lower = [bounds.lower.x, bounds.lower.y, bounds.lower.z][axis]
        return VolumeSection(axis: axis, position: lower + bounds.dimensions[axis] / 2, reversed: projections.section?.reversed ?? false)
    }

    private var sectionAxes: [Int] {
        (0..<3).filter { sectionRange(axis: $0) != nil }
    }

    private func sectionRange(axis: Int) -> ClosedRange<Int>? {
        guard let bounds, (0..<3).contains(axis), bounds.dimensions[axis] > 1 else { return nil }
        return ([bounds.lower.x, bounds.lower.y, bounds.lower.z][axis] + 1)...[bounds.upper.x, bounds.upper.y, bounds.upper.z][axis]
    }

    private var sectionUnavailable: String? {
        layersUnavailable ?? (sectionAxes.isEmpty ? "A cutaway needs at least two block layers along one axis." : nil)
    }

    private func sectionDescription(_ section: VolumeSection) -> String {
        "Keep \(["X", "Y", "Z"][section.axis]) \(section.reversed ? "≥" : "<") \(section.position)"
    }

    private var header: some View {
        HStack(spacing: Appearance.grid) {
            Text("3D & six sides").lineLimit(1)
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

    private func resize(_ side: OrthographicProjection, image: SIMD2<Int>, size: CGSize) {
        let available = SIMD2<Double>(size.width, size.height)
        var state = viewports[side, default: ProjectionViewport()]
        state.resize(image: image, in: available)
        if viewports[side] != state { viewports[side] = state }
    }
}
