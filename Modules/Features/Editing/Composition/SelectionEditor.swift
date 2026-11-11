import Editing
import Meshing
import PixelUI
import SwiftUI
import Voxel

struct SelectionEditor: View {
    @Bindable var editing: EditingSession
    @Bindable var session: DocumentSession
    @State private var protectedSpace = PlacementSpace.envelope

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            StructureGenerationPanel(editing: editing)
            if session.isIsolatedWorkspace {
                Text("Process this structure; review changes before Apply.").font(Appearance.note).foregroundStyle(Appearance.secondaryInk)
                cleanupSection
            } else {
                IconActionButton(
                    "wand.and.stars", title: "Open structure cleanup in Isolate",
                    detail: "Work on an independent copy of this selection before applying structural cleanup."
                ) { session.isolateSelection() }
            }
        }
    }

    private var cleanupSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            PixelActionGroup(columns: 4) {
                IconActionButton(
                    "square.3.layers.3d", title: "Keep largest part",
                    detail: "Preview keeping only the largest connected block part in this region. Entities stay unchanged. Review the result before Apply."
                ) { editing.proposePreparation(largest: true) }
                IconActionButton(
                    "line.3.horizontal.decrease", title: "Remove small parts",
                    detail: "Preview removing connected parts smaller than 8 blocks. Diagonal neighbours connect. Apply accepts the cleanup; Undo restores it."
                ) { editing.filterSmallParts() }
                IconActionButton(
                    "wand.and.stars", title: "Clean up selected blocks",
                    detail:
                        "Before reusing a build: replace bedrock with cobblestone, reconnect glass panes and iron bars, and add air in skipped enclosed spaces and door approaches so a later paste clears those spaces. Review the preview; Apply changes this selection and Undo restores it."
                ) { editing.proposePreparation(largest: false) }
                IconActionButton(
                    "doc.badge.gearshape", title: "Copy with block cleanup",
                    detail:
                        "Copy and trim this build, replace bedrock with cobblestone, reconnect panes and bars, and keep air inside and at doorways. Skip exterior air so Paste preserves the surrounding terrain. The source stays unchanged."
                ) { editing.preparePlacementClipboard(trimOnly: false) }
            }
            HStack(spacing: 4) {
                Text("Protected space").font(Appearance.note)
                PixelChoiceMenu(selection: $protectedSpace, values: PlacementSpace.allCases, label: \.rawValue, prominent: false)
                IconActionButton(
                    "doc.on.doc", title: "Copy protected space",
                    detail:
                        "Copy this structure with explicit air in the selected Envelope, Aura or Cavern. Exterior cells are skipped. The ground boundary limits outer clearance. Paste to review, or export the copied variant."
                ) { editing.copyProtectedSpace(protectedSpace) }
            }
            HStack(spacing: 4) {
                PixelIntegerStepper(
                    "Shape radius", value: $editing[dynamicMember: \.materialModel.morphologyRadius], range: 1...32,
                    detail: "Distance in blocks used by Expand and Shrink."
                ).frame(width: 90)
                IconActionButton(
                    "arrow.up.left.and.arrow.down.right", title: "Expand…",
                    detail:
                        "Preview growing the non-air shape by the chosen radius inside the selection. Six face neighbours connect. Apply accepts the result."
                ) { editing.proposeMorphology(dilate: true) }
                IconActionButton(
                    "arrow.down.right.and.arrow.up.left", title: "Shrink…",
                    detail: "Preview shrinking the non-air shape by the chosen radius. Apply accepts the result; Undo restores the contents."
                ) { editing.proposeMorphology(dilate: false) }
            }
        }.disabled(
            reason: editing.busy || editing.fileBusy
                ? "Wait for the current edit or file operation to finish" : editing.preview != nil ? "Apply or cancel the current preview first" : nil)
    }

}

struct SelectionMaskPanel: View {
    @Bindable var editing: EditingSession

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                PixelPicker(title: "Affected blocks", selection: $editing[dynamicMember: \.selectionModel.shape], values: SelectionShape.allCases)
                if editing.selectionModel.shape.usesThickness {
                    PixelIntegerStepper(
                        "Selection layers", value: $editing[dynamicMember: \.selectionModel.thickness], range: 1...16,
                        detail: "Number of layers used by this shape inside the A/B bounds."
                    ).frame(width: 90)
                }
            }
            Text(purpose).font(Appearance.note).foregroundStyle(Appearance.secondaryInk).fixedSize(horizontal: false, vertical: true)
        }.disabled(reason: editing.busy ? "Wait for the current edit to finish" : editing.preview != nil ? "Apply or cancel the current preview first" : nil)
    }

    private var purpose: String {
        switch editing.selectionModel.shape {
        case .box: "Fill every cell inside A/B."
        case .hollow: "Build the outer layers and clear the space inside."
        case .shell: "Change only the outer layers; keep the inside unchanged."
        case .walls: "Change only the side walls; keep the floor and ceiling."
        case .interior: "Change the inside; keep the outer layers."
        case .frame: "Change only the twelve edges of the box."
        case .ellipsoid: "Use a rounded volume fitted inside A/B."
        case .cylinder: "Use a vertical cylinder fitted inside A/B."
        case .floor: "Change only the bottom layer of the selected area."
        case .ceiling: "Change only the top layer of the selected area."
        }
    }
}
