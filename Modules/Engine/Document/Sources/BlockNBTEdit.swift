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

    package init(original: BlockClipboard, point: BlockPosition, text: String, baseline: String?, remove: Bool, check: () throws -> Void = {}) throws {
        guard let object = original.objects.first ?? original.state(.zero).flatMap({ Self.emptyContainer(for: $0, at: .zero) }) else {
            throw WorldError.invalid("The block entity is no longer present")
        }
        if let baseline {
            let current = object.moved(to: point).data
            let expected = try SNBT.decode(baseline, check: check).preservingEmptyListTypes(from: current)
            guard current == expected else {
                throw WorldError.invalid("This block's NBT changed. Keep your draft, or inspect the block again with Reload before applying.")
            }
        }
        var objects: [BlockEntity] = []
        if !remove {
            let data = try SNBT.decode(text, check: check).preservingEmptyListTypes(from: object.data)
            guard data["id"] == object.data["id"] else {
                throw WorldError.invalid("Keep the block-entity id unchanged; use a block operation to change its type")
            }
            objects = [BlockEntity(position: object.position, data: data).moved(to: object.position)]
        }
        let result = BlockClipboard(
            dataVersion: original.dataVersion, size: original.size, palette: original.palette, indices: original.indices, objects: objects)
        proposal = .edit(RegionEdit(selection: BlockSelection(point, point), pasting: result), label: remove ? "Clear NBT" : "Edit NBT")
    }
}
