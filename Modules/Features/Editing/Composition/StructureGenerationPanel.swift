import Editing
import PixelUI
import SwiftUI
import Voxel

struct StructureGenerationPanel: View {
    @Bindable var editing: EditingSession
    var maximumHeight: CGFloat = 400

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.padding(Appearance.panelPadding)
            Rectangle().fill(Appearance.muted).frame(height: 1)
            ContentSizedScrollView(maximumHeight: max(28, maximumHeight - Appearance.controlHeight * 2 - Appearance.panelPadding * 2 - 9)) {
                parameters.padding(Appearance.panelPadding)
            }
        }.disabled(reason: unavailable)
            .onChange(of: editing.generationModel.profile) { _, _ in editing.refreshGeneration() }
            .onChange(of: editing.generationModel.domeTerrainReach) { _, _ in editing.refreshGeneration() }
            .onChange(of: editing.generationModel.seed) { _, _ in editing.refreshGeneration() }
            .onChange(of: editing.generationModel.selectedGenerator) { _, _ in editing.refreshGeneration() }
    }

    private var unavailable: String? {
        if editing.busy || editing.fileBusy { return "Wait for the current operation to finish" }
        if editing.virtualStructure != nil { return "Place this virtual structure before generating ground or a dome" }
        if editing.selectedEntity != nil || editing.selectedGroup != nil || editing.selection == nil { return "Select blocks or a region first" }
        return editing.preview != nil && !editing.hasGenerationPreview ? "Apply or cancel the current preview first" : nil
    }

    private var header: some View {
        @Bindable var generation = editing.generationModel
        let previewDetail = "Prepare this generation for review. Apply accepts the result even in Immediate mode; Cancel keeps the structure unchanged."
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: Appearance.grid) {
                PixelSegmentedPicker(
                    title: "Generator", selection: $generation.selectedGenerator, values: StructureGenerator.allCases,
                    label: { $0 == .ground ? "Ground" : "Dome" })
                TextActionButton(
                    "Preview", detail: previewDetail, hint: generation.selectedGenerator.rawValue + "\n" + previewDetail
                ) { editing.generateStructure(generation.selectedGenerator) }.fixedSize()
                TextActionButton(
                    "New variation", detail: "Change the seed and preview another shape. Apply accepts one result; Cancel discards it.",
                    disabledReason: editing.hasGenerationPreview ? nil : "Preview this generator first"
                ) { editing.newGenerationVariation() }.fixedSize()
            }
            HStack(spacing: 4) {
                Text("Seed").font(Appearance.note)
                PixelIntegerField(
                    "Generation seed", value: $generation.seed, range: Int.min...Int.max,
                    detail: "Repeat this seed with the same structure and profile to reproduce a variant.")
            }
        }
    }

    private var parameters: some View {
        @Bindable var generation = editing.generationModel
        return VStack(alignment: .leading, spacing: 8) {
            parameter("Rim", value: $generation.profile.rim, range: 0...12, detail: "Extra ground around the structure and dome seam, in blocks.")
            parameter(
                "Clearance", value: $generation.profile.clearance, range: 1...12,
                detail: "Space around the protected volume and terrain blend distance, in blocks.")
            if generation.selectedGenerator == .ground {
                parameter("Depth", value: $generation.profile.depth, range: 4...96, detail: "Maximum tail depth below the lowest ground sample, in blocks.")
                parameter("Bulge", value: $generation.profile.bulge, range: 0...12, detail: "Rounded expansion below the island's upper rim, in blocks.")
                parameter(
                    "Soil", value: $generation.profile.soil, range: 1...8,
                    detail: "Upper soil depth in blocks measured from the island surface. Lower slopes and the tail stay rocky.")
                DisclosureGroup("Dome seam · \(generation.profile.shellExtent) blocks") {
                    glassParameters
                }.font(Appearance.note)
                    .hoverHint("Dome seam\nReserve this glass-shell width around the ground so a matching dome can join it. Expand to change the shell layers.")
            } else {
                parameter(
                    "Terrain reach", value: $generation.domeTerrainReach, range: 4...96,
                    detail: "Distance to search below the expected ground for the dome foundation, in blocks.")
                glassParameters
            }
            if editing.hasGenerationPreview {
                Text((generation.isCurrent ? "" : "Previous preview · ") + generation.summary).font(Appearance.note).foregroundStyle(Appearance.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var glassParameters: some View {
        @Bindable var generation = editing.generationModel
        return VStack(alignment: .leading, spacing: 8) {
            parameter("Glass", value: $generation.profile.glassThickness, range: 1...2, detail: "Thickness of each glass shell, in blocks.")
            parameter("Layers", value: $generation.profile.glassLayers, range: 1...2, unit: nil, detail: "One shell or two separate glass shells.")
            if generation.profile.glassLayers == 2 {
                parameter("Gap", value: $generation.profile.glassGap, range: 1...4, detail: "Air gap between the glass shells, in blocks.")
            }
        }
    }

    private func parameter(_ title: String, value: Binding<Int>, range: ClosedRange<Int>, unit: String? = "blocks", detail: String) -> some View {
        HStack(spacing: 4) {
            Text(title).font(Appearance.note).fixedSize()
            PixelIntegerField(title, value: value, range: range, detail: detail)
            if let unit { Text(unit).font(Appearance.note).fixedSize() }
        }
    }
}
