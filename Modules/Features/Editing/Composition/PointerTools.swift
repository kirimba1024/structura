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
                    if session != nil {
                        ResourcePicker(identifier: $editing[dynamicMember: \.materialModel.blockIdentifier],materials: editing.exportMaterials,kind: "block",catalogFirst: showsToolButtons)
                    } else {
                        ResourcePicker(identifier: $editing[dynamicMember: \.materialModel.blockIdentifier],materials: editing.exportMaterials,kind: "block")
                    }
                    HStack(spacing: 4) {
                        IconActionButton("plus",title: "Place blocks",detail: "Add blocks against the pointed face. Empty structures start on the build plane. Each completed stroke is one Undo.",selected: editing.brushModel.placeBlocks) { editing.brushModel.placeBlocks = true }
                        IconActionButton("arrow.triangle.2.circlepath",title: "Replace pointed blocks",detail: "Paint existing blocks under the pointer. Each completed stroke is one Undo.",selected: !editing.brushModel.placeBlocks) { editing.brushModel.placeBlocks = false }
                        PanelHelp("Place adds blocks against the face under the pointer. Replace paints the pointed blocks. In an empty structure, both start on the build plane. One completed stroke is one Undo.")
                    }.disabled(editing.brushModel.strokeActive)
                    if let bounds = editing.editingBounds {
                        Stepper("Build plane Y: \(editing.buildPlaneY ?? bounds.lower.y)",value: Binding(get: { editing.buildPlaneY ?? bounds.lower.y },set: { editing.brushModel.planeY = $0 }),in: editing.height.minimum...editing.height.maximum-1)
                            .disabled(editing.brushModel.strokeActive).hoverHint("A one-block grid supports placement in empty space. It is an editor guide and is not saved as blocks.")
                    }
                }
                Stepper("Brush size: \(editing.brushModel.brushSize)",value: $editing[dynamicMember: \.brushModel.brushSize],in: 1...17)
                    .hoverHint("1 affects one block. Each step adds one layer around the center.").disabled(editing.brushModel.strokeActive)
            }
            if settingsTool != .select { VStack(alignment: .leading,spacing: 8) {
                if settingsTool != .select {
                    if settingsTool == .paint {
                        PixelPicker(title: "Operation",selection: $editing[dynamicMember: \.brushModel.brushOperation],values: BrushOperation.allCases).disabled(editing.brushModel.strokeActive)
                    }
                    if settingsTool == .erase {
                        HStack {
                            Toggle("Blocks",isOn: $editing[dynamicMember: \.brushModel.eraseBlocks])
                            Toggle("Creatures",isOn: $editing[dynamicMember: \.brushModel.eraseCreatures])
                            Toggle("Dropped items",isOn: $editing[dynamicMember: \.brushModel.eraseItems])
                        }.toggleStyle(PixelToggleStyle()).disabled(editing.brushModel.strokeActive)
                    }
                    if editing.usesTerrainBrush {
                        terrainSettings
                    } else {
                        PixelPicker(title: "Shape",selection: $editing[dynamicMember: \.brushModel.brushShape],values: BrushShape.allCases).disabled(editing.brushModel.strokeActive)
                        if editing.brushModel.brushShape == .cylinder || editing.brushModel.brushShape == .disk || editing.brushModel.brushShape == .square {
                            PixelPicker(title: "Axis",selection: $editing[dynamicMember: \.brushModel.brushAxis],values: BlockAxis.allCases).disabled(editing.brushModel.strokeActive)
                            if editing.brushModel.brushShape == .cylinder { Stepper("Height: \(editing.brushModel.brushHeight)",value: $editing[dynamicMember: \.brushModel.brushHeight],in: 1...33).disabled(editing.brushModel.strokeActive) }
                        }
                    }
                }
            }.disabled(editing.busy || editing.preview != nil) }
            if includesWholeStructure,settingsTool == .select,editing.selection == nil && editing.structure != nil {
                IconActionButton("square.dashed",title: "Select whole structure",detail: "Select all structure contents without changing blocks or entities.",enabled: !editing.busy) { editing.selectDocument() }
            }
        }
    }

    var terrainSettings: some View {
        VStack(alignment: .leading,spacing: 8) {
            PixelPicker(title: "Footprint",selection: $editing[dynamicMember: \.brushModel.terrainShape],values: [.disk,.square]).disabled(editing.brushModel.strokeActive)
                .hoverHint("Terrain footprint\nChoose the columns affected by the brush. Smooth uses the middle height of the surrounding 3 × 3 ground columns, limited by Max change.")
            if editing.brushModel.brushOperation == .level {
                Stepper("Target Y: \(editing.brushModel.terrainTargetY)",value: $editing[dynamicMember: \.brushModel.terrainTargetY],in: editing.height.minimum...editing.height.maximum-1).disabled(editing.brushModel.strokeActive)
                PixelPicker(title: "Level",selection: $editing[dynamicMember: \.brushModel.terrainLevelMode],values: TerrainLevelMode.allCases).disabled(editing.brushModel.strokeActive)
            } else {
                Stepper("\(editing.brushModel.brushOperation == .smooth ? "Max change" : "Amount"): \(editing.brushModel.terrainAmount) \(editing.brushModel.terrainAmount == 1 ? "block" : "blocks")",value: $editing[dynamicMember: \.brushModel.terrainAmount],in: 1...16).disabled(editing.brushModel.strokeActive)
            }
            VStack(alignment: .leading,spacing: 4) {
                Toggle("Automatic subsoil",isOn: Binding(get: { editing.brushModel.terrainFill.isEmpty },set: { editing.brushModel.terrainFill = $0 ? "" : "minecraft:dirt" }))
                if !editing.brushModel.terrainFill.isEmpty {
                    ResourcePicker(identifier: $editing[dynamicMember: \.brushModel.terrainFill],materials: editing.exportMaterials,kind: "block")
                }
            }.disabled(editing.brushModel.strokeActive)
            Toggle("Move with terrain",isOn: $editing[dynamicMember: \.brushModel.moveWithTerrain]).disabled(editing.brushModel.strokeActive)
                .hoverHint("Move with terrain\nMove supported blocks and creatures together. Connected objects move whole; blocked moves are skipped. When off, plants, creatures, water, caves and block data skip the column.")
        }
    }

    private var settingsTool: PointerTool { session?.selectedPointerTool ?? editing.brushModel.pointerTool }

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
            }.buttonStyle(PixelButtonStyle(expands: true)).disabled(session.map { !$0.canChangeEditorMode } ?? (editing.busy || editing.preview != nil))
    }

}
