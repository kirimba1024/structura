import PixelUI
import SwiftUI
import UniformTypeIdentifiers

struct StructureHome: View {
    @Bindable var session: DocumentSession

    var body: some View {
        VStack(alignment: .leading,spacing: 12) {
            HStack {
                Button("Back") { session.closeTools() }
                Text("Structure").font(Appearance.title).lineLimit(1)
                Spacer(minLength: 0)
            }
            Button("New structure") { session.applicationRoot.workshop.createEmpty() }
                .hoverHint("New structure\nCreate an empty structure draft. The current world stays unchanged.")
            Button("Open structure…") { session.applicationRoot.workshop.openFile() }
                .hoverHint("Open structure\nEdit a structure file as a separate document. Place in world starts a copy only when you choose it explicitly.")
            Button("Edit copy…") { session.applicationRoot.workshop.editSelected() }
                .disabled(session.editing?.selection == nil && session.editing?.virtualStructure == nil)
                .hoverHint("Edit selection as a structure\nOpen a separate draft of the selection. The source world stays unchanged until you place the result.")
            Button("Individual (I)") { session.openIndividual(useSelection: false) }
                .hoverHint(WorkspaceCommand.individual.hint)
            if let draft = session.individual.draft { PanelNote("Individual ready: \(draft.name)").hoverHint("Open or create a structure, then use Individual · I to place this prepared object.") }
            Spacer(minLength: 0)
        }.padding(16).frame(maxWidth: .infinity,maxHeight: .infinity,alignment: .topLeading).background(Appearance.paper)
            .disabled(session.applicationRoot.workshop.busy)
    }
}
