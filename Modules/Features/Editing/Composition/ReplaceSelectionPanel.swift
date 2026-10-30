import Editing
import DataUI
import PixelUI
import SwiftUI

extension DocumentSession {
    func openReplacement() {
        guard canChangeEditorMode,let editing,editing.selectedEntity == nil,editing.virtualStructure == nil else { return }
        freezePointerInput()
        if selectedPointerTool != .select || !showsScene {
            endEditorMode()
            editing.choosePointerTool(.select)
            showWorkspace(.scene(.select))
        }
        replacementShown = true
        revealSidePanels()
    }
}

struct ReplaceSelectionPanel: View {
    @Bindable var session: DocumentSession
    @Bindable var editing: EditingSession
    @State private var advanced = false

    var body: some View {
        VStack(alignment: .leading,spacing: Appearance.grid*2) {
            Text("Replace").font(Appearance.body)
            VStack(alignment: .leading,spacing: Appearance.grid) {
                Text("From").font(Appearance.note)
                HStack(spacing: Appearance.grid) {
                    Button("All") { editing.materialModel.replaceAll = true }
                        .buttonStyle(PixelButtonStyle(selected: editing.materialModel.replaceAll))
                        .accessibilityLabel("Replace from All").accessibilityAddTraits(editing.materialModel.replaceAll ? .isSelected : [])
                        .hoverHint("All blocks\nMatch every block in the selected area, including air.")
                    ResourcePicker(identifier: Binding(get: { editing.materialModel.replaceIdentifier },set: {
                        editing.materialModel.replaceIdentifier = $0; editing.materialModel.replaceAll = false
                    }),materials: editing.exportMaterials,kind: "block",catalogFirst: true,showsIdentifier: false,
                        labelOverride: editing.materialModel.replaceAll ? "Choose block…" : nil)
                }
                if !editing.materialModel.replaceAll {
                    PixelPicker(title: "Match source",selection: $editing[dynamicMember: \.materialModel.replaceMatch],values: ReplaceMatchMode.allCases)
                        .hoverHint("Exact state matches every saved property, including leaf distance and persistence. All states matches every variant of this block. Material preserves compatible properties in the destination.")
                }
                Text("To").font(Appearance.note)
                HStack(spacing: Appearance.grid) {
                    ResourcePicker(identifier: Binding(get: { editing.materialModel.blockIdentifier },set: {
                        editing.materialModel.blockIdentifier = $0; editing.materialModel.mixture = ""
                    }),materials: editing.exportMaterials,kind: "block",catalogFirst: true,showsIdentifier: false)
                    Button("Air") {
                        editing.materialModel.blockIdentifier = "minecraft:air"
                        editing.materialModel.mixture = ""
                    }.buttonStyle(PixelButtonStyle(selected: editing.materialModel.blockIdentifier == "minecraft:air"))
                        .accessibilityLabel("Replace with Air").hoverHint("Air\nClear matching blocks in the selected area.")
                }
            }.disabled(reason: unavailable)
            PixelActionGroup {
                Button("Replace") {
                    editing.proposeReplacement()
                    if editing.preview != nil || editing.busy { session.replacementShown = false }
                }.buttonStyle(PixelButtonStyle()).disabled(reason: unavailable)
                    .accessibilityLabel("Replace selected blocks")
                    .hoverHint(editing.brushModel.applyImmediately ? "Replace selected blocks\nApply this replacement immediately. Undo restores the previous contents; Save writes the file." : "Replace selected blocks\nPrepare this replacement for review. Use the common Apply or Cancel controls; Undo restores an accepted replacement.")
                IconActionButton("slider.horizontal.3",title: "Advanced replacement settings",detail: "Edit block states, matching rules, conditions, mixtures and selection options.",selected: advanced) { advanced.toggle() }
            }
            if advanced {
                ScrollView { EditingPanel(editing: editing,session: session,section: .blocks) }.frame(height: 320)
            }
            if let error = editing.previewFailure { PanelNote(error).foregroundStyle(.red) }
        }.padding(Appearance.panelPadding).frame(width: Appearance.panelContentWidth).background(Appearance.paper)
            .onExitCommand { session.replacementShown = false }
    }

    private var unavailable: String? {
        if editing.busy || editing.fileBusy { return "Wait for the current operation to finish" }
        if editing.preview != nil { return "Apply or cancel the current preview first" }
        if editing.selection == nil || editing.selectedEntity != nil { return "Select blocks or a region first" }
        return nil
    }
}
