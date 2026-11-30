import Foundation
import WorldModel

package enum EntityTransform {
    package static func applying(_ pose: EntityPose, to entity: WorldEntity, dataVersion: Int? = nil, attachmentPixels: SIMD2<Int>? = nil) throws -> WorldEntity
    {
        let dataVersion = dataVersion ?? entity.dataVersion
        let originalPose = EntityPose(entity)
        let changesRotation = pose.yaw != originalPose.yaw || pose.pitch != originalPose.pitch
        let pose = try pose.validated()
        let attachment = try EntityAttachment.read(entity.data, dataVersion: dataVersion, identifier: entity.id)
        let originalPosition = attachment?.position(fallback: entity.position, pixels: attachmentPixels) ?? entity.position
        let delta = pose.position - originalPosition
        let moved: NBT
        if entity.id == "minecraft:player" {
            guard case .compound(var fields) = entity.data else { throw WorldError.invalid("Invalid player data") }
            fields["Pos"] = .list(type: 6, [.double(pose.position.x), .double(pose.position.y), .double(pose.position.z)])
            moved = .compound(fields)
        } else {
            moved = try EntityTree.translated([entity.data], by: delta, dataVersion: dataVersion, scope: .entity)[0]
        }
        let data: NBT
        if let attachment {
            let directed = try attachment.replacingDirection(in: moved, with: attachment.direction(yaw: pose.yaw, pitch: pose.pitch))
            data = try canonicalAttachment(directed, source: entity, sourceAttachment: attachment, pixels: attachmentPixels, dataVersion: dataVersion)
        } else {
            data = changesRotation ? rotation(moved, yaw: pose.yaw, pitch: pose.pitch) : moved
        }
        guard
            let result = try WorldEntity.read(
                .list(type: 10, [data]), dataVersion: dataVersion, containerColumn: entity.containerColumn, vehicle: entity.vehicle
            ).first
        else {
            throw WorldError.invalid("Invalid entity data")
        }
        _ = try EntityPose(result).validated()
        return result.withVersion(entity.version ?? result.version)
    }

    package static func turned(
        _ entity: WorldEntity, dataVersion: Int? = nil, attachmentPixels: SIMD2<Int>? = nil,
        vector: (SIMD3<Double>) -> SIMD3<Double>
    ) throws -> WorldEntity {
        let dataVersion = dataVersion ?? entity.dataVersion
        guard let attachment = try EntityAttachment.read(entity.data, dataVersion: dataVersion, identifier: entity.id) else {
            throw WorldError.invalid("This entity uses continuous rotation")
        }
        let transformed = try attachment.transformed(entity.data, vector: vector)
        let data = try canonicalAttachment(transformed, source: entity, sourceAttachment: attachment, pixels: attachmentPixels, dataVersion: dataVersion)
        guard
            let result = try WorldEntity.read(
                .list(type: 10, [data]), dataVersion: dataVersion, containerColumn: entity.containerColumn, vehicle: entity.vehicle
            ).first
        else {
            throw WorldError.invalid("Invalid entity data")
        }
        _ = try EntityPose(result).validated()
        return result.withVersion(entity.version ?? result.version)
    }

    private static func canonicalAttachment(_ node: NBT, source: WorldEntity, sourceAttachment: EntityAttachment, pixels: SIMD2<Int>?, dataVersion: Int?) throws
        -> NBT
    {
        guard let attachment = try EntityAttachment.read(node, dataVersion: dataVersion), case .compound(var fields) = node else { return node }
        let fallback = try EntityTree.position(node, dataVersion: dataVersion)
        var point = attachment.position(fallback: fallback, pixels: pixels)
        if attachment.kind == .painting, pixels == nil, let anchor = attachment.anchor, let old = sourceAttachment.anchor {
            let offset = source.position - (old.vector + 0.5)
            let previous = sourceAttachment.basis
            let next = attachment.basis
            let horizontal = offset.x * previous.right.x + offset.y * previous.right.y + offset.z * previous.right.z
            let vertical = offset.x * previous.up.x + offset.y * previous.up.y + offset.z * previous.up.z
            point = anchor.vector + 0.5 - SIMD3<Double>(attachment.direction.vector) * 0.46875 + next.right * horizontal + next.up * vertical
        }
        fields["Pos"] = .list(type: 6, [.double(point.x), .double(point.y), .double(point.z)])
        if attachment.kind == .knot { return .compound(fields) }
        let angles = attachment.angles
        return rotation(.compound(fields), yaw: angles.x, pitch: angles.y)
    }

    package static func aligned(_ entity: WorldEntity) -> WorldEntity {
        let yaw = entity.id == "minecraft:item" ? -45.0 : 0
        let data = rotation(entity.data, yaw: yaw, pitch: 0)
        return WorldEntity(
            id: entity.id, position: entity.position, yaw: Float(yaw), data: data, containerColumn: entity.containerColumn, vehicle: entity.vehicle,
            version: entity.version)
    }

    package static func aligned(_ value: BlockClipboard) throws -> BlockClipboard {
        var result = value
        result.entities = (value.entities ?? []).map { rotation($0, yaw: $0["id"]?.text == "minecraft:item" ? -45 : 0, pitch: 0) }
        return result
    }

    package static func rotation(_ data: NBT, yaw: Double, pitch: Double) -> NBT {
        guard case .compound(var fields) = data else { return data }
        let doubles = data["Rotation"]?.items.first?.tag == 6
        fields["Rotation"] = doubles ? .list(type: 6, [.double(yaw), .double(pitch)]) : .list(type: 5, [.float(Float(yaw)), .float(Float(pitch))])
        return .compound(fields)
    }
}
