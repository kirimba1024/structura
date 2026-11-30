import DataUI
import Document
import Editing
import PixelUI
import SwiftUI
import Voxel

extension DocumentSession {
    func openReplacement() {
        guard canChangeEditorMode, let editing, editing.selectedEntity == nil, editing.virtualStructure == nil,
            editing.preview == nil || editing.isReplacementPreview
        else { return }
        freezePointerInput()
        if selectedPointerTool != .select || !showsScene {
            endEditorMode()
            editing.choosePointerTool(.select)
            showScene(tool: .select)
        }
        if dataEditor != nil { closeDataEditor() }
        if toolWorkspace != nil { showScene(tool: .select) }
        replacementShown = true
        pasteOptionsShown = false
        toolControlsShown = true
        revealSidePanels()
    }
}

struct ReplaceSelectionPanel: View {
    @Bindable var session: DocumentSession
    @Bindable var editing: EditingSession
    var maximumHeight: CGFloat = 420
    @State private var destinationProperties = false

    private struct Request: Equatable {
        let input: ReplacementInput
        let target: UInt64
        let revision: UInt64
    }

    var body: some View {
        let actionTitle = editing.brushModel.applyImmediately ? "Replace selected blocks" : "Preview replacement"
        let actionDetail =
            editing.brushModel.applyImmediately
            ? "Accept this replacement in memory. Undo restores the previous contents; Save writes the file."
            : "Prepare this replacement for review. Apply accepts it and Cancel discards it. Changing a parameter updates this preview."
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Appearance.grid) {
                TextActionButton(
                    editing.brushModel.applyImmediately ? "Replace" : "Preview",
                    detail: actionDetail, disabledReason: unavailable, hint: actionTitle + "\n" + actionDetail
                ) { editing.proposeReplacement() }.fixedSize().workspaceToolFrame("control.replace.prepare")
                Text(editing.selection?.description ?? "Select a region").font(Appearance.note).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .hoverHint("Replacement area\n" + (editing.selection?.description ?? "Choose blocks or a region in the scene."))
                IconActionButton(
                    "xmark", title: "Close replacement controls · Esc",
                    detail: "Keep the selection, replacement settings and prepared preview."
                ) { session.closeToolControls() }.workspaceToolFrame("control.replace.close")
            }.padding(Appearance.panelPadding)
            Rectangle().fill(Appearance.muted).frame(height: 1)
            ContentSizedScrollView(maximumHeight: max(Appearance.controlHeight, maximumHeight - Appearance.controlHeight - Appearance.panelPadding * 2 - 1)) {
                VStack(alignment: .leading, spacing: Appearance.grid * 2) {
                    sourceActions
                    HStack(spacing: Appearance.grid) {
                        Text("To").font(Appearance.note)
                        Button("Air") { editing.chooseReplacementMaterial("minecraft:air") }
                            .buttonStyle(PixelButtonStyle(selected: replacesWithAir))
                            .hoverHint("Air\nClear matching blocks in the selected area.").accessibilityLabel("Replace with Air")
                            .accessibilityAddTraits(replacesWithAir ? .isSelected : [])
                    }
                    HStack(spacing: Appearance.grid) {
                        ResourcePicker(
                            identifier: $editing[dynamicMember: \.materialModel.replacement.blockIdentifier],
                            materials: editing.exportMaterials, kind: "block", catalogFirst: true, showsIdentifier: false)
                        IconActionButton(
                            "slider.horizontal.3", title: "Destination properties", detail: "Choose saved properties for the replacement block.",
                            selected: destinationProperties
                        ) { destinationProperties.toggle() }
                    }
                    if destinationProperties {
                        BlockStateFields(identifier: $editing[dynamicMember: \.materialModel.replacement.blockIdentifier], materials: editing.exportMaterials)
                    }
                    sourceConditions
                    if editing.canClearReplacementInside {
                        Toggle("Clear inside", isOn: $editing[dynamicMember: \.materialModel.replacement.clearInside])
                            .toggleStyle(PixelToggleStyle())
                            .hoverHint("Clear inside\nWhen replacing a Shell, clear matching blocks inside it. Copy and other operations keep the Shell mask.")
                    }
                    if let result = editing.replacementResult {
                        PanelNote(result.message).foregroundStyle(result.isFailure ? .red : Appearance.ink)
                            .hoverHint("Replacement result\n" + result.message)
                    } else if editing.isReplacementPreview {
                        PanelNote(editing.previewDetail).foregroundStyle(editing.previewFailure == nil ? Appearance.ink : .red)
                    }
                    if editing.replacementResult == nil, let failure = editing.replacementFailure {
                        PanelNote(failure).foregroundStyle(.red)
                    }
                }.padding(Appearance.panelPadding)
                    .disabled(reason: editing.busy || editing.fileBusy ? "Wait for the current operation to finish" : nil)
            }
        }.frame(width: Appearance.panelWidth).background(Appearance.paper)
            .onChange(of: Request(input: editing.replacementInput, target: editing.selectionModel.targetVersion, revision: editing.documentRevision)) {
                editing.refreshReplacement()
            }
            .onExitCommand { session.replacementShown = false }
    }

    private var sourceActions: some View {
        HStack(spacing: Appearance.grid) {
            Text("From").font(Appearance.note)
            Button("All blocks") { editing.setReplacementSourceExpression("") }
                .buttonStyle(PixelButtonStyle(selected: editing.replacementSourceExpression.isEmpty))
                .hoverHint("All blocks\nMatch every block in the selected area, including air.")
                .accessibilityLabel("Replace from All").accessibilityAddTraits(editing.replacementSourceExpression.isEmpty ? .isSelected : [])
            IconActionButton(
                "eyedropper", title: "Sample source at A", detail: "Use the exact block at selection corner A as the source. Paint keeps its own material.",
                disabledReason: unavailable
            ) { editing.sampleReplacementSource() }
        }
    }

    private var sourceConditions: some View {
        VStack(alignment: .leading, spacing: Appearance.grid) {
            if editing.replacementSourceCanEdit {
                HStack(spacing: Appearance.grid) {
                    PixelSegmentedPicker(
                        title: "Source matching",
                        selection: Binding(get: { editing.replacementSourceMatch }, set: { editing.setReplacementSourceMatch($0) }),
                        values: editing.replacementHasSingleSource ? ReplaceMatchMode.allCases : [.allStates, .material], label: { $0.rawValue }
                    ).fixedSize()
                }
                Text(matchSummary).font(Appearance.note).foregroundStyle(Appearance.secondaryInk).fixedSize(horizontal: false, vertical: true)
                    .hoverHint(detail(editing.replacementSourceMatch))
            }
            BlockConditionsPanel(
                expression: Binding(get: { editing.replacementSourceExpression }, set: { editing.setReplacementSourceExpression($0) }),
                materials: editing.exportMaterials, reference: editing.materialModel.replaceAll ? "" : editing.materialModel.replaceIdentifier,
                title: "Source conditions", showsClearAction: false,
                preservedDetail: "Existing source criteria are preserved below. Use All blocks to replace them.")
        }
    }

    private var replacesWithAir: Bool {
        editing.materialModel.replacement.blockIdentifier == "minecraft:air"
    }

    private var matchSummary: String {
        switch editing.replacementSourceMatch {
        case .exactState: "Match the source block and its saved properties."
        case .allStates: "Match this block with any properties."
        case .material: "Preserve compatible properties and supported block data."
        }
    }

    private func detail(_ mode: ReplaceMatchMode) -> String {
        switch mode {
        case .exactState: "Match the complete saved source state, including leaf distance and persistence."
        case .allStates: "Match every state of the source block."
        case .material:
            "Match this block and preserve compatible properties and supported block data. Explicit destination properties take priority. Choose one destination material."
        }
    }

    private var unavailable: String? {
        if editing.busy || editing.fileBusy { return "Wait for the current operation to finish" }
        if editing.brushModel.strokeActive { return "Finish or cancel the brush stroke first" }
        if editing.preview != nil && !editing.isReplacementPreview { return "Apply or cancel the current preview first" }
        if editing.selection == nil || editing.selectedEntity != nil { return "Select blocks or a region first" }
        return nil
    }
}
