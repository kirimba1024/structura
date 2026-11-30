import DataUI
import Editing
import PixelUI
import SwiftUI
import Voxel

struct GroundSeparationPanel: View {
    @Bindable var editing: EditingSession
    var maximumHeight: CGFloat = 360

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Appearance.grid) {
                PixelPicker(
                    title: "Cleanup operation", selection: $editing[dynamicMember: \.groundModel.cleanupOperation], values: GroundCleanupOperation.allCases
                ).frame(maxWidth: .infinity)
                TextActionButton(
                    actionTitle, detail: actionDetail, expands: true,
                    hint: editing.groundModel.cleanupOperation.rawValue + "\n" + actionDetail
                ) { run() }.frame(width: Appearance.controlHeight * 3)
            }.padding(Appearance.panelPadding)
            Rectangle().fill(Appearance.muted).frame(height: 1)
            ContentSizedScrollView(maximumHeight: max(28, maximumHeight - Appearance.controlHeight - Appearance.panelPadding * 2 - 1)) {
                VStack(alignment: .leading, spacing: 8) {
                    parameters
                    Text(actionDetail).font(Appearance.note).foregroundStyle(Appearance.secondaryInk).fixedSize(horizontal: false, vertical: true)
                }.padding(Appearance.panelPadding)
            }
        }.disabled(reason: unavailable)
    }

    @ViewBuilder private var parameters: some View {
        switch editing.groundModel.cleanupOperation {
        case .ground:
            HStack(spacing: Appearance.grid) {
                Text("Wall thickness").font(Appearance.note)
                PixelIntegerField(
                    "Wall thickness", value: $editing[dynamicMember: \.groundModel.groundWallThickness], range: 1...4,
                    detail: "Thickness in blocks to keep around enclosed rooms when removing ground."
                ).frame(width: 56)
                Text("blocks").font(Appearance.note)
            }
            MaterialChoices(
                title: "Always keep", symbol: "shield", expression: $editing[dynamicMember: \.groundModel.groundKeep], materials: editing.exportMaterials)
            MaterialChoices(
                title: "Also remove", symbol: "eraser", expression: $editing[dynamicMember: \.groundModel.groundRemove], materials: editing.exportMaterials)
        case .foliage:
            Toggle("Keep crops", isOn: $editing[dynamicMember: \.groundModel.keepCrops])
                .toggleStyle(PixelToggleStyle()).hoverHint("Keep crops\nPreserve crops when removing foliage.")
        case .largestPart, .smallParts, .blockCleanup, .clipboardCleanup: EmptyView()
        }
    }

    private var actionTitle: String {
        if createsCopy { return "Copy" }
        return editing.brushModel.applyImmediately ? "Run" : "Preview"
    }

    private var unavailable: String? {
        if editing.busy || editing.fileBusy { return "Wait for the current operation to finish" }
        if editing.preview != nil { return "Apply or cancel the current preview first" }
        if editing.selectedEntity != nil || editing.selectedGroup != nil || editing.selection == nil && editing.virtualStructure == nil {
            return "Select blocks or a region in this structure first"
        }
        return nil
    }

    private func run() {
        switch editing.groundModel.cleanupOperation {
        case .ground: editing.removeGround(asCopy: false)
        case .foliage: editing.removeFoliage()
        case .largestPart: editing.proposePreparation(largest: true)
        case .smallParts: editing.filterSmallParts()
        case .blockCleanup: editing.proposePreparation(largest: false)
        case .clipboardCleanup: editing.preparePlacementClipboard(trimOnly: false)
        }
    }

    private var actionDetail: String {
        let operation = editing.groundModel.cleanupOperation
        let detail: String =
            switch operation {
            case .ground:
                "Remove connected landscape at the edge, keeping building materials, enclosed rooms and walls. Always keep takes priority; blocks with data are protected."
            case .foliage: "Remove leaves, plants and vines. Logs and blocks with data stay unchanged."
            case .largestPart: "Keep the largest connected block part. Entities stay unchanged."
            case .smallParts: "Remove connected parts smaller than 8 blocks. Diagonal neighbours connect."
            case .blockCleanup: "Replace bedrock with cobblestone, reconnect panes and bars, and clear skipped enclosed spaces and door approaches."
            case .clipboardCleanup:
                "Copy and trim this build, replace bedrock, reconnect panes and bars, and keep air inside and at doorways. Exterior air is skipped. Paste the clipboard copy to review or export it."

            }
        if createsCopy { return detail + " This creates a clipboard copy; the structure stays unchanged." }
        return detail
            + " This changes the selected blocks in this Isolate document. Preview waits for Apply; Immediate accepts in memory. Undo restores the change."
    }
    private var createsCopy: Bool { editing.groundModel.cleanupOperation == .clipboardCleanup }
}
