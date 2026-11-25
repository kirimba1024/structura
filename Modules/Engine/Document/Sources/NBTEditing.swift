import Formats
import Foundation
import WorldModel

package enum NBTEditing {
    package static func replacing(
        _ value: BlockClipboard, path: String, literal: String, includingPassengers: Bool = true, check: @Sendable () throws -> Void = {}
    ) throws -> BlockClipboard {
        try check()
        let path = try NBTPath(path)
        let root = try SNBT.decode("{Value:" + literal + "}", check: check)
        guard case .compound(let fields) = root, fields.count == 1, let replacement = fields["Value"],
            replacement.tag <= 8 || replacement.tag == 11 || replacement.tag == 12
        else {
            throw WorldError.invalid("Enter exactly one typed scalar or array value")
        }
        var count = 0
        func replace(_ node: NBT) throws -> NBT {
            try check()
            var result = node
            if path.value(in: node) != nil {
                result = try path.replacing(in: result, with: replacement)
                count += 1
            }
            return result
        }
        func replaceEntity(_ node: NBT) throws -> NBT {
            var result = try replace(node)
            if includingPassengers, case .compound(var fields) = result, let passengers = fields["Passengers"] {
                fields["Passengers"] = .list(type: 10, try passengers.compounds("Passengers").map(replaceEntity))
                result = .compound(fields)
            }
            return result
        }
        let objects = try value.objects.map { BlockEntity(position: $0.position, data: try replace($0.data)).moved(to: $0.position) }
        let entities = try value.entities?.map(replaceEntity)
        guard count > 0 else { throw WorldError.invalid("No selected object has this NBT path") }
        let result = BlockClipboard(
            dataVersion: value.dataVersion, size: value.size, palette: value.palette, indices: value.indices, objects: objects, entities: entities,
            entityScope: value.anchorScope)
        try result.validate()
        return result
    }
}
