import PixelUI
import SwiftUI
import UniformTypeIdentifiers

struct StructureHome: View {
    @Bindable var session: DocumentSession

    var body: some View {
        VStack(alignment: .leading,spacing: 12) {
            HStack {
                Button("Back") { session.closeTools() }
                Text("Structure").font(Appearance.title)
                Spacer(minLength: 0)
                Button("Individual (I)") { session.openIndividual(useSelection: false) }
            }
            PanelNote("Build and edit a structure separately, then place it in your world.")
            Button("New structure") { session.applicationRoot.workshop.createEmpty() }
            Button("Open structure…") { session.applicationRoot.workshop.openFile() }
            Button("Edit selection as a structure…") { session.applicationRoot.workshop.editSelected() }
                .disabled(session.editing?.selection == nil && session.editing?.virtualStructure == nil)
            if let draft = session.individual.draft { PanelNote("Individual ready: \(draft.name). Open or create a structure, press I, then Place in structure.") }
            Spacer(minLength: 0)
        }.padding(16).frame(maxWidth: .infinity,maxHeight: .infinity,alignment: .topLeading).background(Appearance.paper)
            .disabled(session.applicationRoot.workshop.busy)
    }
}
