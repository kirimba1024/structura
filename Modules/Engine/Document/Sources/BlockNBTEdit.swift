import Formats
import Foundation
import Voxel
import WorldModel

package final class BlockNBTEdit: Sendable {
    package let proposal: EditProposal

    package static func emptyContainer(for state: BlockState, at point: BlockPosition) -> BlockEntity? {
        let id = BlockEntityType.id(for: state)
        guard InventoryEditing.containsInventory(.compound(["id": .string(id)])) else { return nil }
        return BlockEntity(position: point, data: .compound(["id": .string(id), "Items": .list(type: 10, [])])).moved(to: point)
    }

    static func validateIdentity(in data: NBT, from original: NBT) throws {
        guard data["id"] == original["id"] else {
            throw WorldError.invalid("Keep the block-entity id unchanged; use a block operation to change its type")
        }
    }

    package init(
        original: BlockClipboard, point: BlockPosition, text: String, baseline: String?, remove: Bool,
        state: BlockState? = nil, baselineState: BlockState? = nil, catalog: Result<BlockCatalog, Error>? = nil, check: () throws -> Void = {}
    ) throws {
        guard let currentState = original.state(.zero), baselineState == nil || currentState == baselineState else {
            throw WorldError.invalid("This block changed. Cancel this operation and inspect the current block before applying.")
        }
        let state = state ?? currentState
        let object = original.objects.first ?? Self.emptyContainer(for: currentState, at: .zero)
        guard state.name == currentState.name || object == nil else {
            throw WorldError.invalid("Use Edit a copy to change the type of a block with stored data")
        }
        if let baseline, !baseline.isEmpty, let object {
            let current = object.moved(to: point).data
            let expected = try SNBT.decode(baseline, check: check).preservingEmptyListTypes(from: current)
            guard current == expected else {
                throw WorldError.invalid("This block's NBT changed. Cancel this operation and inspect the current block before applying.")
            }
        }
        var objects: [BlockEntity] = []
        if !remove, let object {
            let data = try SNBT.decode(text, check: check).preservingEmptyListTypes(from: object.data)
            try Self.validateIdentity(in: data, from: object.data)
            objects = [BlockEntity(position: object.position, data: data).moved(to: object.position)]
        } else if object == nil, !text.isEmpty || baseline?.isEmpty == false {
            throw WorldError.invalid("The block entity is no longer present")
        }
        _ = try IndividualTemplate(kind: .block, state: state, text: "", dataVersion: original.dataVersion).clipboard(catalog: catalog)
        let result = BlockClipboard(
            dataVersion: original.dataVersion, size: original.size, palette: [state], indices: [0], objects: objects)
        let label = state != currentState ? "Edit block properties" : remove ? "Clear NBT" : "Edit NBT"
        proposal = .edit(RegionEdit(selection: BlockSelection(point, point), pasting: result), label: label)
    }
}
