import CryptoKit
import Foundation
import Minecraft
import WorldModel

package enum EntityTree {
    package static func roots(_ entities: [WorldEntity]) throws -> [NBT] {
        var descendants: [Data: Int] = [:]
        for entity in entities {
            for child in entity.data["Passengers"]?.items ?? [] {
                descendants[try digest(child), default: 0] += 1
            }
        }
        var result: [NBT] = []
        for entity in entities {
            let key = try digest(entity.data)
            if descendants[key, default: 0] > 0 { descendants[key]! -= 1 } else { result.append(entity.data) }
        }
        return result
    }

    package static func position(_ node: NBT, dataVersion: Int? = nil) throws -> SIMD3<Double> {
        let values = node["Pos"]?.items.compactMap(\.number) ?? []
        guard values.count == 3, values.allSatisfy({ $0.isFinite && abs($0) < WorldLimits.serializedMagnitudeExclusive }) else {
            throw WorldError.invalid("Invalid entity position")
        }
        let stored = SIMD3(values[0], values[1], values[2])
        return try EntityAttachment.read(node, dataVersion: dataVersion)?.position(fallback: stored) ?? stored
    }

    package static func block(_ node: NBT) throws -> BlockPosition {
        let p = try position(node)
        return BlockPosition(x: Int(floor(p.x)), y: Int(floor(p.y)), z: Int(floor(p.z)))
    }

    package static func difference(from before: [NBT], to after: [NBT]) throws -> (added: [NBT], removed: [NBT]) {
        func subtract(_ nodes: [NBT], _ excluded: [NBT]) throws -> [NBT] {
            var counts: [Data: Int] = [:]
            var result: [NBT] = []
            for node in excluded { counts[try digest(node), default: 0] += 1 }
            for node in nodes {
                let key = try digest(node)
                if counts[key, default: 0] > 0 { counts[key]! -= 1 } else { result.append(node) }
            }
            return result
        }
        return (try subtract(after, before), try subtract(before, after))
    }

    package static func translated(
        _ nodes: [NBT], by delta: SIMD3<Double>, copy: Bool = false, dataVersion: Int? = nil,
        scope: ObjectAnchors.Scope = .structure, destinationDimension: String? = nil
    ) throws -> [NBT] {
        try WorldEntity.validateRoots(nodes, dataVersion: dataVersion)
        let copying = try copy ? EntityCopy(nodes) : nil
        func move(_ node: NBT) throws -> NBT {
            guard case .compound(var fields) = node else { throw WorldError.invalid("Invalid entity compound") }
            let attachment = try EntityAttachment.read(node, dataVersion: dataVersion)
            if let attachment, attachment.anchor == nil {
                let anchored = try ObjectAnchors.settingOwnPosition(
                    in: node, to: BlockPosition.containing(position(node, dataVersion: dataVersion)), dataVersion: dataVersion)
                if case .compound(let values) = anchored { fields = values }
            }
            let movement = scope == .entity && attachment != nil ? delta.rounded(.toNearestOrAwayFromZero) : delta
            let p = try position(.compound(fields), dataVersion: dataVersion) + movement
            fields["Pos"] = .list(type: 6, [.double(p.x), .double(p.y), .double(p.z)])
            let anchored =
                scope == .entity && attachment == nil
                ? .compound(fields)
                : try ObjectAnchors.map(.compound(fields), dataVersion: dataVersion, scope: scope, destinationDimension: destinationDimension) { point in
                    let values = [Double(point.x) + movement.x, Double(point.y) + movement.y, Double(point.z) + movement.z]
                    guard values.allSatisfy({ $0.rounded() == $0 && abs($0) <= Double(WorldLimits.horizontal.upperBound) }) else {
                        throw WorldError.invalid("Entity anchor cannot be translated")
                    }
                    return BlockPosition(x: Int(values[0]), y: Int(values[1]), z: Int(values[2]))
                }
            if case .compound(let moved) = anchored { fields = moved }
            if let copying { fields = copying.fields(fields) }
            if let passengers = fields["Passengers"] { fields["Passengers"] = .list(type: 10, try passengers.compounds("Passengers").map(move)) }
            return .compound(fields)
        }
        let result = try nodes.map(move)
        try WorldEntity.validateRoots(result, dataVersion: dataVersion)
        return result
    }

    package static func renderNode(_ node: NBT) -> NBT {
        guard case .compound(var fields) = node else { return node }
        fields["Passengers"] = nil
        return .compound(fields)
    }

    package static func renderNodes(_ roots: [NBT]) throws -> [NBT] {
        try WorldEntity.read(.list(type: 10, roots)).map { renderNode($0.data) }
    }

    package static func renderEntities(_ roots: [NBT], vehicle: WorldEntity.Vehicle? = nil) throws -> [WorldEntity] {
        try WorldEntity.read(.list(type: 10, roots), vehicle: vehicle).map {
            WorldEntity(id: $0.id, position: $0.position, yaw: $0.yaw, data: renderNode($0.data), containerColumn: $0.containerColumn, vehicle: $0.vehicle)
        }
    }

    package static func renderKey(_ entity: WorldEntity) throws -> Data {
        let data = renderNode(entity.data)
        guard let vehicle = entity.vehicle else { return try digest(data) }
        return try digest(
            .compound([
                "Entity": data, "Vehicle": .compound(["id": .string(vehicle.id), "yaw": .float(vehicle.yaw)]),
            ]))
    }

    package static func renderDifference(from before: [WorldEntity], to after: [WorldEntity]) throws -> (added: [WorldEntity], removed: [WorldEntity]) {
        func subtract(_ values: [WorldEntity], _ excluded: [WorldEntity]) throws -> [WorldEntity] {
            var counts: [Data: Int] = [:]
            var result: [WorldEntity] = []
            for value in excluded { counts[try renderKey(value), default: 0] += 1 }
            for value in values {
                let key = try renderKey(value)
                if counts[key, default: 0] > 0 { counts[key]! -= 1 } else { result.append(value) }
            }
            return result
        }
        return (try subtract(after, before), try subtract(before, after))
    }

    package static func digest(_ node: NBT) throws -> Data { Data(SHA256.hash(data: try NBTWriter.encode(node))) }
}
