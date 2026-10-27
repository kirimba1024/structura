import DataEditing
import Editing
import Jigsaw
import PixelUI
import WorldModel
import SwiftUI

@MainActor enum WorkspaceChange: @MainActor Identifiable {
    enum ID: Hashable {
        case document(ObjectIdentifier),player(ObjectIdentifier,URL,String),template(UUID),jigsaw(UUID)
    }
    case document(DocumentSession,EditingSession),player(DocumentSession,PlayerData),template(IndividualDraft),jigsaw(JigsawWorkspace)

    var id: ID {
        switch self {
        case .document(_,let editing): .document(ObjectIdentifier(editing))
        case .player(let session,let player): .player(ObjectIdentifier(session),player.file,player.id)
        case .template(let draft): .template(draft.id)
        case .jigsaw(let project): .jigsaw(project.identifier)
        }
    }
    var title: String {
        switch self {
        case .document(let session,_): session.documentContextTitle
        case .player(_,let player): "Player · "+player.name
        case .template(let draft): "Template · "+draft.name
        case .jigsaw(let project): "Jigsaw · " + (project.project?.id ?? "Project")
        }
    }
    var detail: String {
        switch self {
        case .document(_,let editing):
            editing.objectModel.drafts.isDirty ? "Unapplied object fields" : "Unsaved document"
        case .player(_,let player): "Unsaved profile · "+player.world.lastPathComponent+" / "+player.file.lastPathComponent
        case .template(let draft): draft.value.kind.rawValue+" · No saved file · "+draft.source
        case .jigsaw(let project): project.hasPendingInput ? "Unapplied jigsaw fields" : "Unsaved structure parts, pools or generation settings"
        }
    }

    @discardableResult func review(in session: DocumentSession) -> Task<Void,Never>? {
        let root = session.applicationRoot,current = root.workshop.activeEditor ?? root
        guard current.canReviewNBTDrafts,current.dataAcceptanceID == nil,!root.workshop.busy,
              root.application.pendingChanges.contains(where: { $0.id == id }) else { return nil }
        switch self {
        case .document(let owner,let editing):
            guard owner.editing === editing else { return nil }
            if owner.isWorkshop { if root.workshop.editor === owner { root.workshop.resume() } }
            else { root.workshop.activeEditor?.showWorld(); owner.showScene() }
            if editing.objectModel.drafts.isDirty { owner.reviewNBTDrafts() }
        case .player(let owner,let player):
            if owner.isWorkshop { if root.workshop.editor === owner { root.workshop.resume() } }
            else { root.workshop.activeEditor?.showWorld() }
            return owner.reviewPlayerDraft(player.id,expectedSheet: nil)
        case .template(let draft):
            if current.toolWorkspace != .individual { current.openIndividual(useSelection: false) }
            current.individual.resume(draft,in: current)
        case .jigsaw: current.showJigsaw()
        }
        return nil
    }
}

extension AppSession {
    var pendingChanges: [WorkspaceChange] {
        documentSessions.flatMap { session in
            let document = session.editing.flatMap { $0.hasUnsavedChanges ? WorkspaceChange.document(session,$0) : nil }
            return (document.map { [$0] } ?? [])+session.players.pendingProfiles.map { WorkspaceChange.player(session,$0) }
        }+individual.modifiedDrafts.map(WorkspaceChange.template)+(jigsaw.isDirty || jigsaw.hasPendingInput ? [.jigsaw(jigsaw)] : [])
    }
}
