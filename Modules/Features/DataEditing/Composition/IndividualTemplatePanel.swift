import Editing
import DataEditing
import DataUI
import PixelUI
import Meshing
import Formats
import SwiftUI

struct IndividualTemplatePanel: View {
    @Bindable var draft: IndividualDraft
    @Bindable var individual: IndividualSession
    let session: DocumentSession
    @Bindable var editing: EditingSession
    @Binding var tab: DataEditorTab
    @State private var sections = NBTSectionSession()
    @State private var section = ""
    @FocusState private var countFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            NBTDataNavigation(tab: $tab, section: $section, sections: sections.sections)
            Rectangle().fill(Appearance.muted).frame(height: 1)
            Group {
                if tab == .properties || tab == .fields {
                    VStack(spacing: 8) {
                        if draft.value.kind == .item {
                            HStack(spacing: 8) {
                                Text("Quantity (1…\(ItemStackSchema(dataVersion: draft.value.dataVersion).maximumCount))").hoverHint("NBT › Item › count / Count")
                                TextField("", text: countBinding).modifier(PixelTextFieldAppearance()).frame(width: 64).focused($countFocused).accessibilityLabel("Quantity").hoverHint("Quantity\nSet the number of items in this template. Update preview validates it; Place adds the stack to the destination document.").onSubmit {
                                    individual.refresh(in: session)
                                }
                                IconActionButton("checkmark",title: "Update quantity",detail: "Validate this amount and refresh the template preview. Place adds the stack to the destination document.") { individual.refresh(in: session) }.frame(width: Appearance.controlHeight)
                                Spacer(minLength: 0)
                            }
                        }
                        if draft.value.text.isEmpty {
                            PanelNote("No block data")
                            IconActionButton("plus",title: "Add block data",detail: "Create an NBT draft for this block template. It stays in the template until a copy is placed.") { individual.addBlockData(in: session) }.frame(width: Appearance.controlHeight)
                            Spacer(minLength: 0)
                        } else if tab == .properties {
                            NBTPropertiesPanel(text: $draft.value.text, input: draft.properties, dataVersion: draft.value.dataVersion)
                        } else {
                            NBTTreePanel(
                                text: $draft.value.text, expanded: true, fillsSpace: true, showsHeader: false, paths: sections.sections.first { $0.id == section }?.paths,
                                worker: editing.files
                            ).id(section)
                        }
                    }
                } else if tab == .inventory {
                    ScrollView {
                            InventoryWorkspace(
                                text: $draft.value.text, entities: false, dataVersion: draft.value.dataVersion, materials: editing.exportMaterials,
                                worker: editing.files,
                                copyBaseline: { draft.value.baseline },
                                copyItem: { copy in
                                    guard session.editing === editing, session.toolWorkspace == .individual, individual.draft === draft else { return false }
                                    return individual.editItemCopy(copy, source: draft.source + " · " + draft.name, in: session)
                                }, input: draft.inventory, acceptance: "Update preview checks the template. Place adds a copy to the document.",
                            properties: draft.properties)
                    }
                } else {
                    TextEditor(text: $draft.value.text).font(.system(size: 14, design: .monospaced)).modifier(PixelTextEditorAppearance())
                }
            }.padding(8).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .disabled(individual.busy || editing.preview != nil)
        }.task(id: draft.value.text) {
            let text = draft.value.text, revision = draft.count.revision
            await sections.refresh(text, entities: false, worker: editing.files)
            guard draft.value.kind == .item else { return }
            let amount = try? await editing.files.run {
                let root = try SNBT.decode(text), stack = root["Item"] ?? root["item"]
                return ItemStackSchema.countTag(in: stack)?.integer
            }
            if !Task.isCancelled, draft.value.text == text, let amount { draft.count.receive(amount, revision: revision, editing: countFocused) }
        }
    }

    private var countBinding: Binding<String> { Binding(get: { draft.count.text }, set: { draft.count.edit($0) }) }
}
