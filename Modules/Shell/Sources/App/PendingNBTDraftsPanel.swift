import DataEditing
import PixelUI
import Voxel
import Meshing
import Document
import SwiftUI

extension DocumentSession {
    var canReviewNBTDrafts: Bool {
        guard canNavigateWorkspace,let editing else { return false }
        return !editing.busy && !editing.fileBusy && editing.preview == nil && !editing.brushModel.strokeActive && !entityTransform.hasPlayerPreview
    }

    func reviewNBTDrafts() {
        guard canReviewNBTDrafts else { return }
        releaseInput()
        sheet = .drafts
    }

    func reviewNBTDraft(_ draft: NBTDraftSession.Draft) {
        guard canReviewNBTDrafts,let editing,
              editing.objectModel.drafts.pending.contains(where: { $0.id == draft.id }) else { return }
        if editing.virtualStructure != nil { editing.clear() }
        switch draft.target {
        case .block(let point):
            editing.selectionModel.pickingCorner = nil
            editing.choose(point,extending: false)
            openDataEditor()
        case .entities(let request):
            if let entity = request.entity { editing.select(entity) }
            else { editing.select(request.selection) }
            editing.selectionModel.shape = request.shape
            editing.selectionModel.thickness = request.thickness
            editing.selectedCells = request.cells
            openDataEditor(entities: true)
        }
    }
}

struct PendingNBTDraftsPanel: View {
    let session: DocumentSession
    @Bindable var drafts: NBTDraftSession
    @Environment(\.dismiss) private var dismiss
    @State private var discarding: NBTDraftSession.Draft?
    @State private var message = ""

    var body: some View {
        VStack(alignment: .leading,spacing: 12) {
            Text("NBT drafts · \(drafts.dirtyCount)").font(Appearance.title)
            PanelNote(message.isEmpty ? "These edits are waiting at their original targets. Review a draft, then Preview NBT and Apply. Apply or discard every draft before saving." : message)
            ScrollView {
                VStack(alignment: .leading,spacing: 12) {
                    ForEach(drafts.pending) { draft in
                        HStack(spacing: 8) {
                            Text(label(draft)).font(Appearance.body).textSelection(.enabled)
                            Spacer(minLength: 8)
                            Button("Review") { session.reviewNBTDraft(draft) }.disabled(!session.canReviewNBTDrafts)
                            Button("Discard…") { discarding = draft }.disabled(!session.canReviewNBTDrafts)
                        }
                    }
                    if drafts.pending.isEmpty { PanelNote("No pending NBT drafts. You can save the document.") }
                }
            }.frame(maxHeight: .infinity)
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.padding(20).frame(width: 560,height: 320).font(Appearance.body).foregroundStyle(Appearance.ink).background(Appearance.paper)
            .confirmationDialog("Discard this NBT draft?",isPresented: Binding(get: { discarding != nil },set: { if !$0 { discarding = nil } }),titleVisibility: .visible) {
                Button("Discard draft",role: .destructive) {
                    if let discarding { message = drafts.discard(discarding) ? "" : "This draft changed while confirmation was open. Your new text and inventory input were kept. Review it before discarding." }
                    discarding = nil
                }
            } message: {
                Text(discarding.map(label) ?? "")
            }
    }

    private func label(_ draft: NBTDraftSession.Draft) -> String {
        switch draft.target {
        case .block(let point): return "Block · \(point.x), \(point.y), \(point.z)"
        case .entities(let request):
            let point = request.selection.lower
            if let entity = request.entity { return ObjectNames.label(entity)+" · \(point.x), \(point.y), \(point.z)" }
            let upper = request.selection.upper
            return "Entities · \(point.x), \(point.y), \(point.z) → \(upper.x), \(upper.y), \(upper.z)"
        }
    }
}
