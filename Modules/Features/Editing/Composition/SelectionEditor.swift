import Editing
import Meshing
import PixelUI
import SwiftUI
import Voxel
import WorldModel

struct SelectionEditor: View {
    @Bindable var editing: EditingSession
    @Bindable var session: DocumentSession
    var section: ToolSection = .cleanup
    var maximumHeight: CGFloat = 360

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PixelSegmentedPicker(
                title: "Structure task", selection: Binding(get: { section }, set: { session.openTools($0) }),
                values: ToolSection.structureTasks, label: { $0.taskLabel }
            )
            .padding(Appearance.panelPadding)
            if session.isIsolatedWorkspace {
                switch section {
                case .shape: StructureShapePanel(editing: editing, maximumHeight: contentHeight)
                case .layers: MaterialLayersPanel(editing: editing, maximumHeight: contentHeight)
                case .space: ProtectedSpacePanel(editing: editing, maximumHeight: contentHeight)
                default: GroundSeparationPanel(editing: editing, maximumHeight: contentHeight)
                }
            } else {
                TextActionButton(
                    "Open copy in Isolate", detail: "Open an independent copy for " + section.rawValue.lowercased() + ". The source stays unchanged."
                ) {
                    session.openStructureTaskCopy(section)
                }.padding(Appearance.panelPadding)
            }
        }
    }

    private var contentHeight: CGFloat { max(28, maximumHeight - Appearance.controlHeight - Appearance.panelPadding * 2) }
}

struct SelectionToolsPanel: View {
    @Bindable var editing: EditingSession

    var body: some View {
        VStack(alignment: .leading, spacing: Appearance.grid * 2) {
            SelectionMaskPanel(editing: editing)
            HStack(spacing: Appearance.grid) {
                IconActionButton(
                    CommandIcon.connectedBlocks.symbol, title: "Connected blocks",
                    detail: editing.selectionModel.connectedPlanar
                        ? "Select face-connected blocks matching corner A's exact block state in this plane, including all properties. Only the selection changes."
                        : "Select face-connected blocks matching corner A's exact block state inside this region, including all properties. Only the selection changes."
                ) {
                    editing.selectConnected()
                }
                PixelSegmentedPicker(
                    title: "Connected region", selection: $editing[dynamicMember: \.selectionModel.connectedPlanar], values: [false, true],
                    label: { $0 ? "Plane" : "Volume" })
            }
            if editing.selectionModel.connectedPlanar {
                PixelPicker(title: "Plane axis", selection: $editing[dynamicMember: \.selectionModel.connectedPlaneAxis], values: BlockAxis.allCases)
            }
            PanelNote("Connected blocks match the material and every saved property at corner A.")
            HStack(spacing: Appearance.grid) {
                IconActionButton(
                    CommandIcon.surface.symbol, title: "Surface",
                    detail: editing.selectionModel.surfaceAbove
                        ? "Select known air directly above the highest block of each column inside this region."
                        : "Select the highest block in each column inside this region."
                ) {
                    editing.selectSurface()
                }
                PixelPicker(
                    title: "Surface cells", selection: $editing[dynamicMember: \.selectionModel.surfaceAbove], values: [false, true],
                    label: { $0 ? "Above surface" : "On surface" })
            }
            PixelActionGroup {
                IconActionButton(
                    CommandIcon.exposedBlocks.symbol, title: "Exposed blocks", detail: "Select blocks in this region with at least one face next to known air."
                ) {
                    editing.selectExposed()
                }
            }
            if let count = editing.selectionModel.maskedCellCount { Text("\(count.formatted()) selected cells").font(Appearance.note) }
        }.disabled(reason: unavailable)
    }

    private var unavailable: String? {
        if editing.busy || editing.fileBusy { return "Wait for the current operation to finish" }
        if editing.preview != nil { return "Apply or cancel the current preview first" }
        return editing.selection == nil || editing.selectedEntity != nil ? "Select blocks or a region first" : nil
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
        case .box: "Select every cell inside A/B."
        case .shell: "Select only the outer layers; leave the inside outside the mask."
        case .walls: "Select only the side walls; keep the floor and ceiling."
        case .interior: "Select the inside; keep the outer layers."
        case .frame: "Select only the twelve edges of the box."
        case .ellipsoid: "Use a rounded volume fitted inside A/B."
        case .cylinder: "Use a vertical cylinder fitted inside A/B."
        case .floor: "Select only the bottom layer of the selected area."
        case .ceiling: "Select only the top layer of the selected area."
        }
    }
}
