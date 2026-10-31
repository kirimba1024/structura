import Assets
import Formats
import Minecraft
import Voxel
import WorldModel
import simd

package enum EntityHeadPose: Equatable,Sendable {
    package enum Unavailable: Equatable,Sendable {
        case model, joint, attachment, armorStand, flightHistory, bodyPitch, multipleHeads, nativeAnimation, savedPose
    }

    case available(origin: SIMD3<Double>,range: ClosedRange<Double>)
    case unavailable(Unavailable)

    package var origin: SIMD3<Double>? {
        if case .available(let origin,_) = self { return origin }
        return nil
    }

    package var range: ClosedRange<Double>? {
        if case .available(_,let range) = self { return range }
        return nil
    }

    private static func restriction(_ data: NBT) -> Unavailable? {
        let id = data["id"]?.text ?? ""
        if EntityAttachment.kind(for: id) != nil { return .attachment }
        switch id {
        case "minecraft:armor_stand": return .armorStand
        case "minecraft:ender_dragon": return .flightHistory
        case "minecraft:dolphin","minecraft:phantom","minecraft:strider": return .bodyPitch
        case "minecraft:wither": return .multipleHeads
        case "minecraft:bat","minecraft:breeze","minecraft:cod","minecraft:frog","minecraft:hoglin","minecraft:salmon","minecraft:zoglin":
            return .nativeAnimation
        default: break
        }
        return SavedAnimalPose.locksHead(data) || ArmadilloPose.locksHead(data) ? .savedPose : nil
    }

    private static func nativeRange(_ data: NBT) -> ClosedRange<Double> {
        switch data["id"]?.text {
        case "minecraft:camel": -25...45
        case "minecraft:armadillo": -22.5...25
        default: -90...90
        }
    }

    package static func rotation(_ original: Float,data: NBT,inverted: Bool) -> Float {
        guard restriction(data) == nil,let pitch = data["Rotation"]?.items.dropFirst().first?.number,pitch.isFinite else { return original }
        let range = nativeRange(data),value = pitch * (inverted ? -1 : 1)
        let angle = Float(max(range.lowerBound,min(range.upperBound,value))) * 0.017453292
        return (CamelPose.active(data) || ArmadilloPose.active(data) ? 0 : original)+angle
    }

    package static func read(_ entity: WorldEntity,models: ObjectModels?) -> Self {
        if EntityAttachment.kind(for: entity.id) != nil { return .unavailable(.attachment) }
        guard let models,let appearance = EntityAppearance(entity,models: models) else { return .unavailable(.model) }
        if let reason = restriction(entity.data) { return .unavailable(reason) }
        guard models.creatures[entity.id.minecraftPath] != nil else { return .unavailable(.joint) }
        let range = nativeRange(entity.data)
        let key = appearance.layer+(appearance.exactBaby ? "_BABY" : "")
        guard let root = models.parts[key],
              let anchor = ArticulatedModel.anchor(root,name: EntityModelParts.isHorse(entity.data) ? "head_parts" : "head",data: entity.data) else {
            return .unavailable(.joint)
        }
        var point = anchor.columns.3
        if let transform = appearance.modelTransform(entity) { point = transform*point }
        let coordinates = appearance.placement(yaw: entity.yaw)
        let origin = entity.position+SIMD3<Double>(coordinates.point(SIMD3(point.x,point.y,point.z)))
        let limits = range.lowerBound != -range.upperBound && NamedEntityPose.active(entity.data) ? -range.upperBound ... -range.lowerBound : range
        return .available(origin: origin,range: limits)
    }

    package static func aim(_ entity: WorldEntity,models: ObjectModels?,to point: SIMD3<Double>) -> SIMD2<Double>? {
        guard case .available(let origin,let range) = read(entity,models: models) else { return nil }
        guard entity.id == "minecraft:shulker" else {
            return EntityLook.aim(from: entity.position,head: origin,to: point,yaw: Double(entity.yaw))
        }
        guard let models,let appearance = EntityAppearance(entity,models: models),let root = models.parts[appearance.layer] else { return nil }
        let data = EntityTransform.rotation(entity.data,yaw: Double(entity.yaw),pitch: 0)
        guard let anchor = ArticulatedModel.anchor(root,name: "head",data: data) else { return nil }
        let basis = (appearance.modelTransform(entity) ?? matrix_identity_float4x4)*anchor,coordinates = appearance.placement(yaw: entity.yaw)
        func vector(_ v: SIMD4<Float>) -> SIMD3<Double> {
            let p = basis*v
            return SIMD3<Double>(coordinates.point(SIMD3(p.x,p.y,p.z))-coordinates.point(.zero))
        }
        return EntityLook.aim(from: entity.position,head: origin,forward: vector(SIMD4(0,0,-1,0)),
            pitchAxis: vector(SIMD4(1,0,0,0)) * (NamedEntityPose.active(data) ? -1 : 1),
            to: point,yaw: Double(entity.yaw),pitch: EntityPose(entity).pitch,range: range)
    }
}
