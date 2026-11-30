import DataEditing
import Editing
import Jigsaw
import PixelUI
import SwiftUI
import WorldModel

@MainActor enum WorkspaceChange: @MainActor Identifiable {
    enum ID: Hashable {
        case document(ObjectIdentifier)
        case player(ObjectIdentifier, URL, String)
    }
    case document(DocumentSession, EditingSession)
    case player(DocumentSession, PlayerData)

    var id: ID {
        switch self {
        case .document(_, let editing): .document(ObjectIdentifier(editing))
        case .player(let session, let player): .player(ObjectIdentifier(session), player.file, player.id)
        }
    }
    var title: String {
        switch self {
        case .document(let session, _): session.documentContextTitle
        case .player(_, let player): "Player · " + player.name
        }
    }
    var detail: String {
        switch self {
        case .document(_, let editing):
            editing.currentChange?.isApplying == true ? "Applying changes…" : "Unsaved document"
        case .player(let session, let player):
            (session.players.chosen == player.id && session.players.hasUnacceptedInput ? "Unapplied player changes" : "Unsaved player data")
                + " · " + player.world.lastPathComponent
        }
    }

}

extension AppSession {
    var pendingChanges: [WorkspaceChange] {
        documentSessions.filter { !$0.isJigsawWorkspace }.flatMap { session in
            let document = session.editing.flatMap { editing -> WorkspaceChange? in
                let change = editing.currentChange
                let pending = change?.isApplying == true || (change?.acceptedRevision ?? 0) > editing.documentRevision
                return editing.hasUnsavedChanges || pending ? .document(session, editing) : nil
            }
            return (document.map { [$0] } ?? []) + session.players.profilesForSaveAll.map { WorkspaceChange.player(session, $0) }
        }
    }
}
