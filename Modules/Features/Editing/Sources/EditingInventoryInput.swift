import Analysis
import DataEditing
import Voxel
import Meshing
import Foundation

extension EditingSession {
    package var blockInventoryInput: InventoryInputSession? { cornerA.flatMap { objectModel.drafts.current(.block($0))?.inventory } }

    package func acceptInventoryInput(for target: NBTDraftSession.Target) async throws -> (text: String,baseline: String,draft: NBTDraftSession.Draft) {
        guard let draft = objectModel.drafts.current(target) else { throw CancellationError() }
        let current: @MainActor () -> String = { [weak self] in
            guard let self,!retired,objectModel.drafts.current(target)?.id == draft.id else { return "" }
            switch target {
            case .block(let point): guard cornerA == point else { return "" }
            case .entities(let request): guard selectionRequest == request else { return "" }
            }
            return objectModel.drafts.current(target)?.text ?? ""
        }
        let accept: @MainActor (String) -> Void = { [weak self] value in
            guard let self,current() != "" else { return }
            switch target {
            case .block: objectModel.objectNBT = value
            case .entities: objectModel.entitiesNBT = value
            }
        }
        try await draft.properties.acceptAll(current: current,accept: accept)
        try await draft.inventory.acceptAll(current: current,accept: accept)
        guard !retired,let accepted = objectModel.drafts.current(target),accepted.id == draft.id,current() == accepted.text else { throw CancellationError() }
        return (accepted.text,accepted.baseline,accepted)
    }
}
