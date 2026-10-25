import Editing
import DataUI
import PixelUI
import Voxel
import Meshing
import WorldModel
import Document
import SwiftUI

struct PointerTools: View {
    @Bindable var editing: EditingSession
    @Bindable var placing: PlacementSession
    var includesWholeStructure: Bool
    var session: DocumentSession?
    var includesApplyMode: Bool
    var showsToolButtons: Bool

    init(editing: EditingSession,includesWholeStructure: Bool = true,session: DocumentSession? = nil,includesApplyMode: Bool = true,showsToolButtons: Bool = true) { self.editing = editing; placing = editing.placement; self.includesWholeStructure = includesWholeStructure; self.session = session; self.includesApplyMode = includesApplyMode; self.showsToolButtons = showsToolButtons }

    var body: some View {
        VStack(alignment: .leading,spacing: 4) {
            if showsToolButtons { buttons }
            if includesApplyMode { ApplyModeToggle(editing: editing,session: session) }
            if settingsTool != .select {
                if settingsTool == .paint,!editing.usesTerrainBrush {
                    ResourcePicker(identifier: $editing[dynamicMember: \.materialModel.blockIdentifier],materials: editing.exportMaterials,kind: "block",catalogFirst: session != nil && showsToolButtons)
                }
                HStack(spacing: 4) {
                    if settingsTool == .paint,!editing.usesTerrainBrush {
                        IconActionButton("plus",title: "Place blocks",detail: "Add blocks against the pointed face. Empty structures start on the build plane. Each completed stroke is one Undo.",selected: editing.brushModel.placeBlocks) { editing.brushModel.placeBlocks = true }
                        IconActionButton("arrow.triangle.2.circlepath",title: "Replace pointed blocks",detail: "Paint existing blocks under the pointer. Each completed stroke is one Undo.",selected: !editing.brushModel.placeBlocks) { editing.brushModel.placeBlocks = false }
                        if let bounds = editing.editingBounds {
                            PixelIntegerField("Build plane Y",value: Binding(get: { editing.buildPlaneY ?? bounds.lower.y },set: { editing.brushModel.planeY = $0 }),range: editing.height.minimum...editing.height.maximum-1,detail: "Placement height in empty space. This guide is not saved as blocks.").frame(width: 64)
                        }
                    }
                    PixelIntegerField("Brush size",value: $editing[dynamicMember: \.brushModel.brushSize],range: 1...17,detail: "1 affects one block. Each step adds one layer around the center.").frame(width: 64)
                    if settingsTool == .erase {
                        PixelIconToggle("cube",title: "Erase blocks",detail: "Remove blocks touched by the eraser.",isOn: $editing[dynamicMember: \.brushModel.eraseBlocks])
                        PixelIconToggle("pawprint",title: "Erase creatures",detail: "Remove creatures touched by the eraser. Players are kept.",isOn: $editing[dynamicMember: \.brushModel.eraseCreatures])
                        PixelIconToggle("shippingbox",title: "Erase dropped items",detail: "Remove dropped item stacks touched by the eraser.",isOn: $editing[dynamicMember: \.brushModel.eraseItems])
                    }
                }.disabled(reason: editing.brushModel.strokeActive ? "Finish or cancel the brush stroke first" : nil)
                VStack(alignment: .leading,spacing: 4) {
                    if settingsTool == .paint {
                        PixelPicker(title: "Operation",selection: $editing[dynamicMember: \.brushModel.brushOperation],values: BrushOperation.allCases)
                    }
                    if editing.usesTerrainBrush { terrainSettings }
                    else {
                        HStack(spacing: 4) {
                            PixelPicker(title: "Brush shape",selection: $editing[dynamicMember: \.brushModel.brushShape],values: BrushShape.allCases)
                            if editing.brushModel.brushShape == .cylinder || editing.brushModel.brushShape == .disk || editing.brushModel.brushShape == .square {
                                PixelPicker(title: "Brush axis",selection: $editing[dynamicMember: \.brushModel.brushAxis],values: BlockAxis.allCases).frame(width: 56)
                                if editing.brushModel.brushShape == .cylinder {
                                    PixelIntegerField("Brush height",value: $editing[dynamicMember: \.brushModel.brushHeight],range: 1...33,detail: "Cylinder height in blocks along the selected axis.").frame(width: 56)
                                }
                            }
                        }
                    }
                }.disabled(reason: settingsUnavailable)
            }
            if includesWholeStructure,settingsTool == .select,editing.selection == nil && editing.structure != nil {
                IconActionButton("square.dashed",title: "Select whole structure",detail: "Select all structure contents without changing blocks or entities.",disabledReason: editing.busy ? "Wait for the current edit to finish" : nil) { editing.selectDocument() }
            }
        }
    }

