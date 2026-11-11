import Formats
import Foundation
import Voxel
import WorldModel

package struct InventoryItemCopy: Sendable {
    package let template: IndividualTemplate
    package let identifier: String
    package let path: [NBTPath.Component]
    package var pathText: String { NBTOutline.row(.compound([:]), path: path).pathText }

    package static func read(
        _ text: String, slot: Int, key: String, path: [NBTPath.Component], dataVersion: Int, baseline: NBT? = nil, check: () throws -> Void = {}
    ) throws -> Self {
        let document = try SNBT.decode(text, check: check)
        let containerPath = NBTPath(components: path)
        guard let container = containerPath.value(in: document) else { throw WorldError.invalid("This inventory no longer exists") }
        let entries = try InventoryEditing.items(container, key: key)
        guard let index = entries.firstIndex(where: { $0["Slot"]?.integer == slot }) else {
            throw WorldError.invalid("Choose an occupied slot to copy its item")
        }
        let original = baseline.flatMap { containerPath.value(in: $0) }?[key]?.items.first { $0["Slot"]?.integer == slot }
        let stored = try original.map { try entries[index].preservingEmptyListTypes(from: $0) } ?? entries[index]
        guard case .compound(var stack) = stored, let identifier = stack["id"]?.text,
            let count = ItemStackSchema.countTag(in: stored)?.integer
        else { throw WorldError.invalid("This item stack uses an unsupported schema; use typed NBT") }
        stack["Slot"] = nil
        try check()
        let entity = try EntityCreation(kind: .item, identifier: identifier, count: count).build(at: .zero, dataVersion: dataVersion)
        guard case .compound(var fields) = entity else { throw WorldError.invalid("Unable to create an item copy") }
        fields["Item"] = .compound(stack)
        let root = NBT.compound(fields)
        let template = IndividualTemplate(kind: .item, state: .air, text: try SNBT.encode(root), dataVersion: dataVersion, baseline: root)
        _ = try template.clipboard()
        try check()
        return Self(template: template, identifier: identifier, path: path + [.key(key), .index(index)])
    }
    package init(template: IndividualTemplate, identifier: String, path: [NBTPath.Component]) {
        self.template = template
        self.identifier = identifier
        self.path = path
    }
}
