import Editing
import Meshing
import PixelUI
import SwiftUI
import Voxel
import WorldModel

struct SelectionEditor: View {
    @Bindable var editing: EditingSession
    @Bindable var session: DocumentSession
    var maximumHeight: CGFloat = 360

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if session.isIsolatedWorkspace {
                GroundSeparationPanel(editing: editing, maximumHeight: maximumHeight)
            } else {
                IconActionButton(
                    "wand.and.stars", title: "Open structure cleanup in Isolate",
                    detail: "Work on an independent copy of this selection before applying structural cleanup."
                ) { session.openCleanupCopy() }
            }
        }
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
                    Text("Layers").font(Appearance.note)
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
