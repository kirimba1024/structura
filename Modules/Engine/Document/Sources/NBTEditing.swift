import Formats
import Foundation
import WorldModel

package enum NBTEditing {
    package static func replacing(
        _ value: BlockClipboard, path: String, literal: String, includingPassengers: Bool = true, check: @Sendable () throws -> Void = {}
    ) throws -> BlockClipboard {
        try check()
        let path = try NBTPath(path)
        let root = try SNBT.decode("{Value:" + literal + "}")
        guard let replacement = root["Value"], replacement.tag <= 8 || replacement.tag == 11 || replacement.tag == 12 else {
            throw WorldError.invalid("Choose a typed scalar or array value")
        }
        var count = 0
        func replace(_ node: NBT) throws -> NBT {
            try check()
            var result = node
            if path.value(in: node) != nil {
                result = try path.replacing(in: result, with: replacement)
                count += 1
            }
            if includingPassengers, case .compound(var fields) = result, let passengers = fields["Passengers"] {
                fields["Passengers"] = .list(type: 10, try passengers.compounds("Passengers").map(replace))
                result = .compound(fields)
            }
            return result
        }
        let objects = try value.objects.map { BlockEntity(position: $0.position, data: try replace($0.data)).moved(to: $0.position) }
        let entities = try value.entities?.map(replace)
        guard count > 0 else { throw WorldError.invalid("No selected object has this NBT path") }
        let result = BlockClipboard(
            dataVersion: value.dataVersion, size: value.size, palette: value.palette, indices: value.indices, objects: objects, entities: entities,
            entityScope: value.anchorScope)
        try result.validate()
        return result
    }
}
