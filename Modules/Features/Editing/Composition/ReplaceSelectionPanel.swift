import DataUI
import Editing
import PixelUI
import SwiftUI

extension DocumentSession {
    func openReplacement() {
        guard canChangeEditorMode, let editing, editing.selectedEntity == nil, editing.virtualStructure == nil else { return }
        freezePointerInput()
        if selectedPointerTool != .select || !showsScene {
            endEditorMode()
            editing.choosePointerTool(.select)
            showScene(tool: .select)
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
        VStack(alignment: .leading, spacing: Appearance.grid * 2) {
            Text("Replace").font(Appearance.body)
            VStack(alignment: .leading, spacing: Appearance.grid) {
                Text("From").font(Appearance.note)
                HStack(spacing: Appearance.grid) {
                    IconActionButton(
                        "square.stack.3d.up", title: "All blocks", detail: "Match every block in the selected area, including air.",
                        selected: editing.materialModel.replaceAll
                    ) { editing.materialModel.replaceAll = true }
                    .accessibilityLabel("Replace from All")
                    ResourcePicker(
                        identifier: Binding(
                            get: { editing.materialModel.replaceIdentifier },
                            set: {
                                editing.materialModel.replaceIdentifier = $0
                                editing.materialModel.replaceAll = false
                            }), materials: editing.exportMaterials, kind: "block", catalogFirst: true, showsIdentifier: false,
                        labelOverride: editing.materialModel.replaceAll ? "Choose block…" : nil)
                }
                if !editing.materialModel.replaceAll {
                    PixelPicker(title: "Match source", selection: $editing[dynamicMember: \.materialModel.replaceMatch], values: ReplaceMatchMode.allCases)
                        .hoverHint(
                            "Exact state matches every saved property, including leaf distance and persistence. All states matches every variant of this block. Material preserves compatible properties in the destination."
                        )
                }
                Text("To").font(Appearance.note)
                HStack(spacing: Appearance.grid) {
                    ResourcePicker(
                        identifier: Binding(
                            get: { editing.materialModel.replacement.blockIdentifier },
                            set: {
                                editing.materialModel.replacement.blockIdentifier = $0
                                editing.materialModel.replacement.mixture = ""
                            }), materials: editing.exportMaterials, kind: "block", catalogFirst: true, showsIdentifier: false)
                    IconActionButton(
                        "eraser", title: "Air", detail: "Clear matching blocks in the selected area.",
                        selected: editing.materialModel.replacement.blockIdentifier == "minecraft:air"
                    ) {
                        editing.materialModel.replacement.blockIdentifier = "minecraft:air"
                        editing.materialModel.replacement.mixture = ""
                    }.accessibilityLabel("Replace with Air")
                }
            }.disabled(reason: unavailable)
            PixelActionGroup {
                IconActionButton(
                    "arrow.triangle.2.circlepath", title: "Replace selected blocks",
                    detail: editing.brushModel.applyImmediately
                        ? "Apply this replacement immediately. Undo restores the previous contents; Save writes the file."
                        : "Prepare this replacement for review. Use the common Apply or Cancel controls; Undo restores an accepted replacement.",
                    disabledReason: unavailable
                ) {
                    editing.proposeReplacement()
                    if editing.preview != nil || editing.busy { session.replacementShown = false }
                }
                IconActionButton(
                    "slider.horizontal.3", title: "Advanced replacement settings",
                    detail: "Edit block states, matching rules, conditions, mixtures and selection options.", selected: advanced
                ) { advanced.toggle() }
            }
            if advanced {
                ScrollView { EditingPanel(editing: editing, session: session, section: .blocks) }.frame(height: 320)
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
