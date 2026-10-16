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
    @State private var identifier = ""
    @State private var message = ""

    var body: some View {
        VStack(alignment: .leading,spacing: 4) {
            Text(state.name.hasPrefix("minecraft:") ? ObjectNames.display(state.name) : state.name).font(Appearance.body)
            DisclosureGroup("Advanced block ID") {
            HStack(spacing: 4) {
                TextField("Block state",text: $identifier).modifier(PixelTextFieldAppearance())
                Button("Set") {
                    do { state = try BlockCatalog.resolve(identifier); message = "" }
                    catch {
                        do {
                            let parsed = try BlockState(identifier: identifier)
                            if guide?.entry(parsed.name) == nil { state = parsed; message = "" }
                            else { message = error.localizedDescription }
                        } catch { message = error.localizedDescription }
                    }
                }
            }
            }
            ForEach(state.properties.keys.sorted(),id: \.self) { key in
                HStack {
                    Text(ObjectNames.display(key)).font(Appearance.note)
                    Spacer(minLength: 8)
                    Picker(key,selection: property(key)) {
                        ForEach(guide?.entry(state.name)?.properties[key] ?? [state.properties[key] ?? ""],id: \.self) { Text(ObjectNames.display($0)).tag($0) }
                    }.labelsHidden().frame(width: 120)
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
            }),guide: editing.exportMaterials?.guide)
            PanelNote("Changes apply to this block · Undo reverses them · Save writes the document")
            } else { PanelNote("Reading block settings…") }
            if editing.objectModel.drafts.isDirty { PanelNote("Apply the pending object changes before changing its block settings.") }
        }.padding(8).disabled(editing.busy || editing.fileBusy || editing.preview != nil || editing.objectModel.drafts.isDirty)
            .onChange(of: editing.selectionModel.selectionState,initial: true) { _,value in if let value { state = value } }
    }
}
