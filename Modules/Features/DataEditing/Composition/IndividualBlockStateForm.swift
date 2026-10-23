import Editing
import Document
import PixelUI
import Voxel
import Meshing
import MapsCore
import Formats
import Assets
import WorldModel
import SwiftUI

struct IndividualBlockStateForm: View {
    @Binding var state: BlockState
    let guide: ResourceGuide?
    var acceptance = "Changes remain in this template until a copy is placed."
    @State private var identifier = ""
    @State private var message = ""

    var body: some View {
        VStack(alignment: .leading,spacing: 4) {
            HStack(spacing: 4) {
                TextField("",text: $identifier).modifier(PixelTextFieldAppearance()).accessibilityLabel("Block state identifier")
                    .hoverHint("Block state identifier\nEnter a block ID with optional state properties. Set validates the value and updates this object's block state.")
                IconActionButton("checkmark",title: "Set block state",detail: "Validate this exact block ID and its properties, then update this object's state. "+acceptance) {
                    do { state = try BlockCatalog.resolve(identifier); message = "" }
                    catch {
                        do {
                            let parsed = try BlockState(identifier: identifier)
                            if guide?.entry(parsed.name) == nil { state = parsed; message = "" }
                            else { message = error.localizedDescription }
                        } catch { message = error.localizedDescription }
                    }
                }.frame(width: Appearance.controlHeight)
            }
            ForEach(state.properties.keys.sorted(),id: \.self) { key in
                HStack {
                    Text(ObjectNames.display(key)).font(Appearance.note)
                    Spacer(minLength: 8)
                    Picker(key,selection: property(key)) {
                        ForEach(guide?.entry(state.name)?.properties[key] ?? [state.properties[key] ?? ""],id: \.self) { Text(ObjectNames.display($0)).tag($0) }
                    }.labelsHidden().frame(width: 120).hoverHint("Block state · "+key+"\nChoose this block's "+ObjectNames.display(key).lowercased()+" value. "+acceptance)
                }.frame(height: Appearance.controlHeight)
            }
            if !message.isEmpty { PanelNote(message) }
        }.onAppear { identifier = state.identifier }.onChange(of: state) { _,state in identifier = state.identifier }
    }

    private func property(_ key: String) -> Binding<String> {
        Binding(get: { state.properties[key] ?? "" },set: { value in
            var properties = state.properties; properties[key] = value
            state = BlockState(name: state.name,properties: properties)
        })
    }
}

struct IndividualLiveBlockPanel: View {
    @Bindable var editing: EditingSession
    @State private var state = BlockState.air

    var body: some View {
        VStack(alignment: .leading,spacing: 8) {
            if editing.selectionModel.selectionState != nil {
            IndividualBlockStateForm(state: Binding(get: { state },set: { value in
                state = value
                if let current = editing.selectionModel.selectionState,let point = editing.cornerA { editing.previewIndividualState(value,expected: current,at: point,immediately: true) }
            }),guide: editing.exportMaterials?.guide,acceptance: "Changes apply to the selected block in memory. Undo reverses them; Save writes the document.")
                .hoverHint("Block states\nChanges apply to the selected block in memory. Undo reverses them; Save writes the document."+(editing.objectModel.drafts.isDirty ? "\nUnavailable: Apply or discard this object's pending data first." : ""))
            } else { PanelNote("Reading block settings…") }
        }.padding(8).disabled(editing.busy || editing.fileBusy || editing.preview != nil || editing.objectModel.drafts.isDirty)
            .onChange(of: editing.selectionModel.selectionState,initial: true) { _,value in if let value { state = value } }
    }
}
