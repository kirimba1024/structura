import DataEditing
import Document
import Foundation
import WorldModel

extension EditingSession {
    package var isolationCopyDraft: NBTEditInput.Snapshot? {
        guard let request = selectionRequest else { return nil }
        if request.entity != nil { return objectModel.dataInput.capture(.entities(request)) }
        guard request.selection.volume == 1 else { return nil }
        return objectModel.dataInput.capture(.block(request.selection.lower))
    }

    package var isolationCopyUnavailable: String? {
        if let request = selectionRequest, request.entity == nil,
            request.selection.volume > 1 && objectModel.dataInput.capture(.block(request.selection.lower))?.isDirty == true
                || objectModel.dataInput.capture(.entities(request))?.isDirty == true
        {
            return "Finish the current data edit before isolating this region."
        }
        guard let preview else { return nil }
        guard let draft = isolationCopyDraft, let pending = previewDataInput, pending.id == draft.id,
            matchesIsolationCopyDraft(pending), canApplyPreview
        else {
            return "Update or finish the current preview before opening the selection in Isolate."
        }
        switch preview {
        case .entity where selectedEntity != nil: return nil
        case .edit(let edit, _, _)
        where selectedEntity == nil && (edit.clipboard?.objects.isEmpty == false || draft.blockState != draft.baselineState && draft.text.isEmpty): return nil
        default: return "Finish or cancel the data removal before opening the selection in Isolate."
        }
    }

    package func matchesIsolationCopyDraft(_ expected: NBTEditInput.Snapshot?) -> Bool {
        let current = isolationCopyDraft
        guard let expected else { return current?.hasCapturedChanges != true }
        guard let current else { return !expected.hasCapturedChanges }
        if !expected.hasCapturedChanges, !current.hasCapturedChanges { return true }
        return objectModel.dataInput.matches(expected)
    }

    package func readIsolationCopy(_ request: SelectionRequest) async throws -> (
        value: BlockClipboard, draft: NBTEditInput.Snapshot?, dependencies: DocumentDependencies
    ) {
        guard selectionRequest == request, isolationCopyUnavailable == nil else {
            throw WorldError.invalid(isolationCopyUnavailable ?? "The selection changed. Open the current selection in Isolate.")
        }
        let input: (text: String, baseline: String, draft: NBTEditInput.Snapshot)?
        if let draft = isolationCopyDraft, draft.hasCapturedChanges { input = try await acceptInventoryInput(for: draft.target) } else { input = nil }
        let captured = try await document.readSelection(request, includingEntities: request.isEntityTarget || request.selection.volume > 1)
        let value: BlockClipboard
        if let input, !(input.text.isEmpty && input.baseline.isEmpty) || input.draft.blockState != input.draft.baselineState {
            let text = input.text
            let baseline = input.baseline
            value = try await files.runCancellable { check in
                try ObjectDataCopy.build(
                    original: captured.value, request: request, text: text, baseline: baseline,
                    state: input.draft.blockState, baselineState: input.draft.baselineState, check: check)
            }
        } else {
            value = captured.value
        }
        try Task.checkCancellation()
        guard !retired, selectionRequest == request, await document.matches(captured.dependencies, in: request.dependencyBounds),
            matchesIsolationCopyDraft(input?.draft)
        else { throw WorldError.invalid("The source data changed. Open the selection in Isolate again.") }
        return (value, input?.draft, captured.dependencies)
    }
}
