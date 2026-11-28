import DataEditing
import Document
import Editing
import Meshing
import PixelUI
import SwiftUI
import Voxel

extension DocumentSession {
    var canReviewChanges: Bool { canNavigateWorkspace && sheet != .exit }

    var canReviewNBTDrafts: Bool {
        guard canNavigateWorkspace, let editing else { return false }
        return !editing.busy && !editing.fileBusy && editing.preview == nil && !editing.brushModel.strokeActive && !entityTransform.hasPlayerPreview
    }

    func reviewNBTDrafts() {
        guard canReviewChanges else { return }
        releaseInput()
        sheet = .drafts
    }

    func reviewNBTDraft(_ draft: NBTDraftSession.Snapshot) {
        guard canReviewNBTDrafts, let editing,
            editing.objectModel.drafts.pending.contains(where: { $0.id == draft.id })
        else { return }
        if editing.virtualStructure != nil { editing.clear() }
        switch draft.target {
        case .block(let point):
            editing.selectionModel.pickingCorner = nil
            editing.choose(point, extending: false)
            openDataEditor()
        case .entities(let request):
            if let group = request.group {
                editing.selectionModel.selected = EditingSelectionState(group: group)
            } else if let entity = request.entity {
                editing.select(entity)
            } else {
                editing.select(request.selection)
            }
            editing.selectionModel.shape = request.shape
            editing.selectionModel.thickness = request.thickness
            editing.selectedCells = request.cells
            openDataEditor(entities: true)
        }
    }

    @discardableResult func reviewPlayerDraft(_ id: String, expectedSheet: WorkspaceSheet? = .drafts) -> Task<Void, Never>? {
        guard sheet == expectedSheet, canReviewNBTDrafts, let editing, !players.busy, players.profilesForSaveAll.contains(where: { $0.id == id }) else {
            return nil
        }
        let scope = players.scopeID
        let navigation = workspaceRevision
        return Task {
            guard sheet == expectedSheet, workspaceRevision == navigation else { return }
            guard await players.choose(id), self.editing === editing, players.scopeID == scope,
                canReviewNBTDrafts, sheet == expectedSheet, workspaceRevision == navigation
            else { return }
            openPlayerDataEditor()
        }
    }
}

struct PendingNBTDraftsPanel: View {
    let session: DocumentSession
    @Bindable var drafts: NBTDraftSession
    @ObservedObject private var players: PlayerSession
    @Environment(\.dismiss) private var dismiss
    @State private var discarding: NBTDraftSession.Snapshot?
    @State private var message = ""

    init(session: DocumentSession, drafts: NBTDraftSession) {
        self.session = session
        self.drafts = drafts
        players = session.players
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Review changes · \(drafts.dirtyCount+players.dirtyCount)").font(Appearance.title)
                .hoverHint(
                    "Review changes\nApply or discard each object's fields before saving the document. Save player writes that profile. Previews wait for Apply or Cancel."
                )
            if !message.isEmpty { PanelNote(message) }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let editing = session.editing {
                        HStack {
                            Text(editing.structure == nil ? "World" : "Structure").font(Appearance.body)
                            Spacer()
                            Text(editing.statusModel.isDirty || editing.isNewStructure ? "Unsaved accepted edits" : "Accepted edits saved").font(
                                Appearance.note)
                        }
                        IconActionButton(
                            EditorCommand.save.symbol, title: EditorCommand.save.title(in: editing),
                            detail:
                                "Write this document's accepted edits. Pending object input must be reviewed and applied or discarded first; saved player profiles remain separate.",
                            enabled: canSaveDocument
                        ) { EditorCommand.save.perform(in: editing) }.frame(width: Appearance.controlHeight)
                        if editing.preview != nil || session.entityTransform.hasPlayerPreview {
                            PanelNote("A preview is waiting for Apply or Cancel in the scene.")
                        }
                    }
                    ForEach(drafts.pending) { draft in
                        HStack(spacing: 8) {
                            Text(label(draft)).font(Appearance.body).textSelection(.enabled)
                            Spacer(minLength: 8)
                            IconActionButton(
                                "square.and.pencil", title: "Review object changes",
                                detail: "Open " + label(draft) + " with its pending fields and inventory. Opening it does not apply or save the input.",
                                enabled: session.canReviewNBTDrafts
                            ) { session.reviewNBTDraft(draft) }.frame(width: Appearance.controlHeight)
                            IconActionButton(
                                "trash", title: "Discard object input",
                                detail: "Confirm discarding only " + label(draft) + " pending fields and inventory. Accepted document edits stay unchanged.",
                                enabled: session.canReviewNBTDrafts
                            ) { discarding = draft }.frame(width: Appearance.controlHeight)
                        }
                    }
                    ForEach(players.profilesForSaveAll, id: \.id) { player in
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Player · " + player.name).font(Appearance.body)
                                Text(player.file.lastPathComponent).font(Appearance.note).textSelection(.enabled)
                                if let restriction = playerSaveRestriction(for: player) { PanelNote(restriction) }
                            }
                            Spacer(minLength: 8)
                            IconActionButton(
                                "square.and.pencil", title: "Review player changes",
                                detail: "Open " + player.name + " and its pending profile input. Reviewing does not write the profile or the document.",
                                enabled: session.canReviewNBTDrafts && !players.busy
                            ) { session.reviewPlayerDraft(player.id) }.frame(width: Appearance.controlHeight)
                        }
                    }
                    if drafts.pending.isEmpty && players.profilesForSaveAll.isEmpty { PanelNote("No pending object input or unsaved player profiles.") }
                }
            }.frame(maxHeight: .infinity)
            PixelActionGroup {
                IconActionButton("checkmark", title: "Done", detail: "Close this review. All remaining pending object and profile input is kept.") { dismiss() }
                    .frame(width: Appearance.controlHeight).keyboardShortcut(.defaultAction)
            }
        }.padding(20).frame(width: 560, height: 320).font(Appearance.body).foregroundStyle(Appearance.ink).background(Appearance.paper)
            .confirmationDialog(
                "Discard this NBT draft?", isPresented: Binding(get: { discarding != nil }, set: { if !$0 { discarding = nil } }), titleVisibility: .visible
            ) {
                Button("Discard draft", role: .destructive) {
                    if let discarding {
                        message =
                            drafts.discard(discarding)
                            ? "" : "This draft changed while confirmation was open. Your new text and inventory input were kept. Review it before discarding."
                    }
                    discarding = nil
                }
            } message: {
                Text(discarding.map(label) ?? "")
            }
    }

    private var canSaveDocument: Bool {
        !session.dataWork.accepting && session.canReviewNBTDrafts && EditorCommand.save.enabled(in: session.editing)
    }

    private func label(_ draft: NBTDraftSession.Snapshot) -> String {
        switch draft.target {
        case .block(let point): return "Block · \(point.x), \(point.y), \(point.z)"
        case .entities(let request):
            let point = request.selection.lower
            if let group = request.group { return "\(group.entities.count) selected entities" }
            if let entity = request.entity { return ObjectNames.label(entity) + " · \(point.x), \(point.y), \(point.z)" }
            let upper = request.selection.upper
            return "Entities · \(point.x), \(point.y), \(point.z) → \(upper.x), \(upper.y), \(upper.z)"
        }
    }
}
