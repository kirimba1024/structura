import DataEditing
import Editing
import Formats
import PixelUI
import SwiftUI
import WorldModel

struct IndividualQuantityField: View {
    @Bindable var draft: IndividualDraft
    @Bindable var individual: IndividualSession
    let session: DocumentSession
    @Bindable var editing: EditingSession
    @FocusState private var focused: Bool
    private var problem: String? { draft.count.problem(dataVersion: draft.value.dataVersion) }

    var body: some View {
        TextField("", text: Binding(get: { draft.count.text }, set: { draft.count.edit($0) }))
            .modifier(PixelTextFieldAppearance()).frame(width: 64).focused($focused).accessibilityLabel("Quantity")
            .overlay { if problem != nil { Rectangle().stroke(Color.red, lineWidth: 1).allowsHitTesting(false) } }
            .hoverHint(
                problem
                    ?? "Quantity · 1…\(ItemStackSchema(dataVersion: draft.value.dataVersion).maximumCount)\nSet the number of items. Validate copy checks it; Place adds the stack to the destination document."
            )
            .onSubmit { individual.refresh(in: session) }
            .disabled(individual.busy)
            .task(id: NBTString(draft.value.text)) {
                let text = draft.value.text
                let revision = draft.count.revision
                let amount = try? await editing.files.run {
                    let root = try SNBT.decode(text)
                    let stack = root["Item"] ?? root["item"]
                    return ItemStackSchema.countTag(in: stack)?.integer
                }
                if !Task.isCancelled, session.templateFieldsShown, session.editing === editing, individual.draft === draft,
                    draft.value.text.utf8.elementsEqual(text.utf8), let amount
                {
                    draft.count.receive(amount, revision: revision, editing: focused)
                }
            }
    }
}
