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
            HStack(spacing: Appearance.grid * 2) {
                HStack(spacing: Appearance.grid) {
                    operation("arrow.up", .raise, detail: "Add layers of terrain under the brush. Height change sets the number of blocks added per stroke.")
                    operation(
                        "arrow.down", .lower, detail: "Remove layers of terrain under the brush. Height change sets the number of blocks removed per stroke.")
                    operation("equal", .level, detail: "Bring terrain under the brush to Target height. Choose whether to cut, fill, or do both.")
                    operation("water.waves", .smooth, detail: "Soften height differences using nearby ground. Height change limits the change per stroke.")
                }
                PixelChoiceToggle(
                    selection: $editing[dynamicMember: \.brushModel.terrainShape], values: (BrushShape.disk, .square),
                    symbol: { $0 == .disk ? "circle" : "square" }, title: { $0.rawValue },
                    detail: {
                        $0 == .disk
                            ? "A round footprint on the ground. Brush radius controls its horizontal reach."
                            : "A square footprint on the ground. Brush radius controls its horizontal reach."
                    })
            }
            HStack(spacing: Appearance.grid * 2) {
                number(
                    "arrow.left.and.right", title: "Brush radius", value: $editing[dynamicMember: \.brushModel.brushRadius], range: 0...16,
                    detail:
                        "Horizontal reach in blocks from the pointed column. 0 affects one column; 2 reaches two blocks in each direction. This does not set the height change."
                )
                if editing.brushModel.brushOperation == .level {
                    number(
                        "arrow.up.to.line", title: "Target height", value: $editing[dynamicMember: \.brushModel.terrainTargetY],
                        range: editing.height.minimum...editing.height.maximum - 1,
                        detail: "World Y of the ground surface after Level. Brush radius controls the horizontal area.")
                } else {
                    number(
                        "arrow.up.and.down", title: "Height change", value: $editing[dynamicMember: \.brushModel.terrainAmount], range: 1...16,
                        detail:
                            "Vertical change in blocks per completed stroke. Smooth uses this as its maximum change. Brush radius controls the horizontal area."
                    )
                }
            }
            if editing.brushModel.brushOperation == .level {
                HStack(spacing: Appearance.grid) {
                    level("arrow.up.and.down", .both, detail: "Raise low ground and lower high ground to the target height.")
                    level("arrow.down.to.line", .cut, detail: "Lower ground above the target height. Lower ground stays unchanged.")
                    level("arrow.up.to.line", .fill, detail: "Raise ground below the target height. Higher ground stays unchanged.")
                }
            }
            HStack(spacing: Appearance.grid) {
                PixelIconToggle(
                    "sparkles", title: "Automatic subsoil", detail: "Choose fill material from the terrain. Turn off to specify a block.",
                    isOn: Binding(get: { editing.brushModel.terrainFill.isEmpty }, set: { editing.brushModel.terrainFill = $0 ? "" : "minecraft:dirt" }))
                PixelIconToggle(
                    "move.3d", title: "Move with terrain",
                    detail:
                        "Move supported blocks and creatures together. Connected objects move whole; blocked moves are skipped. When off, occupied columns are skipped.",
                    isOn: $editing[dynamicMember: \.brushModel.moveWithTerrain])
                if !editing.brushModel.terrainFill.isEmpty {
                    ResourcePicker(identifier: $editing[dynamicMember: \.brushModel.terrainFill], materials: editing.exportMaterials, kind: "block")
                }
            }
        }.disabled(editing.busy || editing.fileBusy || editing.preview != nil || editing.brushModel.strokeActive)
    }

    private func number(_ symbol: String, title: String, value: Binding<Int>, range: ClosedRange<Int>, detail: String) -> some View {
        HStack(spacing: Appearance.grid) {
            ActionIcon(symbol).font(.system(size: 14, weight: .medium)).frame(width: Appearance.controlHeight, height: Appearance.controlHeight).background(
                Appearance.paper
            )
            .accessibilityHidden(true).hoverHint(title + "\n" + detail)
            PixelIntegerStepper(title, value: value, range: range, detail: detail)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func operation(_ symbol: String, _ operation: BrushOperation, detail: String) -> some View {
        IconActionButton(symbol, title: operation.rawValue, detail: detail, selected: editing.brushModel.brushOperation == operation) {
            editing.brushModel.brushOperation = operation
        }
    }

    private func level(_ symbol: String, _ mode: TerrainLevelMode, detail: String) -> some View {
        IconActionButton(symbol, title: mode.rawValue, detail: detail, selected: editing.brushModel.terrainLevelMode == mode) {
            editing.brushModel.terrainLevelMode = mode
        }
    }
}
