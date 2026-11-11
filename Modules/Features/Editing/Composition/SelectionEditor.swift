import Editing
import Meshing
import PixelUI
import SwiftUI
import Voxel
import WorldModel

struct SelectionEditor: View {
    @Bindable var editing: EditingSession
    @Bindable var session: DocumentSession
    @State private var protectedSpace = PlacementSpace.envelope

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            StructureGenerationPanel(editing: editing)
            if session.isIsolatedWorkspace {
                GroundSeparationPanel(editing: editing)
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

struct SelectionToolsPanel: View {
    @Bindable var editing: EditingSession

    var body: some View {
        VStack(alignment: .leading, spacing: Appearance.grid * 2) {
            SelectionMaskPanel(editing: editing)
            HStack(spacing: Appearance.grid) {
                IconActionButton(
                    "link", title: "Connected blocks",
                    detail: "Select connected blocks from corner A inside the current region. This changes only the selection."
                ) {
                    editing.selectConnected(planar: false)
                }
                IconActionButton("square", title: "Connected plane", detail: "Select connected blocks from corner A in the chosen axis plane.") {
                    editing.selectConnected(planar: true)
                }
                PixelPicker(title: "Plane axis", selection: $editing.transformAxis, values: BlockAxis.allCases)
            }
            PixelActionGroup {
                IconActionButton("square.3.layers.3d", title: "Surface", detail: "Select the highest block in each column inside this region.") {
                    editing.selectSurface()
                }
                IconActionButton(
                    "arrow.up.to.line", title: "Above surface", detail: "Select the empty cell above the highest block of each column inside this region."
                ) { editing.selectSurface(above: true) }
                IconActionButton("sun.max", title: "Exposed blocks", detail: "Select blocks with at least one side next to air inside this region.") {
                    editing.selectExposed()
                }
            }
            if let count = editing.selectedCells?.count { Text("\(count.formatted()) selected cells").font(Appearance.note) }
        }.disabled(reason: unavailable)
    }

    private var unavailable: String? {
        if editing.busy || editing.fileBusy { return "Wait for the current operation to finish" }
        if editing.preview != nil { return "Apply or cancel the current preview first" }
        return editing.selection == nil || editing.selectedEntity != nil ? "Select blocks or a region first" : nil
    }
}

struct ExtrusionPanel: View {
    @Bindable var editing: EditingSession

    var body: some View {
        VStack(alignment: .leading, spacing: Appearance.grid * 2) {
            HStack(spacing: Appearance.grid) {
                PixelPicker(title: "Extrusion axis", selection: $editing.transformAxis, values: BlockAxis.allCases)
                PixelIntegerField(
                    "Extrusion distance", value: $editing[dynamicMember: \.brushModel.extrudeDistance], range: -128...128,
                    detail: "Repeat a one-block-thick selection along the chosen axis. Negative values extend backwards."
                ).frame(width: 64)
                Text("blocks").font(Appearance.note)
                IconActionButton(
                    "square.3.layers.3d", title: "Extrude selection",
                    detail: "Repeat this one-block-thick selection. Preview waits for Apply; Immediate accepts the edit. Undo restores the document."
                ) { editing.proposeExtrude() }
            }
            HStack(spacing: Appearance.grid * 2) {
                ForEach(BlockAxis.allCases, id: \.self) { axis in
                    HStack(spacing: Appearance.grid) {
                        Text(axis.rawValue).font(Appearance.note)
                        IconActionButton(
                            "minus", title: "Nudge −1 on " + axis.rawValue,
                            detail: "Move the selected contents one block backwards along " + axis.rawValue + ". Undo restores the previous position.",
                            borderColor: Appearance.axes[axis.index]
                        ) { editing.nudge(axis, amount: -1) }
                        IconActionButton(
                            "plus", title: "Nudge +1 on " + axis.rawValue,
                            detail: "Move the selected contents one block forwards along " + axis.rawValue + ". Undo restores the previous position.",
                            borderColor: Appearance.axes[axis.index]
                        ) { editing.nudge(axis, amount: 1) }
                    }
                }
            }
        }.disabled(
            reason: editing.busy || editing.fileBusy
                ? "Wait for the current operation to finish"
                : editing.preview != nil
                    ? "Apply or cancel the current preview first"
                    : editing.selection == nil || editing.selectedEntity != nil ? "Select blocks or a region first" : nil)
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
