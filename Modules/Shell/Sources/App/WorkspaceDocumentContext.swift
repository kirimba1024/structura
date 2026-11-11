import Editing
import PixelUI
import SwiftUI

extension DocumentSession {
    var documentContextTitle: String { editing.map { documentContextTitle(for: $0) } ?? "No document" }
    func documentContextTitle(for editing: EditingSession) -> String {
        if let part = jigsawPartID { return "Jigsaw part · " + part }
        return (editing.structure == nil ? "World · " : "Structure · ") + (documentName ?? editing.structure?.file.lastPathComponent ?? "Untitled")
    }
    var returnDocumentTitle: String {
        "Return to "
            + ((workshop.isJigsawRoom
                ? workshop.jigsawReturnDocument?.documentName
                : isIsolatedWorkspace
                    ? workshop.isolationReturnDocument?.documentName : editing?.isolation != nil ? documentName : applicationRoot.documentName) ?? "document")
    }
    var returnDocumentDetail: String {
        workshop.isJigsawRoom
            ? "Return to the previous document. The jigsaw project and its part keep their own edits."
            : isIsolatedWorkspace
                ? "Return to the source document. This independent structure keeps its own changes. Use Place in world to copy it back."
                : "Return to the document view. Accepted changes and history stay with their source. Unfinished placement is cancelled."
    }
}

struct WorkspaceDocumentContext: View {
    static let height: CGFloat = 32
    let session: DocumentSession
    let editing: EditingSession
    var showsReturn = true
    var compact = false
    var acceptsAction: () -> Bool = { true }
    @State private var shown = false

    var title: String { session.documentContextTitle(for: editing) }

    var subtitle: String {
        if session.isIsolatedWorkspace { return "Independent structure · Local coordinates" }
        if editing.isolation != nil { return "Isolated selection · Same document" }
        if editing.structure != nil {
            if editing.isNewStructure { return "New structure" }
            if session.isWorkshop { return "Separate document" }
            return ""
        }
        return editing.canSaveToSource ? "" : "View only"
    }

    var explanation: String {
        if session.editsJigsawPart {
            return
                "Edits belong to this project's independent part. Save jigsaw project stores the part, pools and generation settings together. The source world and Isolate keep their own data and history."
        }
        if let restriction = editing.saveRestriction { return restriction }
        if editing.structure != nil {
            if session.isWorkshop {
                return "Edits belong to this structure. Save structure writes accepted changes to its file. Place in world creates an explicit copy."
            }
            return "Edits belong to this structure. Save structure writes accepted changes to its file."
        }
        return
            "Edits belong to this world. Each chunk's data version is checked before an edit or write. Save world writes accepted edits explicitly. Player profiles are written separately."
    }

    var body: some View {
        HStack(spacing: 4) {
            if session.isWorkshop, showsReturn {
                IconActionButton("arrow.left", title: session.returnDocumentTitle, detail: session.returnDocumentDetail) { session.showWorld() }.frame(
                    width: 28)
            }
            if compact {
                IconActionButton("info.circle", title: "Document details", detail: title + "\n" + explanation) { if acceptsAction() { shown.toggle() } }
                    .frame(width: Appearance.controlHeight)
                    .hintPopover(isPresented: $shown) { details }
            } else {
                Button {
                    if acceptsAction() { shown.toggle() }
                } label: {
                    HStack(spacing: 4) {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(title).foregroundStyle(Appearance.ink)
                            if !subtitle.isEmpty { Text(subtitle).foregroundStyle(Appearance.secondaryInk) }
                        }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                        ActionIcon("info.circle")
                    }.frame(maxWidth: .infinity, alignment: .leading).frame(height: Self.height).contentShape(Rectangle())
                }.buttonStyle(.plain).hoverHint(title + "\n" + subtitle + "\n" + explanation)
                    .accessibilityLabel("Document context: " + title).accessibilityValue(subtitle).accessibilityHint(explanation)
                    .hintPopover(isPresented: $shown) { details }
            }
        }.font(Appearance.note).foregroundStyle(Appearance.secondaryInk).padding(.horizontal, compact ? 0 : 8).frame(height: compact ? 28 : Self.height)
    }

    var details: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(Appearance.body).fixedSize(horizontal: false, vertical: true)
            if !subtitle.isEmpty { Text(subtitle).fixedSize(horizontal: false, vertical: true) }
            Text(explanation).fixedSize(horizontal: false, vertical: true)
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
                Text("Document DataVersion: " + String(version))
            }
            Text("Selected resource client: " + (session.client?.lastPathComponent ?? "Not selected")).lineLimit(2)
            PanelNote("Resources affect appearance. They do not enable writing an unsupported data version.")
                .foregroundStyle(Appearance.secondaryInk)
        }.font(Appearance.note).padding(12).frame(width: 320, alignment: .leading).background(Appearance.paper)
    }
}
