import DataUI
import Editing
import PixelUI
import SwiftUI
import Voxel

private struct StructureTaskForm<Operation: View, Parameters: View>: View {
    let editing: EditingSession
    let maximumHeight: CGFloat
    let actionTitle: String
    let detail: String
    var inputProblem: String? = nil
    let run: () -> Void
    @ViewBuilder let operation: () -> Operation
    @ViewBuilder let parameters: () -> Parameters

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Appearance.grid) {
                operation().frame(maxWidth: .infinity)
                TextActionButton(actionTitle, detail: detail, disabledReason: inputProblem, expands: true, action: run)
                    .fixedSize(horizontal: true, vertical: false).frame(minWidth: Appearance.controlHeight * 3)
            }.padding(Appearance.panelPadding)
            Rectangle().fill(Appearance.muted).frame(height: 1)
            ContentSizedScrollView(maximumHeight: max(28, maximumHeight - Appearance.controlHeight - Appearance.panelPadding * 2 - 1)) {
                VStack(alignment: .leading, spacing: Appearance.grid * 2) {
                    parameters()
                    PanelNote(inputProblem ?? detail)
                }.padding(Appearance.panelPadding)
            }
        }.disabled(reason: unavailable)
    }

    private var unavailable: String? {
        if editing.busy || editing.fileBusy { return "Wait for the current operation to finish" }
        if editing.preview != nil { return "Apply or cancel the current preview first" }
        if editing.selectedEntity != nil || editing.selectedGroup != nil || editing.selection == nil && editing.virtualStructure == nil {
            return "Select blocks or a region in this structure first"
        }
        return nil
    }
}

struct StructureShapePanel: View {
    @Bindable var editing: EditingSession
    var maximumHeight: CGFloat = 360

    var body: some View {
        StructureTaskForm(
            editing: editing, maximumHeight: maximumHeight, actionTitle: editing.brushModel.applyImmediately ? "Run" : "Preview",
            detail: detail, run: { editing.proposeMorphology(dilate: editing.shapeModel.operation == .expand) }
        ) {
            PixelSegmentedPicker(
                title: "Shape operation", selection: $editing[dynamicMember: \.shapeModel.operation], values: StructureShapeOperation.allCases,
                label: { $0.rawValue })
        } parameters: {
            HStack(spacing: Appearance.grid) {
                Text("Distance").font(Appearance.note)
                PixelIntegerStepper(
                    "Shape distance", value: $editing[dynamicMember: \.shapeModel.radius], range: 1...32,
                    detail: "Distance in blocks used to expand or shrink the occupied shape.")
                Text("blocks").font(Appearance.note)
            }
            if editing.shapeModel.operation == .expand {
                ResourcePicker(
                    identifier: $editing[dynamicMember: \.shapeModel.material], materials: editing.exportMaterials, kind: "block", blockMaterial: .solid)
            }
        }
    }

    private var detail: String {
        if let message = editing.shapeNoChangeMessage { return message }
        let operation =
            editing.shapeModel.operation == .expand
            ? "Expand the occupied shape using this material. Six face neighbours connect."
            : "Shrink the occupied shape. The Expand material is not used."
        return operation + " Preview waits for Apply; Immediate accepts in memory. Undo restores the contents. Bounds sets the working volume separately."
    }
}

struct MaterialLayersPanel: View {
    @Bindable var editing: EditingSession
    var maximumHeight: CGFloat = 360

    var body: some View {
        StructureTaskForm(
            editing: editing, maximumHeight: maximumHeight, actionTitle: editing.brushModel.applyImmediately ? "Run" : "Preview",
            detail:
                "Change matching materials within the Y range. Blocks with data and entity positions stay unchanged. Preview waits for Apply. Immediate accepts in memory. Undo restores the change.",
            inputProblem: editing.layerHeightProblem,
            run: { editing.changeGroundLayer(erase: editing.layerModel.operation == .erase) }
        ) {
            PixelSegmentedPicker(
                title: "Layer operation", selection: $editing[dynamicMember: \.layerModel.operation], values: MaterialLayerOperation.allCases,
                label: { $0.rawValue })
        } parameters: {
            GroundLayerPanel(editing: editing, replacing: editing.layerModel.operation == .replace)
        }
    }
}

struct ProtectedSpacePanel: View {
    @Bindable var editing: EditingSession
    var maximumHeight: CGFloat = 360

    var body: some View {
        StructureTaskForm(
            editing: editing, maximumHeight: maximumHeight, actionTitle: "Prepare copy",
            detail:
                "Prepare explicit air for the chosen Envelope, Aura or Cavern. Exterior cells are skipped. The result is on the clipboard for Paste or Export; this structure stays unchanged.",
            run: { editing.prepareProtectedSpace(editing.spaceModel.mode) }
        ) {
            PixelPicker(title: "Protected space", selection: $editing[dynamicMember: \.spaceModel.mode], values: PlacementSpace.allCases)
        } parameters: {
            EmptyView()
        }
    }
}
