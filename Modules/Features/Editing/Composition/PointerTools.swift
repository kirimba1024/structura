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
    var session: DocumentSession? = nil
    var columns: Int? = nil
    var activated: (() -> Void)? = nil
    var includesNavigation = true

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if settingsTool != .select {
                if settingsTool == .paint, !editing.usesTerrainBrush {
                    HStack(alignment: .top, spacing: 4) {
                        ResourcePicker(
                            identifier: Binding(
                                get: { editing.materialModel.blockIdentifier },
                                set: { if let session { session.choosePalette($0, kind: .block) } else { editing.chooseMaterial($0) } }),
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
                                "Brush size", value: $editing[dynamicMember: \.brushModel.brushWidth], range: 1...33,
                                detail: "Width in blocks: 1, 3, 5…33. 1 affects one block; even widths round up to keep the brush centered."
                            ).frame(width: 64)
                            Text("blocks").font(Appearance.note)
                        }
                        HStack(spacing: Appearance.grid * 2) {
                            Toggle("Blocks", isOn: $editing[dynamicMember: \.brushModel.eraseBlocks])
                                .accessibilityLabel("Erase blocks")
                                .hoverHint("Erase blocks\nRemove blocks touched by the eraser.")
                            Toggle("Creatures", isOn: $editing[dynamicMember: \.brushModel.eraseCreatures])
                                .accessibilityLabel("Erase creatures")
                                .hoverHint("Erase creatures\nRemove creatures touched by the eraser. Players are kept.")
                            Toggle("Dropped items", isOn: $editing[dynamicMember: \.brushModel.eraseItems])
                                .accessibilityLabel("Erase dropped items")
                                .hoverHint("Erase dropped items\nRemove dropped item stacks touched by the eraser.")
                        }.toggleStyle(PixelToggleStyle())
                    }.disabled(reason: editing.brushModel.strokeActive ? "Finish or cancel the brush stroke first" : nil)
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

    private var sceneToolUnavailable: String? {
        if let session, session.commandContext == .jigsaw { return "Jigsaw is view only" }
        return toolUnavailable
    }

    @ViewBuilder var buttons: some View {
        WorkspaceInlineToolModes {
            PixelActionGroup(columns: columns) {
                ForEach(PointerTool.allCases, id: \.self) { tool in
                    IconActionButton(
                        tool == .select ? "cursorarrow" : tool == .paint ? "paintbrush" : "eraser", title: tool.rawValue,
                        detail: tool == .select
                            ? "Choose blocks, regions or entities. Right-click, press I or open the action list beside the target. Shift-click extends a block selection; triple-click frames the target."
                            : tool == .paint
                                ? "Choose a resource, then click or drag in the scene to place or replace it. Each completed gesture can be undone. Switching tools cancels the unfinished edit."
                                : "Remove blocks, creatures or dropped items with a brush. Players are kept; Undo restores the stroke.",
                        selected: selected(tool), disabledReason: sceneToolUnavailable
                    ) {
                        if let session { session.choosePointerTool(tool) } else { editing.choosePointerTool(tool) }
                        activated?()
                    }.accessibilityLabel(tool.rawValue).accessibilityAddTraits(selected(tool) ? .isSelected : [])
                        .workspaceToolFrame("anchor." + tool.rawValue)
                }
                IconActionButton(
                    "mountain.2", title: "Terrain", detail: "Raise, lower, level or smooth the ground. Each completed stroke can be undone.",
                    selected: session.map { !$0.isFlying && $0.selectedPointerTool == .paint && editing.usesTerrainBrush } ?? editing.usesTerrainBrush,
                    disabledReason: sceneToolUnavailable
                ) {
                    if let session { session.choosePointerTool(.paint, terrain: true) } else { editing.choosePointerTool(.paint, terrain: true) }
                    activated?()
                }.accessibilityLabel("Terrain").accessibilityAddTraits(
                    (session.map { !$0.isFlying && $0.editorMode == .terrain } ?? editing.usesTerrainBrush) ? .isSelected : []
                )
                .workspaceToolFrame("anchor.Terrain")
                if includesNavigation { navigationControls }
            }.buttonStyle(PixelButtonStyle(expands: true)).disabled(reason: toolUnavailable).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    var navigationButtons: some View {
        PixelActionGroup(columns: columns) { navigationControls }
            .buttonStyle(PixelButtonStyle(expands: true)).disabled(reason: toolUnavailable)
    }

    @ViewBuilder private var navigationControls: some View {
        if let session {
            IconActionButton(
                "magnifyingglass", title: "Search", detail: "Find supported objects in the active document by name, ID or UUID, then go to a result.",
                selected: !session.isFlying && session.editorMode == .search, disabledReason: WorkspaceCommand.findObjects.disabledReason(in: session)
            ) {
                session.openSearch()
                session.startSelecting()
                activated?()
            }
            .accessibilityLabel("Search").accessibilityAddTraits(!session.isFlying && session.editorMode == .search ? .isSelected : [])
            .workspaceToolFrame("anchor.Search")
            IconActionButton(
                "book", title: "Wiki", detail: "Read useful Minecraft reference articles here. Opening the website is a separate action.",
                selected: !session.isFlying && session.editorMode == .wiki
            ) {
                session.openWiki()
                session.startSelecting()
                activated?()
            }
            .accessibilityLabel("Wiki").accessibilityAddTraits(!session.isFlying && session.editorMode == .wiki ? .isSelected : [])
            .workspaceToolFrame("anchor.Wiki")
        }
    }

    private func selected(_ tool: PointerTool) -> Bool {
        if let session {
            if session.isFlying { return false }
            if session.isLocalWorkspace {
                return session.showsScene && session.selectedPointerTool == tool && (tool != .paint || !editing.usesTerrainBrush)
            }
            switch tool {
            case .select: return session.editorMode == .select
            case .paint: return session.editorMode == .paint
            case .erase: return session.editorMode == .erase
            }
        }
        return editing.brushModel.pointerTool == tool && (tool != .paint || !editing.usesTerrainBrush)
    }

}
