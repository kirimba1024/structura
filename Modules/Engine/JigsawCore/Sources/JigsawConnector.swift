import Formats
import Foundation
import WorldModel

package struct JigsawConnector: Codable, Equatable, Sendable, Identifiable {
    package static let orientations = [
        "north_up", "south_up", "east_up", "west_up", "up_north", "up_south", "up_east", "up_west", "down_north", "down_south", "down_east", "down_west",
    ]
    package let point: BlockPosition
    package var orientation: String
    package var name: String
    package var target: String
    package var pool: String
    package var joint: String
    package var finalState: String
    package var selectionPriority: Int
    package var placementPriority: Int
    package var id: String { "\(point.x),\(point.y),\(point.z)" }

    package init(
        point: BlockPosition, orientation: String = "north_up", name: String = "minecraft:empty", target: String = "minecraft:empty",
        pool: String = "minecraft:empty", joint: String = "aligned", finalState: String = "minecraft:air", selectionPriority: Int = 0,
        placementPriority: Int = 0
    ) {
        self.point = point
        self.orientation = orientation
        self.name = name
        self.target = target
        self.pool = pool
        self.joint = joint
        self.finalState = finalState
        self.selectionPriority = selectionPriority
        self.placementPriority = placementPriority
    }

    package init(point: BlockPosition, state: BlockState, data: NBT?) throws {
        self.init(point: point, orientation: state.properties["orientation"] ?? "north_up")
        for key in ["name", "target", "pool", "joint", "final_state"] {
            if let value = data?[key], value.text == nil { throw WorldError.invalid("Jigsaw \(key) must be a string") }
        }
        name = data?["name"]?.text ?? name
        target = data?["target"]?.text ?? target
        pool = data?["pool"]?.text ?? pool
        joint = data?["joint"]?.text ?? (orientation.hasPrefix("up_") || orientation.hasPrefix("down_") ? "rollable" : "aligned")
        finalState = data?["final_state"]?.text ?? finalState
        for key in ["selection_priority", "placement_priority"] {
            if let value = data?[key], case .int = value {} else if data?[key] != nil { throw WorldError.invalid("Jigsaw \(key) must be an NBT int") }
        }
        selectionPriority = data?["selection_priority"]?.integer ?? 0
        placementPriority = data?["placement_priority"]?.integer ?? 0
    }

    package func validate() throws {
        guard Self.orientations.contains(orientation), ["aligned", "rollable"].contains(joint),
            Int32(exactly: selectionPriority) != nil, Int32(exactly: placementPriority) != nil
        else { throw WorldError.invalid("Invalid jigsaw orientation, joint or priority") }
        for value in [name, target, pool] { _ = try JigsawID.canonical(value) }
        let parsed = try BlockState(identifier: finalState)
        guard !parsed.isOmitted else { throw WorldError.invalid("Jigsaw final state cannot be omitted") }
        _ = try JigsawID.canonical(parsed.name)
        if parsed.name.hasPrefix("minecraft:") { _ = try BlockCatalog.resolve(finalState) }
    }

    package func block(preserving original: NBT? = nil) throws -> BlockClipboard {
        try validate()
        var fields: [String: NBT]
        if case .compound(let values)? = original {
            fields = values
        } else if original != nil {
            throw WorldError.invalid("Jigsaw block data must be a compound")
        } else {
            fields = [:]
        }
        fields["id"] = .string("minecraft:jigsaw")
        fields["name"] = .string(try JigsawID.canonical(name))
        fields["target"] = .string(try JigsawID.canonical(target))
        fields["pool"] = .string(try JigsawID.canonical(pool))
        fields["joint"] = .string(joint)
        fields["final_state"] = .string(finalState)
        fields["selection_priority"] = .int(Int32(selectionPriority))
        fields["placement_priority"] = .int(Int32(placementPriority))
        let object = BlockEntity(position: .zero, data: .compound(fields)).moved(to: .zero)
        return BlockClipboard(
            dataVersion: JigsawProfile.dataVersion, size: SIMD3(repeating: 1),
            palette: [BlockState(name: "minecraft:jigsaw", properties: ["orientation": orientation])],
            indices: [0], objects: [object])
    }

    package func matches(_ child: Self) -> Bool {
        guard let target = try? JigsawID.canonical(target), let name = try? JigsawID.canonical(child.name), target == name else { return false }
        let parent = orientation.split(separator: "_")
        let other = child.orientation.split(separator: "_")
        guard parent.count == 2, other.count == 2 else { return false }
        let opposites = ["north": "south", "south": "north", "east": "west", "west": "east", "up": "down", "down": "up"]
        return opposites[String(parent[0])] == String(other[0]) && (joint == "rollable" || parent[1] == other[1])
    }
}
