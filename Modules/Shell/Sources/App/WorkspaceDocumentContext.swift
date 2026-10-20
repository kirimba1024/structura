import Editing
import PixelUI
import SwiftUI

struct WorkspaceDocumentContext: View {
    let session: DocumentSession
    let editing: EditingSession
    @State private var shown = false

    var title: String {
        if editing.structure != nil {
            if editing.isNewStructure { return "Structure · New draft" }
            if session.isWorkshop { return "Structure · Separate document" }
            return editing.isolation == nil ? "Structure · Editing file" : "Structure · Isolated original"
        }
        if !editing.canSaveToSource { return "World · View only" }
        return editing.isolation == nil ? "World · Editing original" : "World · Isolated original"
    }

    var explanation: String {
        if let restriction = editing.saveRestriction { return restriction }
        if editing.structure != nil {
            if session.isWorkshop {
                let target = session.applicationRoot.editing
                let placement = target.map { " Use the Structure draft menu below to place a copy in "+($0.structure == nil ? "the world." : "the original structure.") } ?? ""
                return "Edits belong to this separate structure. Save structure writes only its file."+placement
            }
            return "Edits belong to this structure. Save structure writes accepted changes to its file."
        }
        return "Edits belong to this world. Each chunk's data version is checked before an edit or write. Save world writes accepted world changes; player profiles have their own Save."
    }

    var body: some View {
        Button { shown.toggle() } label: {
            HStack(spacing: 4) {
                Text(title).lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "info.circle")
            }.frame(maxWidth: .infinity,minHeight: Appearance.controlHeight,alignment: .leading).contentShape(Rectangle())
        }.buttonStyle(.plain).font(Appearance.note).foregroundStyle(Appearance.secondaryInk)
            .padding(.horizontal,8)
            .hoverHint(title+"\n"+explanation)
            .accessibilityLabel("Document context: "+title).accessibilityHint(explanation)
            .hintPopover(isPresented: $shown) { details }
    }

    var details: some View {
        VStack(alignment: .leading,spacing: 8) {
            Text(title).font(Appearance.body).fixedSize(horizontal: false,vertical: true)
            Text(session.documentName ?? editing.structure?.file.lastPathComponent ?? "World").lineLimit(2).textSelection(.enabled)
            Text(explanation).fixedSize(horizontal: false,vertical: true)
            if editing.isolation != nil {
                Text("Isolate hides the surroundings. Accepted edits still change this document.")
                    .fixedSize(horizontal: false,vertical: true)
            }
            if editing.isNewStructure {
                Text("New structure · Save chooses its first file.")
            } else if editing.statusModel.isDirty {
                Text("Unsaved document changes")
            } else {
                Text("No unsaved document changes")
            }
            if editing.preview != nil { Text("Preview pending · Apply or Cancel") }
            if editing.objectModel.drafts.isDirty { Text("Unapplied field changes · Review changes before saving") }
            if let version = editing.worldDataVersion ?? editing.structure?.clipboard.dataVersion {
                Text("Document DataVersion: "+String(version))
            }
            Text("Selected resource client: "+(session.client?.lastPathComponent ?? "Not selected")).lineLimit(2)
            PanelNote("Resources affect appearance. They do not enable writing an unsupported data version.")
                .foregroundStyle(Appearance.secondaryInk)
        }.font(Appearance.note).padding(12).frame(width: 320,alignment: .leading).background(Appearance.paper)
    }
}
