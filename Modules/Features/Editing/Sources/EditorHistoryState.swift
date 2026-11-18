import DataEditing
import Document
import Foundation
import Voxel
import WorldModel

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

}

package func editorHistorySelectionBytes(_ value: EditingSelectionModel.Snapshot) -> Int {
    512 + (value.selected.cells?.count ?? 0) * 48
        + (value.selected.entity.map { editorHistoryNBTBytes($0.data) } ?? 0)
        + (value.selected.group?.entities.reduce(0) { $0 + editorHistoryNBTBytes($1.data) } ?? 0)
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
