import WorldModel
import Foundation

package enum EntityTransform {
    package static func applying(_ pose: EntityPose,to entity: WorldEntity) throws -> WorldEntity {
        let pose = try pose.validated()
        let delta = pose.position-entity.position
        let moved: NBT
        if entity.id == "minecraft:player" {
            guard case .compound(var fields) = entity.data else { throw WorldError.invalid("Invalid player data") }
            fields["Pos"] = .list(type: 6,[.double(pose.position.x),.double(pose.position.y),.double(pose.position.z)])
            moved = .compound(fields)
        } else { moved = try EntityTree.translated([entity.data],by: delta)[0] }
        let data = rotation(moved,yaw: pose.yaw,pitch: pose.pitch)
        guard let result = try WorldEntity.read(.list(type: 10,[data])).first else { throw WorldError.invalid("Invalid entity data") }
        return result
    }

    package static func aligned(_ entity: WorldEntity) -> WorldEntity {
        let yaw = entity.id == "minecraft:item" ? -45.0 : 0
        let data = rotation(entity.data,yaw: yaw,pitch: 0)
        return WorldEntity(id: entity.id,position: entity.position,yaw: Float(yaw),data: data)
    }

    package static func aligned(_ value: BlockClipboard) throws -> BlockClipboard {
        var result = value
        result.entities = (value.entities ?? []).map { rotation($0,yaw: $0["id"]?.text == "minecraft:item" ? -45 : 0,pitch: 0) }
        return result
    }

    package static func rotation(_ data: NBT,yaw: Double,pitch: Double) -> NBT {
        guard case .compound(var fields) = data else { return data }
        let doubles = data["Rotation"]?.items.first?.tag == 6
        fields["Rotation"] = doubles ? .list(type: 6,[.double(yaw),.double(pitch)]) : .list(type: 5,[.float(Float(yaw)),.float(Float(pitch))])
        return .compound(fields)
    }
}
