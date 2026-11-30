import Assets
import Formats
import Minecraft
import Voxel
import WorldModel
import simd

package enum EntityHeadPose: Equatable, Sendable {
    package enum Unavailable: Equatable, Sendable {
        case model, joint, attachment, armorStand, flightHistory, bodyPitch, multipleHeads, modelPose, savedPose, sleeping
    }

    package struct Guide: Equatable, Sendable {
        package let origin: SIMD3<Double>
        package let forward: SIMD3<Double>
        package let positivePitch: SIMD3<Double>

        package init(origin: SIMD3<Double>, forward: SIMD3<Double>, positivePitch: SIMD3<Double>) {
            self.origin = origin
            self.forward = forward
            self.positivePitch = positivePitch
        }
    }

    case available(guide: Guide, range: ClosedRange<Double>)
    case unavailable(Unavailable)

    package var guide: Guide? {
        if case .available(let guide, _) = self { return guide }
        return nil
    }

    package var origin: SIMD3<Double>? { guide?.origin }

    package var range: ClosedRange<Double>? {
        if case .available(_, let range) = self { return range }
        return nil
    }

    private static func restriction(_ data: NBT) -> Unavailable? {
        let id = data["id"]?.text ?? ""
        if EntityAttachment.kind(for: id) != nil { return .attachment }
        if HumanoidPose.admiring(data) { return .modelPose }
        switch id {
        case "minecraft:armor_stand": return .armorStand
        case "minecraft:ender_dragon": return .flightHistory
        case "minecraft:dolphin", "minecraft:phantom", "minecraft:strider": return .bodyPitch
        case "minecraft:wither": return .multipleHeads
        case "minecraft:bat", "minecraft:breeze", "minecraft:cod", "minecraft:frog", "minecraft:hoglin", "minecraft:salmon", "minecraft:zoglin":
            return .modelPose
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

    private static func pitchSign(_ data: NBT, inverted: Bool) -> Double {
        inverted && !EntityModelParts.isHorse(data) ? -1 : 1
    }

    package static func rotation(_ original: Float, data: NBT, inverted: Bool) -> Float {
        guard data["id"]?.text == "minecraft:wither" || restriction(data) == nil,
            let pitch = data["Rotation"]?.items.dropFirst().first?.number, pitch.isFinite
        else { return original }
        let range = nativeRange(data)
        let value = pitch * pitchSign(data, inverted: inverted)
        let angle = Float(max(range.lowerBound, min(range.upperBound, value))) * 0.017453292
        return (CamelPose.active(data) || ArmadilloPose.active(data) ? 0 : original) + angle
    }

    package static func yaw(_ original: Float, data: NBT, relative: Float, inverted: Bool) -> Float {
        guard let id = data["id"]?.text, id.hasPrefix("minecraft:"), relative.isFinite else { return original }
        if EntityModelParts.isHorse(data) || ["minecraft:shulker", "minecraft:armor_stand", "minecraft:phantom"].contains(id) { return original }
        if id == "minecraft:bat" {
            guard (data["BatFlags"]?.integer ?? 0) & 1 != 0 else { return original }
        } else if SavedAnimalPose.locksHead(data) || ArmadilloPose.locksHead(data) {
            return original
        }
        let limit: Float = id == "minecraft:camel" ? 30 : id == "minecraft:armadillo" ? 32.5 : 180
        return original + min(limit, max(-limit, relative * (inverted ? -1 : 1))) * 0.017453292
    }

    package static func read(_ entity: WorldEntity, models: ObjectModels?) -> Self {
        if EntityAttachment.kind(for: entity.id) != nil { return .unavailable(.attachment) }
        guard let models, let appearance = EntityAppearance(entity, models: models) else { return .unavailable(.model) }
        if let reason = restriction(entity.data) { return .unavailable(reason) }
        if LivingRootPose.usesSleepingPose(entity.data) { return .unavailable(.sleeping) }
        guard models.creatures[entity.id.minecraftPath] != nil else { return .unavailable(.joint) }
        let range = nativeRange(entity.data)
        let key = appearance.layer + (appearance.exactBaby ? "_BABY" : "")
        guard let root = models.parts[key],
            let anchor = ArticulatedModel.anchor(
                root, name: EntityModelParts.isHorse(entity.data) ? "head_parts" : "head", data: entity.data, riding: appearance.riding,
                headYaw: appearance.headYaw)
        else {
            return .unavailable(.joint)
        }
        let basis = appearance.modelTransform(entity).map { $0 * anchor } ?? anchor
        let coordinates = appearance.placement(yaw: appearance.bodyYaw)
        func placed(_ column: SIMD4<Float>) -> SIMD3<Double> {
            SIMD3<Double>(coordinates.point(SIMD3(column.x, column.y, column.z)))
        }
        let origin = entity.position + placed(basis.columns.3)
        let zero = placed(.zero)
        let inverted = NamedEntityPose.invertsLook(entity.data)
        let guide = Guide(
            origin: origin, forward: placed(-basis.columns.2) - zero,
            positivePitch: (placed(basis.columns.1) - zero) * pitchSign(entity.data, inverted: inverted))
        let limits = range.lowerBound != -range.upperBound && inverted ? -range.upperBound ... -range.lowerBound : range
        return .available(guide: guide, range: limits)
    }

    package static func aim(_ entity: WorldEntity, models: ObjectModels?, to point: SIMD3<Double>) -> SIMD2<Double>? {
        guard case .available(let guide, let range) = read(entity, models: models) else { return nil }
        let origin = guide.origin
        guard entity.id == "minecraft:shulker" || DeathPose.active(entity) else {
            let look = EntityLook.aim(from: entity.position, head: origin, to: point, yaw: Double(entity.yaw))
            let flippedRoot = NamedEntityPose.active(entity.data)
            let mirrored = NamedEntityPose.invertsLook(entity.data) && (EntityModelParts.isHorse(entity.data) ? flippedRoot : !flippedRoot)
            return mirrored ? look.map { SIMD2($0.x, -$0.y) } : look
        }
        guard let models, let appearance = EntityAppearance(entity, models: models),
            let root = models.parts[appearance.layer + (appearance.exactBaby ? "_BABY" : "")]
        else { return nil }
        let data = EntityTransform.rotation(entity.data, yaw: 0, pitch: 0)
        guard let anchor = ArticulatedModel.anchor(root, name: EntityModelParts.isHorse(data) ? "head_parts" : "head", data: data, riding: appearance.riding)
        else { return nil }
        let basis = (appearance.modelTransform(entity) ?? matrix_identity_float4x4) * anchor
        let delta = point - origin
        let length = simd_length(delta)
        guard length.isFinite, length > 0.05 else { return nil }
        let vehicle = entity.vehicle.flatMap { $0.id.hasPrefix("minecraft:") && models.creatures[$0.id.minecraftPath] != nil ? $0.yaw : nil }
        if vehicle != nil || DeathPose.active(entity) {
            return EntityHeadAim.aim(entity, appearance: appearance, basis: basis, vehicleYaw: vehicle, to: point, range: range)
        }
        let coordinates = appearance.placement(yaw: appearance.bodyYaw)
        func vector(_ v: SIMD4<Float>) -> SIMD3<Double> {
            let p = basis * v
            return SIMD3<Double>(coordinates.point(SIMD3(p.x, p.y, p.z)) - coordinates.point(.zero))
        }
        let right = simd_dot(delta, simd_normalize(vector(SIMD4(1, 0, 0, 0))))
        let forward = simd_dot(delta, simd_normalize(vector(SIMD4(0, 0, -1, 0))))
        let down = simd_dot(delta, simd_normalize(vector(SIMD4(0, 1, 0, 0))))
        let horizontal = hypot(right, forward)
        let yaw = horizontal > 0.0001 ? atan2(-right, forward) * 180 / Double.pi : Double(entity.yaw)
        let pitch = atan2(down, horizontal) * 180 / Double.pi * (NamedEntityPose.invertsLook(data) ? -1 : 1)
        guard pitch >= range.lowerBound - 1e-5, pitch <= range.upperBound + 1e-5 else { return nil }
        return SIMD2(yaw, max(range.lowerBound, min(range.upperBound, pitch)))
    }
}
