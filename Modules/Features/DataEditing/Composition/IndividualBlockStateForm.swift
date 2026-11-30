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
    private let acceptance = "State and NBT form one operation. Apply accepts them together; Undo restores both."

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let point = editing.cornerA, let draft = editing.objectModel.dataInput.current(.block(point)), let state = draft.blockState {
                IndividualBlockStateForm(
                    state: Binding(
                        get: { editing.objectModel.dataInput.current(.block(point))?.blockState ?? state },
                        set: { editing.objectModel.dataInput.updateBlockState(at: point, to: $0) }), guide: editing.exportMaterials?.guide,
                    acceptance: acceptance
                )
                .hoverHint("Block states\n" + acceptance)
            } else {
                PanelNote("Reading block settings…")
            }
        }.padding(8).disabled(
            editing.busy || editing.fileBusy || editing.preview != nil && editing.previewDataInput?.target != editing.cornerA.map { .block($0) })
    }
}
