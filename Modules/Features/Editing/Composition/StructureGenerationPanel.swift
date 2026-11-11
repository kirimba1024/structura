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
        }.disabled(
            editing.busy || editing.fileBusy || editing.selectedEntity != nil || editing.selectedGroup != nil || editing.selection == nil
                || editing.virtualStructure != nil
                || editing.preview != nil && !editing.hasGenerationPreview
        )
        .onChange(of: editing.generationModel.profile) { _, _ in editing.refreshGeneration() }
        .onChange(of: editing.generationModel.seed) { _, _ in editing.refreshGeneration() }
        .onChange(of: editing.generationModel.selectedGenerator) { _, _ in editing.refreshGeneration() }
    }

    private var header: some View {
        @Bindable var generation = editing.generationModel
        return VStack(alignment: .leading, spacing: 8) {
            PixelActionGroup {
                PixelChoiceToggle(
                    selection: $generation.selectedGenerator, values: (StructureGenerator.ground, .dome),
                    symbol: { $0 == .ground ? "mountain.2" : "oval.tophalf.filled" }, title: { $0 == .ground ? "Ground" : "Dome" },
                    detail: {
                        $0 == .ground ? "Generate a hanging island beneath this structure." : "Generate a glass shell and sealed base around this structure."
                    })
                IconActionButton(
                    "eye", title: generation.selectedGenerator.rawValue,
                    detail: "Prepare this generation for review. Apply accepts the result even in Immediate mode; Cancel keeps the structure unchanged."
                ) { editing.generateStructure(generation.selectedGenerator) }
                IconActionButton(
                    "dice", title: "New variation", detail: "Change the seed and preview another shape. Apply accepts one result; Cancel discards it."
                ) { editing.newGenerationVariation() }.disabled(!editing.hasGenerationPreview)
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
            HStack(spacing: 4) {
                parameter("Rim", value: $generation.profile.rim, range: 0...12, detail: "Extra ground around the structure and dome seam, in blocks.")
                parameter(
                    "Clearance", value: $generation.profile.clearance, range: 1...12,
                    detail: "Space around the protected volume and terrain blend distance, in blocks.")
            }
            if generation.selectedGenerator == .ground {
                HStack(spacing: 4) {
                    parameter("Depth", value: $generation.profile.depth, range: 4...96, detail: "Maximum tail depth below the lowest ground sample, in blocks.")
                    parameter("Bulge", value: $generation.profile.bulge, range: 0...12, detail: "Rounded expansion below the island's upper rim, in blocks.")
                }
                parameter(
                    "Soil", value: $generation.profile.soil, range: 1...8,
                    detail: "Upper soil depth in blocks measured from the island surface. Lower slopes and the tail stay rocky.")
                DisclosureGroup("Dome seam · \(generation.profile.shellExtent) blocks") {
                    glassParameters
                }.font(Appearance.note)
                    .hoverHint("Dome seam\nReserve this glass-shell width around the ground so a matching dome can join it. Expand to change the shell layers.")
            } else {
                parameter(
                    "Terrain reach", value: $generation.profile.depth, range: 4...96,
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
            HStack(spacing: 4) {
                parameter("Glass", value: $generation.profile.glassThickness, range: 1...2, detail: "Thickness of each glass shell, in blocks.")
                parameter("Layers", value: $generation.profile.glassLayers, range: 1...2, detail: "One shell or two separate glass shells.")
            }
            if generation.profile.glassLayers == 2 {
                parameter("Gap", value: $generation.profile.glassGap, range: 1...4, detail: "Air gap between the glass shells, in blocks.")
            }
        }
    }

    private func parameter(_ title: String, value: Binding<Int>, range: ClosedRange<Int>, detail: String) -> some View {
        HStack(spacing: 4) {
            Text(title).font(Appearance.note)
            PixelIntegerField(title, value: value, range: range, detail: detail)
        }
    }
}
