import Formats
import Foundation
import WorldModel

package enum NBTEditing {
    package enum Scope: Equatable, Sendable { case all, blocks, entities }

    private enum Target {
        case block
        case entity(includingPassengers: Bool)
    }

    private struct Replacement {
        let path: NBTPath
        let value: NBT
        let targetsEntityIdentity: Bool

        init(path: String, literal: String, check: () throws -> Void) throws {
            self.path = try NBTPath(path)
            let root = try SNBT.decode("{Value:" + literal + "}", check: check)
            guard case .compound(let fields) = root, fields.count == 1, let value = fields["Value"],
                value.tag <= 8 || value.tag == 11 || value.tag == 12
            else { throw WorldError.invalid("Enter exactly one typed scalar or array value") }
            self.value = value

            var entityPath = self.path.components[...]
            while entityPath.first == .key("Passengers"), case .index? = entityPath.dropFirst().first {
                entityPath = entityPath.dropFirst(2)
            }
            switch entityPath.first {
            case .key("UUID"), .key("UUIDMost"), .key("UUIDLeast"): targetsEntityIdentity = true
            default: targetsEntityIdentity = false
            }
        }

        func apply(_ node: NBT, target: Target, count: inout Int, check: () throws -> Void) throws -> NBT {
            try check()
            var result = node
            if let original = path.value(in: node) {
                result = try path.replacing(in: node, with: value)
                switch target {
                case .block: try BlockNBTEdit.validateIdentity(in: result, from: node)
                case .entity:
                    guard !targetsEntityIdentity || original == value else { throw WorldError.invalid("Keep the entity UUID unchanged") }
                }
                count += 1
            }
            if case .entity(includingPassengers: true) = target, case .compound(var fields) = result, let children = fields["Passengers"] {
                fields["Passengers"] = .list(
                    type: 10, try children.compounds("Passengers").map { try apply($0, target: target, count: &count, check: check) })
                result = .compound(fields)
            }
            return result
        }
    }

    package static func replacingEntities(_ roots: [NBT], path: String, literal: String, includingPassengers: Bool, check: @Sendable () throws -> Void = {})
        throws -> [NBT]
    {
        let replacement = try Replacement(path: path, literal: literal, check: check)
        var count = 0
        let result = try roots.map { try replacement.apply($0, target: .entity(includingPassengers: includingPassengers), count: &count, check: check) }
        guard count > 0 else { throw WorldError.invalid("No selected object has this NBT path") }
        return result
    }

    package static func replacing(
        _ value: BlockClipboard, path: String, literal: String, scope: Scope = .all, includingPassengers: Bool = true, check: @Sendable () throws -> Void = {}
    ) throws -> BlockClipboard {
        try check()
        let replacement = try Replacement(path: path, literal: literal, check: check)
        var count = 0
        let objects =
            scope == .entities
            ? value.objects
            : try value.objects.map {
                let data = try replacement.apply($0.data, target: .block, count: &count, check: check)
                return BlockEntity(position: $0.position, data: data).moved(to: $0.position)
            }
        let entities =
            scope == .blocks
            ? value.entities
            : try value.entities?.map { try replacement.apply($0, target: .entity(includingPassengers: includingPassengers), count: &count, check: check) }
        guard count > 0 else { throw WorldError.invalid("No selected object has this NBT path") }
        let result = BlockClipboard(
            dataVersion: value.dataVersion, size: value.size, palette: value.palette, indices: value.indices, objects: objects, entities: entities,
            entityScope: value.anchorScope)
        try result.validate()
        return result
    }
}
