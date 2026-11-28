import DataUI
import Editing
import Meshing
import PixelUI
import SwiftUI
import Voxel

struct TerrainBrushPanel: View {
    @Bindable var editing: EditingSession

    var body: some View {
        VStack(alignment: .leading, spacing: Appearance.grid * 2) {
            PixelSegmentedPicker(
                title: "Terrain operation", selection: $editing[dynamicMember: \.brushModel.terrainOperation],
                values: [.raise, .lower, .level, .smooth], label: { $0.rawValue })
            HStack(spacing: Appearance.grid * 2) {
                Text("Footprint").font(Appearance.note).frame(width: 104, alignment: .leading)
                PixelPicker(
                    title: "Brush footprint", selection: $editing[dynamicMember: \.brushModel.terrainShape],
                    values: [BrushShape.disk, .square], label: { $0 == .disk ? "Round" : "Square" })
            }
            VStack(alignment: .leading, spacing: Appearance.grid * 2) {
                number(
                    "Brush size", value: $editing[dynamicMember: \.brushModel.brushWidth], range: BrushSettings.widthRange,
                    detail:
                        "Width in blocks: 1…33. Each arrow changes it by one; even sizes are kept exactly. Height change is separate."
                )
                if editing.brushModel.terrainOperation == .level {
                    number(
                        "Target height", value: $editing[dynamicMember: \.brushModel.terrainTargetY],
                        range: editing.height.minimum...editing.height.maximum - 1, axis: 1,
                        detail: "World Y of the ground surface after Level. Brush size controls the horizontal area.")
                } else {
                    number(
                        "Height change", value: $editing[dynamicMember: \.brushModel.terrainAmount], range: 1...16,
                        detail:
                            "Vertical change in blocks per completed stroke. Smooth uses this as its maximum change. Brush size controls the horizontal area."
                    )
                }
            }
            VStack(alignment: .leading, spacing: Appearance.grid) {
                Toggle(
                    "Automatic subsoil",
                    isOn: Binding(
                        get: { editing.brushModel.terrainFill.isEmpty }, set: { editing.brushModel.terrainFill = $0 ? "" : "minecraft:dirt" })
                )
                .toggleStyle(PixelToggleStyle())
                .hoverHint("Automatic subsoil\nChoose fill material from the terrain. Turn off to specify a block.")
                Toggle("Move with terrain", isOn: $editing[dynamicMember: \.brushModel.moveWithTerrain])
                    .toggleStyle(PixelToggleStyle())
                    .hoverHint(
                        "Move with terrain\nMove supported blocks and creatures together. Connected objects move whole; blocked moves are skipped. When off, occupied columns are skipped."
                    )
                if editing.brushModel.terrainOperation == .level {
                    PixelSegmentedPicker(
                        title: "Level behavior", selection: $editing[dynamicMember: \.brushModel.terrainLevelMode],
                        values: [TerrainLevelMode.both, .cut, .fill], label: { $0.rawValue })
                }
                if !editing.brushModel.terrainFill.isEmpty {
                    ResourcePicker(identifier: $editing[dynamicMember: \.brushModel.terrainFill], materials: editing.exportMaterials, kind: "block")
                }
            }
        }.disabled(reason: unavailable)
    }

    private var unavailable: String? {
        if editing.busy || editing.fileBusy { return "Wait for the current operation to finish" }
        if editing.brushModel.strokeActive { return "Finish or cancel the brush stroke first" }
        return editing.preview != nil ? "Apply or cancel the current preview first" : nil
    }

    private func number(_ title: String, value: Binding<Int>, range: ClosedRange<Int>, axis: Int? = nil, detail: String) -> some View {
        HStack(spacing: Appearance.grid * 2) {
            Text(title).font(Appearance.note).frame(width: 104, alignment: .leading)
            PixelIntegerStepper(title, value: value, range: range, axis: axis, detail: detail)
            Text("blocks").font(Appearance.note)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
