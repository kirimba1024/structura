import Editing
import PixelUI
import SwiftUI

struct SelectedNBTChangesPanel: View {
    let session: DocumentSession
    @Bindable var editing: EditingSession
    let context: DataEditorContext
    @Binding var expanded: Bool

    var body: some View {
        if context.bulkBlocks {
            VStack(alignment: .leading, spacing: Appearance.grid) {
                Text("Change NBT values in selection").font(Appearance.body)
                fields
            }
        } else {
            DisclosureGroup("Change NBT values in selection", isExpanded: $expanded) {
                fields.padding(.top, Appearance.grid)
            }
        }
    }

    private var fields: some View {
        VStack(alignment: .leading, spacing: Appearance.grid) {
            PanelNote(detail)
            TextField(context.bulkBlocks ? "Path, e.g. Items[0].Count" : "Path, e.g. Health", text: $editing[dynamicMember: \.objectModel.nbtPath])
                .modifier(PixelTextFieldAppearance()).accessibilityLabel("NBT change path")
                .hoverHint(
                    context.bulkBlocks
                        ? "NBT change path\nEnter the path inside each block entity, for example Items[0].Count."
                        : "NBT change path\nEnter a path inside each entity, such as Health. To edit one exact path like Entities[0].Health, select it in the tree."
                )
                .disabled(reason: previewRestriction)
            TextField("Typed value, e.g. 64b", text: $editing[dynamicMember: \.objectModel.nbtValue])
                .modifier(PixelTextFieldAppearance()).accessibilityLabel("Typed NBT value")
                .hoverHint("Typed NBT value\nEnter a value with its NBT type. Cancel clears this form's pending input.")
                .disabled(reason: previewRestriction)
            TextActionButton(
                editing.brushModel.applyImmediately ? "Change values" : "Preview",
                detail: "Change matching existing paths in the selected data as one undoable action. Apply accepts a preview; Save writes the file.",
                disabledReason: unavailable
            ) { session.previewSelectedNBTChanges(context) }
        }
    }

    private var detail: String {
        if context.request?.group != nil {
            return
                "Change an existing path in the selected root entities. Passengers change only when explicitly addressed by the path; blocks and unselected entities stay unchanged."
        }
        if context.target == .entities { return "Change an existing path in selected entities, including their passengers. Block data stays unchanged." }
        return "Change an existing path in selected block data. Entities stay unchanged."
    }

    private var previewRestriction: String? { editing.preview == nil ? nil : "Apply or cancel the current preview first" }

    private var unavailable: String? {
        if !context.matches(in: editing) || !context.sameSelection(in: editing) || session.activeDataContext?.id != context.id {
            return "The selection changed; reopen Properties"
        }
        if editing.busy || editing.fileBusy || session.dataWork.accepting { return "Wait for the current operation to finish" }
        if let previewRestriction { return previewRestriction }
        if context.draft(in: editing)?.isDirty == true { return "Apply or reject the pending fields first" }
        if editing.objectModel.nbtPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Enter the path to change" }
        if editing.objectModel.nbtValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Enter a typed NBT value" }
        return nil
    }
}
