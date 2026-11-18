import DataUI
import Document
import Editing
import PixelUI
import SwiftUI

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
        copyOptionsShown = false
        toolControlsShown = true
        revealSidePanels()
    }
}

struct ReplaceSelectionPanel: View {
    @Bindable var session: DocumentSession
    @Bindable var editing: EditingSession
    var maximumHeight: CGFloat = 420
    @State private var sourceProperties = false
    @State private var destinationProperties = false
    @State private var textShown = false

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
                    "curlybraces", title: "Block expressions", detail: "Show the exact source and destination identifiers without changing them.",
                    selected: textShown
                ) { textShown.toggle() }
            }.padding(Appearance.panelPadding)
            Rectangle().fill(Appearance.muted).frame(height: 1)
            ContentSizedScrollView(maximumHeight: max(Appearance.controlHeight, maximumHeight - Appearance.controlHeight - Appearance.panelPadding * 2 - 1)) {
                VStack(alignment: .leading, spacing: Appearance.grid * 2) {
                    source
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
                    BlockConditionsPanel(
                        expression: $editing[dynamicMember: \.materialModel.replacement.filterExpression], materials: editing.exportMaterials,
                        height: editing.height.minimum...editing.height.maximum - 1,
                        reference: editing.materialModel.replaceAll ? "" : editing.materialModel.replaceIdentifier)
                    if textShown {
                        TextField("Source block expression", text: $editing[dynamicMember: \.materialModel.replaceIdentifier])
                            .modifier(
                                PixelTextFieldAppearance(
                                    title: "Source block expression", detail: "Exact block ID and optional saved properties. From All ignores this value."))
                        TextField("Destination block expression", text: $editing[dynamicMember: \.materialModel.replacement.blockIdentifier])
                            .modifier(
                                PixelTextFieldAppearance(
                                    title: "Destination block expression",
                                    detail: "Exact block ID and optional saved properties."))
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

    private var source: some View {
        VStack(alignment: .leading, spacing: Appearance.grid) {
            Text("From").font(Appearance.note)
            HStack(spacing: Appearance.grid) {
                Button("All blocks") { editing.materialModel.replaceAll = true }
                    .buttonStyle(PixelButtonStyle(selected: editing.materialModel.replaceAll))
                    .hoverHint("All blocks\nMatch every block in the selected area, including air.")
                    .accessibilityLabel("Replace from All").accessibilityAddTraits(editing.materialModel.replaceAll ? .isSelected : [])
                ResourcePicker(
                    identifier: Binding(get: { editing.materialModel.replaceIdentifier }, set: { editing.chooseReplacementSource($0) }),
                    materials: editing.exportMaterials, kind: "block", catalogFirst: true, showsIdentifier: false,
                    labelOverride: editing.materialModel.replaceAll ? "Choose source…" : nil)
                IconActionButton(
                    "eyedropper", title: "Sample source at A", detail: "Use the exact block at selection corner A as the source. Paint keeps its own material.",
                    disabledReason: unavailable
                ) { editing.sampleReplacementSource() }
            }
            if !editing.materialModel.replaceAll {
                HStack(spacing: Appearance.grid) {
                    PixelSegmentedPicker(
                        title: "Source matching", selection: $editing[dynamicMember: \.materialModel.replaceMatch],
                        values: ReplaceMatchMode.allCases, label: { $0.rawValue }
                    ).fixedSize()
                    if editing.materialModel.replaceMatch == .exactState {
                        IconActionButton(
                            "slider.horizontal.3", title: "Source properties", detail: "Choose the saved properties that must match exactly.",
                            selected: sourceProperties
                        ) { sourceProperties.toggle() }
                    }
                }
                Text(matchSummary).font(Appearance.note).foregroundStyle(Appearance.secondaryInk).fixedSize(horizontal: false, vertical: true)
                    .hoverHint(detail(editing.materialModel.replaceMatch))
                if sourceProperties, editing.materialModel.replaceMatch == .exactState {
                    BlockStateFields(identifier: $editing[dynamicMember: \.materialModel.replaceIdentifier], materials: editing.exportMaterials)
                }
            }
        }
    }

    private var replacesWithAir: Bool {
        editing.materialModel.replacement.blockIdentifier == "minecraft:air"
    }

    private var matchSummary: String {
        switch editing.materialModel.replaceMatch {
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
