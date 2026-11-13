import DataEditing
import DataUI
import Editing
import Formats
import Meshing
import PixelUI
import SwiftUI

struct IndividualTemplatePanel: View {
    @Bindable var draft: IndividualDraft
    @Bindable var individual: IndividualSession
    let session: DocumentSession
    @Bindable var editing: EditingSession
    @Binding var tab: DataEditorTab
    var showsQuantity = true

    var body: some View {
        VStack(spacing: 0) {
            NBTDataNavigation(tab: $tab)
            Rectangle().fill(Appearance.muted).frame(height: 1)
            Group {
                if tab == .properties || tab == .fields {
                    VStack(spacing: 8) {
                        if showsQuantity, draft.value.kind == .item {
                            HStack(spacing: 8) {
                                Text("Quantity").font(Appearance.note)
                                IndividualQuantityField(draft: draft, individual: individual, session: session, editing: editing)
                                IconActionButton(
                                    "checkmark", title: "Update quantity",
                                    detail: "Validate this amount and refresh the template preview. Place adds the stack to the destination document."
                                ) { individual.refresh(in: session) }.frame(width: Appearance.controlHeight)
                                Spacer(minLength: 0)
                            }
                        }
                        if draft.value.text.isEmpty {
                            PanelNote("No block data")
                            IconActionButton(
                                "plus", title: "Add block data",
                                detail: "Create an NBT draft for this block template. It stays in the template until a copy is placed."
                            ) { individual.addBlockData(in: session) }.frame(width: Appearance.controlHeight)
                            Spacer(minLength: 0)
                        } else if tab == .properties {
                            NBTPropertiesPanel(text: $draft.value.text, input: draft.properties, dataVersion: draft.value.dataVersion)
                        } else {
                            NBTTreePanel(
                                text: $draft.value.text, expanded: true, fillsSpace: true, showsHeader: false, paths: nil,
                                worker: editing.files, input: draft.tree
                            )
                            .id(ObjectIdentifier(draft.tree))
                        }
                    }
                } else if tab == .inventory {
                    ScrollView {
                        InventoryWorkspace(
                            text: $draft.value.text, entities: false, dataVersion: draft.value.dataVersion, materials: editing.exportMaterials,
                            worker: editing.files,
                            copyBaseline: { draft.value.baseline },
                            copyItem: { copy in
                                guard session.editing === editing, session.templateFieldsShown, individual.draft === draft else { return false }
                                return individual.editItemCopy(copy, source: draft.source + " · " + draft.name, in: session)
                            }, input: draft.inventory, acceptance: "Update preview checks the template. Place adds a copy to the document.",
                            properties: draft.properties, tree: draft.tree)
                    }
                } else {
                    TextEditor(text: $draft.value.text).font(.system(size: 14, design: .monospaced)).modifier(PixelTextEditorAppearance())
                }
            }.padding(8).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .disabled(individual.busy)
        }
    }
}
