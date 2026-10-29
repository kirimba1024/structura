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
    var session: DocumentSession? = nil

    var body: some View {
        VStack(alignment: .leading,spacing: 4) {
            if settingsTool != .select {
                if settingsTool == .paint,!editing.usesTerrainBrush {
                    HStack(alignment: .top,spacing: 4) {
                        ResourcePicker(identifier: $editing[dynamicMember: \.materialModel.blockIdentifier],materials: editing.exportMaterials,kind: "block")
                        if let bounds = editing.editingBounds {
                            PixelIntegerField("Build plane Y",value: Binding(get: { editing.buildPlaneY ?? bounds.lower.y },set: { editing.brushModel.planeY = $0 }),range: editing.height.minimum...editing.height.maximum-1,detail: "Placement height in empty space. This guide is not saved as blocks.").frame(width: 56)
                                .disabled(reason: editing.brushModel.strokeActive ? "Finish or cancel the brush stroke first" : nil)
                        }
                    }
                }
                if settingsTool == .erase {
                    HStack(spacing: 4) {
                        PixelIntegerField("Brush size",value: $editing[dynamicMember: \.brushModel.brushSize],range: 1...17,detail: "1 affects one block. Each step adds one layer around the center.").frame(width: 64)
                        PixelIconToggle("cube",title: "Erase blocks",detail: "Remove blocks touched by the eraser.",isOn: $editing[dynamicMember: \.brushModel.eraseBlocks])
                        PixelIconToggle("pawprint",title: "Erase creatures",detail: "Remove creatures touched by the eraser. Players are kept.",isOn: $editing[dynamicMember: \.brushModel.eraseCreatures])
                        PixelIconToggle("shippingbox",title: "Erase dropped items",detail: "Remove dropped item stacks touched by the eraser.",isOn: $editing[dynamicMember: \.brushModel.eraseItems])
                    }.disabled(reason: editing.brushModel.strokeActive ? "Finish or cancel the brush stroke first" : nil)
                }
                VStack(alignment: .leading,spacing: 4) {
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
        }
    }

    var terrainSettings: some View {
        TerrainBrushPanel(editing: editing)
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
                        selected: selected(tool)) {
                        if let session { session.choosePointerTool(tool) }
                        else { editing.choosePointerTool(tool) }
                    }.accessibilityLabel(tool.rawValue).accessibilityAddTraits(selected(tool) ? .isSelected : [])
                }
                IconActionButton("mountain.2",title: "Terrain",detail: "Raise, lower, level or smooth the ground. Each completed stroke can be undone.",selected: session.map { $0.editorMode == .terrain } ?? editing.usesTerrainBrush) {
                    if let session { session.choosePointerTool(.paint,terrain: true) }
                    else { editing.choosePointerTool(.paint,terrain: true) }
                }.accessibilityLabel("Terrain").accessibilityAddTraits((session.map { $0.editorMode == .terrain } ?? editing.usesTerrainBrush) ? .isSelected : [])
                if let session {
                    IconActionButton("paintbrush.pointed",title: "Fill",detail: "Fill or replace blocks in a selected area. Preview the change before applying it.",selected: session.editorMode == .fill) { session.openFill() }
                        .accessibilityLabel("Fill").accessibilityAddTraits(session.editorMode == .fill ? .isSelected : [])
                    IconActionButton("magnifyingglass",title: "Search",detail: "Find supported objects in the active document by name, ID or UUID, then go to a result.",selected: session.editorMode == .search,disabledReason: WorkspaceCommand.findObjects.disabledReason(in: session)) { session.openSearch() }
                        .accessibilityLabel("Search").accessibilityAddTraits(session.editorMode == .search ? .isSelected : [])
                    IconActionButton("cube.transparent",title: "Isolate",detail: "Edit an independent local structure. Other main modes return to the source document.",selected: session.editorMode == .isolate,disabledReason: session.isolateSelectionUnavailable) { session.isolateSelection() }
                        .accessibilityLabel("Isolate").accessibilityAddTraits(session.editorMode == .isolate ? .isSelected : [])
                    IconActionButton("puzzlepiece.extension",title: "Jigsaw",detail: "Build a structure pack from parts, connectors and pools.",selected: session.editorMode == .jigsaw) { session.showJigsaw() }
                        .accessibilityLabel("Jigsaw").accessibilityAddTraits(session.editorMode == .jigsaw ? .isSelected : [])
                    IconActionButton("book",title: "Wiki",detail: "Read useful Minecraft reference articles here. Opening the website is a separate action.",selected: session.editorMode == .wiki) { session.openWiki() }
                        .accessibilityLabel("Wiki").accessibilityAddTraits(session.editorMode == .wiki ? .isSelected : [])
                }
            }.buttonStyle(PixelButtonStyle(expands: true)).disabled(reason: toolUnavailable).frame(maxWidth: .infinity,alignment: .leading)
    }

    private func selected(_ tool: PointerTool) -> Bool {
        if let session {
            switch tool {
            case .select: return session.editorMode == .select
            case .paint: return session.editorMode == .paint
            case .erase: return session.editorMode == .erase
            }
        }
        return editing.brushModel.pointerTool == tool && !editing.isStamping && (tool != .paint || !editing.usesTerrainBrush)
    }

}