    var terrainSettings: some View {
        VStack(alignment: .leading,spacing: 4) {
            HStack(spacing: 4) {
                PixelPicker(title: "Terrain footprint",selection: $editing[dynamicMember: \.brushModel.terrainShape],values: [.disk,.square])
                if editing.brushModel.brushOperation == .level {
                    PixelIntegerField("Target height",value: $editing[dynamicMember: \.brushModel.terrainTargetY],range: editing.height.minimum...editing.height.maximum-1,detail: "Height to reach with the Level brush.").frame(width: 64)
                    PixelPicker(title: "Level mode",selection: $editing[dynamicMember: \.brushModel.terrainLevelMode],values: TerrainLevelMode.allCases)
                } else {
                    PixelIntegerField(editing.brushModel.brushOperation == .smooth ? "Maximum height change" : "Height change",value: $editing[dynamicMember: \.brushModel.terrainAmount],range: 1...16,detail: "Maximum change in blocks for one stroke. Smooth approaches the middle height of the surrounding 3 × 3 columns.").frame(width: 64)
                }
            }
            HStack(spacing: 4) {
                PixelIconToggle("sparkles",title: "Automatic subsoil",detail: "Choose fill material from the terrain. Turn off to specify a block.",isOn: Binding(get: { editing.brushModel.terrainFill.isEmpty },set: { editing.brushModel.terrainFill = $0 ? "" : "minecraft:dirt" }))
                PixelIconToggle("move.3d",title: "Move with terrain",detail: "Move supported blocks and creatures together. Connected objects move whole; blocked moves are skipped. When off, occupied columns are skipped.",isOn: $editing[dynamicMember: \.brushModel.moveWithTerrain])
                if !editing.brushModel.terrainFill.isEmpty {
                    ResourcePicker(identifier: $editing[dynamicMember: \.brushModel.terrainFill],materials: editing.exportMaterials,kind: "block")
                }
            }
        }
    }

    private var settingsTool: PointerTool { session?.selectedPointerTool ?? editing.brushModel.pointerTool }

    private var settingsUnavailable: String? {
        if editing.busy { return "Wait for the current edit to finish" }
        if editing.preview != nil { return "Apply or cancel the current preview first" }
        return editing.brushModel.strokeActive ? "Finish or cancel the brush stroke first" : nil
    }

    private var toolUnavailable: String? {
        if let session { return WorkspaceCommand.findObjects.disabledReason(in: session) }
        if editing.busy { return "Wait for the current edit to finish" }
        return editing.preview != nil ? "Apply or cancel the current preview first" : nil
    }

    var buttons: some View {
        HStack(spacing: 4) {
                ForEach(PointerTool.allCases,id: \.self) { tool in
                    IconActionButton(tool == .select ? "cursorarrow" : tool == .paint ? "paintbrush" : "eraser",title: tool.rawValue,
                        detail: tool == .select ? "Choose blocks, regions or entities to inspect and edit. Shift-click extends a block selection." : tool == .paint ? "Choose a resource, then click or drag in the scene to place or replace it. Each completed gesture can be undone. Switching tools cancels the unfinished edit." : "Remove blocks, creatures or dropped items with a brush. Players are kept; Undo restores the stroke.",
                        selected: session.map { $0.selectedPointerTool == tool } ?? (editing.brushModel.pointerTool == tool && !editing.isStamping)) {
                        if let session { session.choosePointerTool(tool) }
                        else { editing.choosePointerTool(tool) }
                    }.accessibilityLabel(tool.rawValue).accessibilityAddTraits(session?.selectedPointerTool == tool ? .isSelected : [])
                }
                if let session {
                    IconActionButton("magnifyingglass",title: "Search",detail: "Find supported objects in the active document by name, ID or UUID, then go to a result.",selected: session.editorMode == .search,disabledReason: WorkspaceCommand.findObjects.disabledReason(in: session)) { session.openSearch() }
                        .accessibilityLabel("Search").accessibilityAddTraits(session.editorMode == .search ? .isSelected : [])
                }
            }.buttonStyle(PixelButtonStyle(expands: true)).disabled(reason: toolUnavailable)
    }

}
