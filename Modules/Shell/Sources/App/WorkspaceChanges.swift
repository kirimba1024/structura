import DataEditing
import Editing
import PixelUI
import WorldModel
import SwiftUI

@MainActor enum WorkspaceChange: @MainActor Identifiable {
    enum ID: Hashable {
        case document(ObjectIdentifier),player(ObjectIdentifier,URL,String),template(UUID)
    }
    case document(DocumentSession,EditingSession),player(DocumentSession,PlayerData),template(IndividualDraft)

    var id: ID {
        switch self {
        case .document(_,let editing): .document(ObjectIdentifier(editing))
        case .player(let session,let player): .player(ObjectIdentifier(session),player.file,player.id)
        case .template(let draft): .template(draft.id)
        }
    }
    var title: String {
        switch self {
        case .document(let session,_): session.documentContextTitle
        case .player(_,let player): "Player · "+player.name
        case .template(let draft): "Template · "+draft.name
        }
    }
    var detail: String {
        switch self {
        case .document(_,let editing):
            editing.objectModel.drafts.isDirty ? "Unapplied object fields" : "Unsaved document"
        case .player(_,let player): "Unsaved profile · "+player.world.lastPathComponent+" / "+player.file.lastPathComponent
        case .template(let draft): draft.value.kind.rawValue+" · No saved file · "+draft.source
        }
    }

    @discardableResult func review(in session: DocumentSession) -> Task<Void,Never>? {
        let root = session.applicationRoot,current = root.workshop.activeEditor ?? root
        guard current.canReviewNBTDrafts,current.dataAcceptanceID == nil,!root.workshop.busy,
              root.application.pendingChanges.contains(where: { $0.id == id }) else { return nil }
        switch self {
        case .document(let owner,let editing):
            guard owner.editing === editing else { return nil }
            if owner.isWorkshop { root.workshop.resume(owner) }
            else { root.workshop.activeEditor?.showWorld(); owner.showScene() }
            if editing.objectModel.drafts.isDirty { owner.reviewNBTDrafts() }
        case .player(let owner,let player):
            if owner.isWorkshop { root.workshop.resume(owner) }
            else { root.workshop.activeEditor?.showWorld() }
            return owner.reviewPlayerDraft(player.id,expectedSheet: nil)
        case .template(let draft):
            if current.toolWorkspace != .individual { current.openIndividual(useSelection: false) }
            current.individual.resume(draft,in: current)
        }
        return nil
    }
}

extension AppSession {
    var pendingChanges: [WorkspaceChange] {
        documentSessions.flatMap { session in
            let document = session.editing.flatMap { $0.hasUnsavedChanges ? WorkspaceChange.document(session,$0) : nil }
            return (document.map { [$0] } ?? [])+session.players.pendingProfiles.map { WorkspaceChange.player(session,$0) }
        }+individual.modifiedDrafts.map(WorkspaceChange.template)
    }
}

struct WorkspaceDraftMenu: View {
    let session: DocumentSession
    @Bindable private var workshop: StructureWorkshop
    @ObservedObject private var players: PlayerSession
    @ObservedObject private var copyPlayers: PlayerSession

    init(session: DocumentSession) {
        self.session = session.applicationRoot; workshop = session.workshop
        players = session.applicationRoot.players
        copyPlayers = session.workshop.editor?.players ?? session.applicationRoot.players
    }

    var body: some View {
        let pending = session.application.pendingChanges
        Menu {
            ForEach(pending) { change in
                Button(change.title+" · "+change.detail) { change.review(in: session) }
                    .disabled(!(workshop.activeEditor ?? session).canReviewNBTDrafts || (workshop.activeEditor ?? session).dataAcceptanceID != nil)
            }
            ForEach(Array(workshop.retainedEditors.filter { $0.editing?.hasUnsavedChanges != true }.enumerated()),id: \.offset) { _,draft in
                Button("Edit "+draft.documentContextTitle+" · "+(draft.structureProvenance?.target ?? "Draft")) { workshop.resume(draft) }
            }
            if let editor = workshop.editor {
                if !pending.isEmpty { Divider() }
                Text(editor.documentContextTitle)
                if workshop.active {
                    Button(session.returnDocumentTitle) { editor.showWorld() }
                    Button(session.editing?.structure == nil ? "Place in world" : "Place in document") {
                        Task {
                            guard workshop.editor === editor else { return }
                            do { try await workshop.placeInDocument() }
                            catch { session.issues.report(error.localizedDescription) }
                        }
                    }.disabled(session.editing == nil || editor.editing == nil || session.editing?.preview != nil || editor.editing?.busy == true || session.editing?.busy == true)
                        .hoverHint("Choose a position in the destination, inspect the copy, then Apply")
                } else { Button("Edit copy") { if workshop.editor === editor { workshop.resume() } } }
                Button("Close draft") { Task { if workshop.editor === editor { await workshop.close() } } }
            }
        } label: {
            Image(systemName: "cube.box").frame(width: Appearance.controlHeight,height: Appearance.controlHeight)
                .overlay(alignment: .topTrailing) {
                    if !pending.isEmpty {
                        Text(pending.count > 99 ? "99+" : String(pending.count)).font(.system(size: 9,weight: .semibold)).monospacedDigit()
                            .foregroundStyle(Appearance.paper).padding(1).background(Appearance.accent)
                    }
                }
        }.foregroundStyle(workshop.active || !pending.isEmpty ? Appearance.accent : Appearance.ink)
            .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: Appearance.controlHeight,height: Appearance.controlHeight)
            .disabled(workshop.busy || pending.isEmpty && workshop.editor == nil)
            .hoverHint(pending.isEmpty ? "Structure draft\nReturn, edit the copy or place it in the destination." : "Pending changes\nOpen an owner to review its changes without applying or saving them.\n"+pending.map { $0.title+" · "+$0.detail }.joined(separator: "\n"))
            .accessibilityLabel(pending.isEmpty ? "Structure draft" : "Pending changes · \(pending.count)")
    }
}
