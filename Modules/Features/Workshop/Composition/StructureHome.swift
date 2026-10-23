import PixelUI
import SwiftUI
import UniformTypeIdentifiers

struct StructureHome: View {
    @Bindable var session: DocumentSession

    var body: some View {
        VStack(alignment: .leading,spacing: 12) {
            HStack {
                IconActionButton("arrow.left",title: "Back to scene",detail: "Close the structure catalog and return to the active document.") { session.closeTools() }
                Text("Structure").font(Appearance.title).lineLimit(1)
                Spacer(minLength: 0)
            }
            HStack(spacing: Appearance.grid) {
                IconActionButton("plus",title: "New structure",detail: "Create an empty structure draft. The current world stays unchanged.") { session.applicationRoot.workshop.createEmpty() }
                IconActionButton("folder",title: "Open structure",detail: "Edit a structure file as a separate document. Place in world starts a copy only when you choose it explicitly.") { session.applicationRoot.workshop.openFile() }
                IconActionButton("square.and.pencil",title: "Edit selection as a structure",detail: "Open a separate draft of the selection. The source world stays unchanged until you place the result.",
                    disabledReason: session.editing?.selection == nil && session.editing?.virtualStructure == nil ? "Select an area or prepare a structure first." : nil) { session.applicationRoot.workshop.editSelected() }
                IconActionButton("cube",hint: WorkspaceCommand.individual.hint) { session.openIndividual(useSelection: false) }
            }
            if let draft = session.individual.draft { PanelNote("Individual ready: \(draft.name)").hoverHint("Open or create a structure, then use Individual · I to place this prepared object.") }
            Spacer(minLength: 0)
        }.padding(16).frame(maxWidth: .infinity,maxHeight: .infinity,alignment: .topLeading).background(Appearance.paper)
            .disabled(session.applicationRoot.workshop.busy)
    }
}
