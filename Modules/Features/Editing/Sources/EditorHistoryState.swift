import DataEditing
import Document
import Foundation
import Voxel
import WorldModel

package struct EditorClipboardState: Equatable {
    let id: UUID
    let value: BlockClipboard?
    let origin: BlockPosition?
    let selection: SelectionRequest?
    package static func == (lhs: Self, rhs: Self) -> Bool { lhs.value == nil && rhs.value == nil || lhs.id == rhs.id }
    package var estimatedBytes: Int { value.map(editorClipboardBytes) ?? 0 }
}

package struct EditorPreviewState: Equatable {
    let id: UUID
    let proposal: EditProposal?
    let virtual: VirtualStructure?
    let draft: NBTDraftSession.Snapshot?
    let label: String?
    let transform: BlockTransformSession.HistoryState
    let generation: EditingGenerationModel.Snapshot?
    let replacement: ReplacementContext?
    package static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id && lhs.virtual?.id == rhs.virtual?.id && lhs.replacement == rhs.replacement
            && lhs.transform.isActive == rhs.transform.isActive && lhs.transform.isFailed == rhs.transform.isFailed
    }
    @MainActor package var estimatedBytes: Int {
        let content: Int
        switch proposal {
        case .placement(let plan): content = editorClipboardBytes(plan.clipboard)
        case .edit(let edit, _, _): content = editorEditBytes(edit)
        case .stamps(let plan): content = (plan.edits.map(editorEditBytes).max() ?? 0) + plan.edits.count * 1024
        case .entity(let plan): content = editorHistoryNBTBytes(plan.before.data) + editorHistoryNBTBytes(plan.after.data)
        case .entityGroup(let plan): content = (plan.before.entities + (plan.after?.entities ?? [])).reduce(0) { $0 + editorHistoryNBTBytes($1.data) }
        case .quarantineRemoval(let entry): content = entry.record.byteCount
        default: content = 512
        }
        return content + (virtual.map { editorClipboardBytes($0.value) } ?? 0) + transform.estimatedBytes
            + (draft.map { ($0.text.utf8.count + $0.baseline.utf8.count) * 2 } ?? 0) + (replacement?.estimatedBytes ?? 0)
    }
}

package func editorHistorySelectionBytes(_ value: EditingSelectionModel.Snapshot) -> Int {
    512 + (value.selected.cells?.count ?? 0) * 48
        + (value.selected.entity.map { editorHistoryNBTBytes($0.data) } ?? 0)
        + (value.selected.group?.entities.reduce(0) { $0 + editorHistoryNBTBytes($1.data) } ?? 0)
}

private func editorEditBytes(_ value: RegionEdit) -> Int {
    (value.clipboard.map(editorClipboardBytes) ?? 0) + (value.cells?.count ?? 0) * 48 + 512
}

package func editorHistoryNBTBytes(_ value: NBT) -> Int {
    switch value {
    case .bytes(let data): data.count
    case .ints(let values): values.count * 4
    case .longs(let values): values.count * 8
    case .string(let text): text.utf8.count * 2
    case .list(_, let values): values.reduce(32) { $0 + 32 + editorHistoryNBTBytes($1) }
    case .compound(let fields): fields.reduce(64) { $0 + $1.key.utf8.count * 2 + 64 + editorHistoryNBTBytes($1.value) }
    default: 16
    }
}

func editorClipboardBytes(_ value: BlockClipboard) -> Int {
    return value.indices.count * 4 + value.palette.count * 256
        + value.objects.reduce(0) { $0 + editorHistoryNBTBytes($1.data) }
        + (value.entities ?? []).reduce(0) { $0 + editorHistoryNBTBytes($1) }
}
