import Editing
import PixelUI
import SwiftUI
import Voxel

struct StructureGenerationPanel: View {
    @Bindable var editing: EditingSession

    var body: some View {
        @Bindable var generation = editing.generationModel
        Section("Ground and dome") {
            VStack(alignment: .leading, spacing: 8) {
                PixelActionGroup {
                    IconActionButton(
                        "mountain.2", title: "Generate ground",
                        detail:
                            "Preview a connected hanging island under this structure, following its local ground heights. Existing structure data stays protected."
                    ) { editing.generateStructure(.ground) }
                    IconActionButton(
                        "oval.tophalf.filled", title: "Generate dome",
                        detail:
                            "Preview a compact glass shell around the protected structure, with a sealed soil base. Red marks show proposed terrain and water removal."
                    ) { editing.generateStructure(.dome) }
                    IconActionButton(
                        "dice", title: "New variation",
                        detail: "Change the seed and preview another shape. Apply accepts one result; Cancel discards it."
                    ) { editing.newGenerationVariation() }.disabled(!editing.hasGenerationPreview)
                }
                HStack(spacing: 4) {
                    Text("Seed").font(Appearance.note)
                    PixelIntegerField(
                        "Generation seed", value: $generation.seed, range: Int.min...Int.max,
                        detail: "Repeat this seed with the same structure and profile to reproduce a variant.")
                }
                HStack(spacing: 4) {
                    parameter("Depth", value: $generation.profile.depth, range: 4...96, detail: "Maximum tail depth below the lowest ground sample, in blocks.")
                    parameter("Rim", value: $generation.profile.rim, range: 0...12, detail: "Extra ground around the structure and dome seam.")
                }
                HStack(spacing: 4) {
                    parameter("Bulge", value: $generation.profile.bulge, range: 0...12, detail: "Rounded expansion below the island's upper rim.")
                    parameter(
                        "Soil", value: $generation.profile.soil, range: 1...8,
                        detail: "Upper soil depth measured from the island surface. The lower slopes and tail stay rocky.")
                }
                HStack(spacing: 4) {
                    parameter(
                        "Clearance", value: $generation.profile.clearance, range: 1...12,
                        detail: "Minimum space between the protected volume and glass, in blocks.")
                    parameter("Glass", value: $generation.profile.glassThickness, range: 1...2, detail: "Thickness of each glass shell, in blocks.")
                }
                HStack(spacing: 4) {
                    parameter("Layers", value: $generation.profile.glassLayers, range: 1...2, detail: "One shell or two separate glass shells.")
                    if editing.generationModel.profile.glassLayers == 2 {
                        parameter("Gap", value: $generation.profile.glassGap, range: 1...4, detail: "Air gap between the two glass shells.")
                    }
                }
                if editing.hasGenerationPreview {
                    Text(editing.generationModel.summary).font(Appearance.note).foregroundStyle(Appearance.secondaryInk).fixedSize(
                        horizontal: false, vertical: true)
                }
            }
        }
        .disabled(
            editing.busy || editing.fileBusy || editing.selectedEntity != nil || editing.virtualStructure != nil
                || editing.preview != nil && !editing.hasGenerationPreview
        )
        .onChange(of: editing.generationModel.profile) { _, _ in editing.refreshGeneration() }
        .onChange(of: editing.generationModel.seed) { _, _ in editing.refreshGeneration() }
    }

    private func parameter(_ title: String, value: Binding<Int>, range: ClosedRange<Int>, detail: String) -> some View {
        HStack(spacing: 4) {
            Text(title).font(Appearance.note)
            PixelIntegerField(title, value: value, range: range, detail: detail)
        }
    }
}
