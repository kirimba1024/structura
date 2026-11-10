import DataEditing
import Document
import Foundation
import WorldModel

extension EditingSession {
    package var isolationCopyDraft: NBTDraftSession.Draft? {
        guard let request = selectionRequest else { return nil }
        if request.entity != nil { return objectModel.drafts.current(.entities(request)) }
        guard request.selection.volume == 1 else { return nil }
        return objectModel.drafts.current(.block(request.selection.lower))
    }

    package var isolationCopyUnavailable: String? {
        if let request = selectionRequest, request.entity == nil,
            request.selection.volume > 1 && objectModel.drafts.current(.block(request.selection.lower))?.isDirty == true
                || objectModel.drafts.current(.entities(request))?.isDirty == true
        {
            return "Finish the pending data edit before copying this region. Your independent Isolate room remains available."
        }
        guard let preview else { return nil }
        guard let draft = isolationCopyDraft, let pending = pendingNBTDraft, pending.id == draft.id,
            matchesIsolationCopyDraft(pending), canApplyPreview
        else {
            return "Update or finish the current preview before copying. Your independent Isolate room remains available."
        }
        switch preview {
        case .entity where selectedEntity != nil: return nil
        case .edit(let edit, _, _) where selectedEntity == nil && edit.clipboard?.objects.isEmpty == false: return nil
        default: return "Finish or cancel the data removal before copying. Your independent Isolate room remains available."
        }
    }

    package func matchesIsolationCopyDraft(_ expected: NBTDraftSession.Draft?) -> Bool {
        let current = isolationCopyDraft
        guard let expected else { return current?.hasCapturedChanges != true }
        guard let current else { return !expected.hasCapturedChanges }
        if !expected.hasCapturedChanges, !current.hasCapturedChanges { return true }
        return current.id == expected.id && current.target == expected.target && current.baseline == expected.baseline && current.text == expected.text
            && current.inputSnapshot == expected.inputSnapshot && current.propertySnapshot == expected.propertySnapshot
    }

    package func readIsolationCopy(_ request: SelectionRequest) async throws -> (value: BlockClipboard, draft: NBTDraftSession.Draft?) {
        guard selectionRequest == request, isolationCopyUnavailable == nil else {
            throw WorldError.invalid(isolationCopyUnavailable ?? "The selection changed; copy it again")
        }
        let input: (text: String, baseline: String, draft: NBTDraftSession.Draft)?
        if let draft = isolationCopyDraft, draft.hasCapturedChanges { input = try await acceptInventoryInput(for: draft.target) } else { input = nil }
        let captured = try await document.readSelection(request)
        let value: BlockClipboard
        if let input, !(input.text.isEmpty && input.baseline.isEmpty) {
            let text = input.text
            let baseline = input.baseline
            value = try await files.runCancellable { check in
                try ObjectDataCopy.build(original: captured.value, request: request, text: text, baseline: baseline, check: check)
            }
        } else {
            value = request.entity == nil && request.selection.volume == 1 ? captured.value.withoutEntities : captured.value
        }
        try Task.checkCancellation()
        guard !retired, selectionRequest == request, await document.revision == captured.revision,
            matchesIsolationCopyDraft(input?.draft)
        else { throw WorldError.invalid("The source data changed. Copy to Isolate again to include the latest input.") }
        return (value, input?.draft)
    }
}
