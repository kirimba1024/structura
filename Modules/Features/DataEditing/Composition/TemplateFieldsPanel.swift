import DataUI
import Editing
import PixelUI
import SwiftUI

struct TemplateFieldsPanel: View {
    @Bindable var session: DocumentSession
    @Bindable var editing: EditingSession
    @Bindable var individual: IndividualSession

    var body: some View {
        VStack(spacing: 0) {
            if let draft = individual.draft {
                HStack(spacing: 8) {
                    ResourceIcon(draft.identifier, kind: draft.value.kind.resourceKind, materials: editing.exportMaterials)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(draft.name).font(Appearance.body).lineLimit(1)
                        Text(draft.source).font(Appearance.note).lineLimit(1).truncationMode(.middle).hoverHint(draft.source)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    IconActionButton(
                        "trash", title: "Discard item copy", detail: "Discard this copy and its pending fields. Placed objects and the source stay unchanged.",
                        enabled: !individual.busy
                    ) {
                        individual.discardTemplate(in: session)
                        if individual.draft == nil { session.templateFieldsShown = false }
                    }
                    IconActionButton("xmark", title: "Close item copy", detail: "Keep this copy's pending fields and return to the selected inventory.") {
                        session.templateFieldsShown = false
                    }
                }.padding(8)
                VStack(spacing: 0) {
                    if draft.value.kind == .block {
                        ContentSizedScrollView(maximumHeight: 88) {
                            IndividualBlockStateForm(
                                state: Binding(get: { draft.value.state }, set: { draft.value.state = $0 }), guide: editing.exportMaterials?.guide
                            ).padding(8)
                        }
                    }
                    IndividualTemplatePanel(draft: draft, individual: individual, session: session, editing: editing, tab: $individual.editorTab)
                }.frame(height: 300)
                IndividualTemplateActions(session: session, editing: editing, individual: individual, draft: draft)
            } else {
                Text("Choose an item in an inventory, then use Edit item copy.").font(Appearance.note).padding(12)
            }
        }.frame(width: Appearance.panelWidth).foregroundStyle(Appearance.ink).background(Appearance.paper).border(Appearance.muted)
    }
}
