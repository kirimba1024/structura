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
    @State private var textShown = false

    private struct Request: Equatable {
        let input: ReplacementInput
        let target: UInt64
        let revision: UInt64
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Appearance.grid) {
                IconActionButton(
                    "arrow.triangle.2.circlepath", title: editing.brushModel.applyImmediately ? "Replace selected blocks" : "Preview replacement",
                    detail: editing.brushModel.applyImmediately
                        ? "Accept this replacement in memory. Undo restores the previous contents; Save writes the file."
                        : "Prepare this replacement for review. Apply accepts it and Cancel discards it. Changing a parameter updates this preview.",
                    disabledReason: unavailable
                ) { editing.proposeReplacement() }.workspaceToolFrame("control.replace.prepare")
                Text(editing.selection?.description ?? "Select a region").font(Appearance.note).lineLimit(1)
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
                        IconActionButton(
                            "eraser", title: "Air", detail: "Clear matching blocks in the selected area.",
                            selected: editing.materialModel.replacement.blockIdentifier == "minecraft:air" && editing.materialModel.replacement.mixture.isEmpty
                        ) { editing.chooseReplacementMaterial("minecraft:air") }.accessibilityLabel("Replace with Air")
                    }
                    BlockMixturePanel(
                        identifier: $editing[dynamicMember: \.materialModel.replacement.blockIdentifier],
                        expression: $editing[dynamicMember: \.materialModel.replacement.mixture],
                        seed: $editing[dynamicMember: \.materialModel.replacement.mixtureSeed],
                        gradient: $editing[dynamicMember: \.materialModel.replacement.gradient], materials: editing.exportMaterials,
                        mixtureUnavailable: !editing.materialModel.replaceAll && editing.materialModel.replaceMatch == .material
                            ? "Material replacement preserves source properties and requires one destination material" : nil)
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
                                    detail: "Exact block ID and optional properties. A material mixture uses its own rows."))
                    }
                    if editing.isReplacementPreview {
                        PanelNote(editing.previewDetail).foregroundStyle(editing.previewFailure == nil ? Appearance.ink : .red)
                    }
                    if let failure = editing.replacementFailure {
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
                IconActionButton(
                    "square.stack.3d.up", title: "All blocks", detail: "Match every block in the selected area, including air.",
                    selected: editing.materialModel.replaceAll
                ) { editing.materialModel.replaceAll = true }.accessibilityLabel("Replace from All")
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
                    ForEach(ReplaceMatchMode.allCases, id: \.self) { mode in
                        IconActionButton(symbol(mode), title: mode.rawValue, detail: detail(mode), selected: editing.materialModel.replaceMatch == mode) {
                            editing.materialModel.replaceMatch = mode
                        }
                    }
                    if editing.materialModel.replaceMatch == .exactState {
                        IconActionButton(
                            "slider.horizontal.3", title: "Source properties", detail: "Choose the saved properties that must match exactly.",
                            selected: sourceProperties
                        ) { sourceProperties.toggle() }
                    }
                }
                if sourceProperties, editing.materialModel.replaceMatch == .exactState {
                    BlockStateFields(identifier: $editing[dynamicMember: \.materialModel.replaceIdentifier], materials: editing.exportMaterials)
                }
            }
        }
    }

    private func symbol(_ mode: ReplaceMatchMode) -> String {
        switch mode {
        case .exactState: "equal.square"
        case .allStates: "square.stack"
        case .material: "paintpalette"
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
        if editing.preview != nil && !editing.isReplacementPreview { return "Apply or cancel the current preview first" }
        if editing.selection == nil || editing.selectedEntity != nil { return "Select blocks or a region first" }
        return nil
    }
}
