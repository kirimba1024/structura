import Analysis
import DataEditing
import Foundation
import Meshing
import Voxel

extension EditingSession {
    package var blockInventoryInput: InventoryInputSession? { cornerA.flatMap { objectModel.drafts.current(.block($0))?.inventory } }

    package func acceptInventoryInput(for target: NBTDraftSession.Target) async throws -> (text: String, baseline: String, draft: NBTDraftSession.Snapshot) {
        guard let draft = objectModel.drafts.current(target) else { throw CancellationError() }
        let current: @MainActor () -> String = { [weak self] in
            guard let self, !retired, objectModel.drafts.current(target)?.id == draft.id else { return "" }
            switch target {
            case .block(let point): guard cornerA == point else { return "" }
            case .entities(let request): guard selectionRequest == request else { return "" }
            }
            return objectModel.drafts.current(target)?.text ?? ""
        }
        let accept: @MainActor (String) -> Void = { [weak self] value in
            guard let self, current() != "" else { return }
            switch target {
            case .block: objectModel.objectNBT = value
            case .entities: objectModel.entitiesNBT = value
            }
        }
        try await draft.tree.acceptAll(worker: files, current: current, accept: accept)
        try await draft.properties.acceptAll(current: current, accept: accept)
        try await draft.inventory.acceptAll(current: current, accept: accept)
        guard !retired, let accepted = objectModel.drafts.current(target), accepted.id == draft.id, current().utf8.elementsEqual(accepted.text.utf8) else {
            throw CancellationError()
        }
        guard let snapshot = objectModel.drafts.capture(target) else { throw CancellationError() }
        return (accepted.text, accepted.baseline, snapshot)
    }
}
