import Analysis
import DataEditing
import Foundation
import Meshing
import Voxel

extension EditingSession {
    package var blockInventoryInput: InventoryInputSession? { cornerA.flatMap { objectModel.dataInput.current(.block($0))?.inventory } }

    package func acceptInventoryInput(for target: NBTEditInput.Target) async throws -> (text: String, baseline: String, draft: NBTEditInput.Snapshot) {
        guard let draft = objectModel.dataInput.current(target) else { throw CancellationError() }
        let current: @MainActor () -> String = { [weak self] in
            guard let self, !retired, objectModel.dataInput.current(target)?.id == draft.id else { return "" }
            switch target {
            case .block(let point): guard cornerA == point else { return "" }
            case .entities(let request): guard entityDataRequest == request else { return "" }
            }
            return objectModel.dataInput.current(target)?.text ?? ""
        }
        let accept: @MainActor (String) -> Void = { [weak self] value in
            guard let self, current() != "" else { return }
            objectModel.dataInput.update(target, to: value)
        }
        let prepared = try await NBTInputPreparation.prepare(
            current: current, tree: draft.tree, properties: draft.properties, inventory: draft.inventory, worker: files)
        try prepared.accept(current: current, update: accept)
        guard !retired, let accepted = objectModel.dataInput.current(target), accepted.id == draft.id, current().utf8.elementsEqual(accepted.text.utf8) else {
            throw CancellationError()
        }
        guard let snapshot = objectModel.dataInput.capture(target) else { throw CancellationError() }
        return (accepted.text, accepted.baseline, snapshot)
    }
}
