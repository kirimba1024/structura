import DataUI
import Document
import Editing
import Meshing
import PixelUI
import SwiftUI
import Voxel
import WorldModel

struct PointerTools: View {
    @Bindable var editing: EditingSession
    let session: DocumentSession

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if settingsTool != .select {
                if settingsTool == .paint {
                    HStack(alignment: .top, spacing: 4) {
                        ResourcePicker(
                            identifier: Binding(
                                get: { editing.materialModel.blockIdentifier },
                                set: { session.choosePalette($0, kind: .block) }),
                            materials: editing.exportMaterials, kind: "block")
                        if let bounds = editing.editingBounds {
                            PixelIntegerField(
                                "Build plane Y", value: Binding(get: { editing.buildPlaneY ?? bounds.lower.y }, set: { editing.brushModel.planeY = $0 }),
                                range: editing.height.minimum...editing.height.maximum - 1,
                                detail: "Placement height in empty space. This guide is not saved as blocks."
                            ).frame(width: 56)
                                .disabled(reason: editing.brushModel.strokeActive ? "Finish or cancel the brush stroke first" : nil)
                        }
                    }
                    if !editing.materialModel.filterExpression.isEmpty {
                        HStack(spacing: 4) {
                            Text(editing.materialModel.filterExpression).font(Appearance.note).lineLimit(1)
                                .hoverHint("Paint condition\n" + editing.materialModel.filterExpression)
                            IconActionButton(
                                "xmark", title: "Clear Paint condition", detail: "Paint without restricting the destination blocks.",
                                disabledReason: settingsUnavailable
                            ) { editing.materialModel.filterExpression = "" }
                        }
                    }
                }
                if settingsTool == .erase {
                    VStack(alignment: .leading, spacing: Appearance.grid * 2) {
                        HStack(spacing: Appearance.grid * 2) {
                            Text("Brush size").font(Appearance.note)
                            PixelIntegerField(
                                "Brush size", value: $editing[dynamicMember: \.brushModel.brushWidth], range: BrushSettings.widthRange,
                                detail: "Width in blocks: 1…33. Even sizes are kept exactly. Brush height is separate."
                            ).frame(width: 64)
                            Text("blocks").font(Appearance.note)
                        }
                        HStack(spacing: Appearance.grid * 2) {
                            Toggle("Blocks", isOn: $editing[dynamicMember: \.brushModel.eraseBlocks])
                                .accessibilityLabel("Erase blocks")
                                .hoverHint("Erase blocks\nRemove blocks touched by the eraser.")
                            Toggle("Entities", isOn: $editing[dynamicMember: \.brushModel.eraseCreatures])
                                .accessibilityLabel("Erase entities")
                                .hoverHint(
                                    "Erase entities\nRemove creatures, vehicles, decorations and other entities touched by the eraser. Dropped items have a separate switch; players are kept."
                                )
                            Toggle("Dropped items", isOn: $editing[dynamicMember: \.brushModel.eraseItems])
                                .accessibilityLabel("Erase dropped items")
                                .hoverHint("Erase dropped items\nRemove dropped item stacks touched by the eraser.")
                        }.toggleStyle(PixelToggleStyle())
                    }.disabled(reason: settingsUnavailable)
                }
                VStack(alignment: .leading, spacing: 4) {
                    if editing.usesTerrainBrush {
                        terrainSettings
                    } else {
                        brushGeometry
                    }
                }.disabled(reason: settingsUnavailable)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    var terrainSettings: some View {
        TerrainBrushPanel(editing: editing)
    }

    var brushGeometry: some View {
        VStack(alignment: .leading, spacing: Appearance.grid) {
            HStack(spacing: Appearance.grid * 2) {
                Text("Shape").font(Appearance.note)
                PixelPicker(title: "Brush shape", selection: $editing[dynamicMember: \.brushModel.brushShape], values: BrushShape.allCases)
                if [.cylinder, .disk, .square].contains(editing.brushModel.brushShape) {
                    Text("Axis").font(Appearance.note)
                    PixelPicker(title: "Brush axis", selection: $editing[dynamicMember: \.brushModel.brushAxis], values: BlockAxis.allCases)
                }
            }.frame(height: Appearance.controlHeight)
            if editing.brushModel.brushShape == .cylinder {
                HStack(spacing: Appearance.grid * 2) {
                    Text("Height").font(Appearance.note)
                    PixelIntegerField(
                        "Brush height", value: $editing[dynamicMember: \.brushModel.brushHeight], range: 1...33,
                        detail: "Cylinder height in blocks along the selected axis."
                    ).frame(width: 56)
                    Text("blocks").font(Appearance.note)
                }.frame(height: Appearance.controlHeight)
            }
        }.disabled(reason: settingsUnavailable)
    }

    private var settingsTool: PointerTool { session.selectedPointerTool ?? editing.brushModel.pointerTool }

    private var settingsUnavailable: String? {
        if editing.busy { return "Wait for the current edit to finish" }
        if editing.preview != nil { return "Apply or cancel the current preview first" }
        return editing.brushModel.strokeActive ? "Finish or cancel the brush stroke first" : nil
    }

    var buttons: some View {
        WorkspaceInlineToolModes {
            PixelActionGroup {
                ForEach(PointerTool.allCases.map(WorkspaceToolCommand.pointer) + [.search, .wiki], id: \.self) { command in
                    command.button(in: session, acceptsAction: { true })
                }
            }.buttonStyle(PixelButtonStyle(expands: true)).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

}
