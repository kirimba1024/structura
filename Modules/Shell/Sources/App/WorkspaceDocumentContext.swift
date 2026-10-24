import Editing
import PixelUI
import SwiftUI

struct StructureProvenance: Equatable {
    let document: String
    let target: String
    let position: String
    let isolated: Bool
    var title: String { document+" › "+(isolated ? "Isolated copy" : "Selection copy") }
    var detail: String { target+(position.isEmpty ? "" : " · "+position) }
}

extension DocumentSession {
    var documentContextTitle: String { editing.map { documentContextTitle(for: $0) } ?? "No document" }
    func documentContextTitle(for editing: EditingSession) -> String {
        if let structureProvenance { return structureProvenance.title }
        return (editing.structure == nil ? "World · " : "Structure · ")+(documentName ?? editing.structure?.file.lastPathComponent ?? "Untitled")
    }
    var returnDocumentTitle: String { "Return to "+(applicationRoot.documentName ?? "document") }
    var returnDocumentDetail: String { "Keep this separate structure draft and return to its source document. Unfinished placement is cancelled." }
}

struct WorkspaceDocumentContext: View {
    static let height: CGFloat = 32
    let session: DocumentSession
    let editing: EditingSession
    var showsReturn = true
    @State private var shown = false

    var title: String { session.documentContextTitle(for: editing) }

    var subtitle: String {
        if let provenance = session.structureProvenance { return provenance.detail }
        if editing.structure != nil {
            if editing.isNewStructure { return "New draft" }
            if session.isWorkshop { return "Separate document" }
            return ""
        }
        return editing.canSaveToSource ? "" : "View only"
    }

    var explanation: String {
        if let restriction = editing.saveRestriction { return restriction }
        if editing.structure != nil {
            if session.isWorkshop {
                let target = session.applicationRoot.editing
                let placement = target.map { " Use the Structure draft menu to place a copy in "+($0.structure == nil ? "the world." : "the original structure.") } ?? ""
                return "Edits belong to this separate structure. Save structure writes only its file."+placement
            }
            return "Edits belong to this structure. Save structure writes accepted changes to its file."
        }
        return "Edits belong to this world. Each chunk's data version is checked before an edit or write. Accepted edits are saved automatically. Player profiles are written separately."
    }

    var body: some View {
        HStack(spacing: 4) {
            if session.isWorkshop,showsReturn {
                IconActionButton("arrow.uturn.backward",title: session.returnDocumentTitle,detail: session.returnDocumentDetail) { session.showWorld() }.frame(width: 28)
            }
            Button { shown.toggle() } label: {
                HStack(spacing: 4) {
                    VStack(alignment: .leading,spacing: 0) {
                        Text(title).foregroundStyle(Appearance.ink)
                        if !subtitle.isEmpty { Text(subtitle).foregroundStyle(Appearance.secondaryInk) }
                    }.lineLimit(1).frame(maxWidth: .infinity,alignment: .leading)
                    Image(systemName: "info.circle")
                }.frame(maxWidth: .infinity,alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).hoverHint(title+"\n"+subtitle+"\n"+explanation)
                .accessibilityLabel("Document context: "+title).accessibilityValue(subtitle).accessibilityHint(explanation)
                .hintPopover(isPresented: $shown) { details }
        }.font(Appearance.note).foregroundStyle(Appearance.secondaryInk).padding(.horizontal,8).frame(height: Self.height)
    }

    var details: some View {
        VStack(alignment: .leading,spacing: 8) {
            Text(title).font(Appearance.body).fixedSize(horizontal: false,vertical: true)
            if !subtitle.isEmpty { Text(subtitle).fixedSize(horizontal: false,vertical: true) }
            Text(session.documentName ?? editing.structure?.file.lastPathComponent ?? "World").lineLimit(2).textSelection(.enabled)
            Text(explanation).fixedSize(horizontal: false,vertical: true)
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
