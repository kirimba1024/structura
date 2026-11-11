import Assets
import Document
import Editing
import Formats
import MapsCore
import Meshing
import PixelUI
import SwiftUI
import Voxel
import WorldModel

struct IndividualBlockStateForm: View {
    @Binding var state: BlockState
    let guide: ResourceGuide?
    var acceptance = "Changes remain in this template until a copy is placed."
    @State private var identifier = ""
    @State private var message = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                TextField("", text: $identifier).modifier(PixelTextFieldAppearance()).accessibilityLabel("Block state identifier")
                    .hoverHint(
                        "Block state identifier\nEnter a block ID with optional state properties. Set validates the value and updates this object's block state."
                    )
                IconActionButton(
                    "checkmark", title: "Set block state",
                    detail: "Validate this exact block ID and its properties, then update this object's state. " + acceptance
                ) {
                    do {
                        state = try BlockCatalog.resolve(identifier)
                        message = ""
                    } catch {
                        do {
                            let parsed = try BlockState(identifier: identifier)
                            if guide?.entry(parsed.name) == nil {
                                state = parsed
                                message = ""
                            } else {
                                message = error.localizedDescription
                            }
                        } catch { message = error.localizedDescription }
                    }
                }.frame(width: Appearance.controlHeight)
            }
            ForEach(state.properties.keys.sorted(), id: \.self) { key in
                HStack {
                    Text(ObjectNames.display(key)).font(Appearance.note)
                    Spacer(minLength: 8)
                    PixelPicker(
                        title: "Block state · " + key, selection: property(key),
                        values: guide?.entry(state.name)?.properties[key] ?? [state.properties[key] ?? ""], label: { ObjectNames.display($0) }
                    ).hoverHint("Block state · " + key + "\nChoose this block's " + ObjectNames.display(key).lowercased() + " value. " + acceptance)
                }.frame(height: Appearance.controlHeight)
            }
            if !message.isEmpty { PanelNote(message) }
        }.onAppear { identifier = state.identifier }.onChange(of: state) { _, state in identifier = state.identifier }
    }

    private func property(_ key: String) -> Binding<String> {
        Binding(
            get: { state.properties[key] ?? "" },
            set: { value in
                var properties = state.properties
                properties[key] = value
                state = BlockState(name: state.name, properties: properties)
            })
    }
}

struct SelectedBlockStatePanel: View {
    @Bindable var editing: EditingSession
    @State private var state = BlockState.air

    private var acceptance: String {
        editing.brushModel.applyImmediately
            ? "Changes apply in memory. Undo reverses them; Save writes the document."
            : "Changes prepare a preview. Use Apply or Cancel above; Save writes accepted changes."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if editing.selectionModel.selectionState != nil {
                IndividualBlockStateForm(
                    state: Binding(
                        get: { state },
                        set: { value in
                            state = value
                            if let current = editing.selectionModel.selectionState, let point = editing.cornerA {
                                editing.previewIndividualState(value, expected: current, at: point)
                            }
                        }), guide: editing.exportMaterials?.guide, acceptance: acceptance
                )
                .hoverHint(
                    "Block states\n" + acceptance
                        + (editing.objectModel.drafts.isDirty ? "\nUnavailable: Apply or discard this object's pending data first." : ""))
            } else {
                PanelNote("Reading block settings…")
            }
        }.padding(8).disabled(editing.busy || editing.fileBusy || editing.preview != nil || editing.objectModel.drafts.isDirty)
            .onChange(of: editing.selectionModel.selectionState, initial: true) { _, value in if let value { state = value } }
    }
}
