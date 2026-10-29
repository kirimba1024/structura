import PixelUI
import SwiftUI
import UniformTypeIdentifiers

struct StructureHome: View {
    @Bindable var session: DocumentSession

    var body: some View {
        VStack(alignment: .leading,spacing: 12) {
            HStack {
                Text("Structure").font(Appearance.body).lineLimit(1)
                Spacer(minLength: 4)
                IconActionButton("xmark",title: "Close structures · Esc",detail: "Return to the active document. Accepted changes and pending input are kept.") { session.closeTools() }
            }
            HStack(spacing: Appearance.grid) {
                IconActionButton("plus",title: "New structure",detail: "Create an empty structure. Choose a file on its first Save.") { session.applicationRoot.workshop.createEmpty() }
                IconActionButton("folder",title: "Open structure",detail: "Edit a structure file as a separate document. Place in world starts a copy only when you choose it explicitly.") { session.applicationRoot.workshop.openFile() }
                IconActionButton("square.grid.2x2",title: "Structure collection",detail: "Browse a folder of structures, filter and review them, then open one in the workshop.") { session.workshop.browseCollection() }
                IconActionButton("square.and.pencil",title: "Isolate selection",detail: "Inspect and edit the current selection in the same document.",
                    disabledReason: session.editing?.selection == nil && session.editing?.virtualStructure == nil ? "Select an area or prepare a structure first." : nil) { session.applicationRoot.workshop.editSelected() }
                IconActionButton("cube",hint: WorkspaceCommand.individual.hint) { session.openIndividual(useSelection: false) }
            }
            if let editor = session.workshop.editor {
                HStack(spacing: Appearance.grid) {
                    Text(editor.documentContextTitle).lineLimit(1)
                    IconActionButton("cube",title: "Edit structure",detail: "Return to the current structure.") { session.workshop.resume() }
                    IconActionButton("arrow.up.doc",title: "Place in document",detail: "Prepare a copy for explicit placement in the destination.") {
                        Task {
                            do { try await session.workshop.placeInDocument() }
                            catch { session.issues.report(error.localizedDescription) }
                        }
                    }
                    IconActionButton("xmark",title: "Close structure",detail: "Close the current structure after resolving unsaved changes.") { Task { await session.workshop.close() } }
                }
            }
            if let draft = session.individual.draft { PanelNote("Individual ready: \(draft.name)").hoverHint("Open or create a structure, then use Individual · I to place this prepared object.") }
        }.padding(8).frame(width: Appearance.panelWidth).background(Appearance.paper).border(Appearance.muted,width: 1)
            .disabled(session.applicationRoot.workshop.busy)
    }
}
