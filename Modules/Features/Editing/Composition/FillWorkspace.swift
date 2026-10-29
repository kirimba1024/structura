import Editing
import DataUI
import PixelUI
import Meshing
import SwiftUI

extension DocumentSession {
    func openFill() {
        if let source = leaveIsolatedWorkspaceForMainMode() { source.openFill(); return }
        guard canChangeEditorMode,let editing else { return }
        if toolWorkspace == .blocks { return }
        endEditorMode()
        editing.choosePointerTool(.select)
        showWorkspace(.tools(.blocks))
        revealSidePanels()
        startSelecting()
    }
}

struct FillWorkspace: View {
    @Bindable var session: DocumentSession
    @Bindable var editing: EditingSession
    let height: CGFloat
    @State private var operation = Operation.fill
    @State private var advanced = false

    private enum Operation: String,CaseIterable {
        case fill = "Fill",replace = "Replace",erase = "Erase"
        var symbol: String { self == .fill ? "paintbrush.pointed" : self == .replace ? "arrow.triangle.2.circlepath" : "eraser" }
    }

    var body: some View {
        VStack(alignment: .leading,spacing: 0) {
            PointerTools(editing: editing,session: session).buttons.padding(.horizontal,8).padding(.vertical,4)
            HStack(spacing: 4) {
                ApplyModeToggle(editing: editing,session: session)
                Spacer(minLength: 0)
                IconActionButton("slider.horizontal.3",title: "Advanced fill settings",detail: "Open block states, conditions, material mixes and selection operations.",selected: advanced) { advanced.toggle() }
                IconActionButton("xmark",title: "Close fill · Esc",detail: "Return to Select. Pending changes can be applied or cancelled there.") { session.closeTools() }
            }.padding(.horizontal,8).padding(.bottom,4)
            ScrollView {
                if advanced { EditingPanel(editing: editing,session: session,section: .blocks) }
                else { simple.padding(8) }
            }
        }.frame(width: Appearance.panelWidth,height: height,alignment: .topLeading).background(Appearance.paper)
    }

    private var unavailable: String? {
        if editing.busy || editing.fileBusy { return "Wait for the current operation to finish" }
        if editing.preview != nil { return "Apply or cancel the current preview first" }
        if editing.selection == nil || editing.selectedEntity != nil { return "Select blocks or a region first" }
        return nil
    }

    private var simple: some View {
        VStack(alignment: .leading,spacing: 8) {
            if editing.selection != nil,editing.selectedEntity == nil {
                SelectionBoundsPanel(editing: editing,pick: { session.startSelecting() },compact: true)
                HStack(spacing: 4) {
                    ForEach(Operation.allCases,id: \.self) { value in
                        IconActionButton(value.symbol,title: value.rawValue+" selected blocks",detail: value == .fill ? "Cover the whole selection with one material." : value == .replace ? "Change only the matching source material inside the selection." : "Clear the selected blocks to air.",selected: operation == value) { operation = value }
                    }
                }.disabled(reason: unavailable)
                if operation == .replace {
                    Text("Replace").font(Appearance.note)
                    ResourcePicker(identifier: $editing[dynamicMember: \.materialModel.replaceIdentifier],materials: editing.exportMaterials,kind: "block",catalogFirst: true)
                }
                if operation != .erase {
                    Text(operation == .replace ? "With" : "Material").font(Appearance.note)
                    HStack(spacing: 4) {
                        ResourcePicker(identifier: $editing[dynamicMember: \.materialModel.blockIdentifier],materials: editing.exportMaterials,kind: "block",catalogFirst: true)
                        IconActionButton("eyedropper",title: "Pick material at A",detail: "Use the block at corner A. The sampled name and coordinates appear below; no blocks change.",disabledReason: unavailable) { editing.sampleBlock() }
                    }
                }
                if operation == .replace {
                    PixelPicker(title: "Match source",selection: $editing[dynamicMember: \.materialModel.replaceMatch],values: ReplaceMatchMode.allCases)
                }
                HStack(spacing: 4) {
                    IconActionButton("eye",title: "Preview "+operation.rawValue.lowercased(),detail: "Prepare this change in the selected area. Apply accepts it and Undo restores the previous blocks.",disabledReason: unavailable) {
                        editing.propose(erase: operation == .erase,replace: operation == .replace)
                    }
                    if editing.selectionModel.shape != .box || !editing.materialModel.filterExpression.isEmpty || !editing.materialModel.mixture.isEmpty {
                        Text("Advanced settings active").font(Appearance.note)
                    }
                }
                Text(editing.preview == nil ? editing.statusModel.message : editing.previewDetail)
                    .font(Appearance.note).fixedSize(horizontal: false,vertical: true).textSelection(.enabled)
            } else {
                PanelNote("Select the area to fill or replace. Its A/B corners will stay visible here.")
                IconActionButton("cursorarrow",title: "Select area",detail: "Choose the blocks in the scene, then return to Fill.") { session.choosePointerTool(.select) }
            }
        }
    }
}
