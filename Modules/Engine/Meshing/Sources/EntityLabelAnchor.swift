import Assets
import Minecraft
import Voxel
import WorldModel
import simd

package struct EntityLabelAnchor: Sendable {
    private struct Part: Sendable {
        let vertices: [SIMD3<Float>]
        let motion: EntityPartMotion?
    }
    private let origin: SIMD3<Double>
    private let parts: [Part]

    package init?(_ entity: WorldEntity, models: ObjectModels?, origin: SIMD3<Double>, bed: BlockState? = nil) {
        guard let models, let appearance = EntityAppearance(entity, models: models),
            let root = models.parts[appearance.layer + (appearance.exactBaby ? "_BABY" : "")]
        else { return nil }
        let names: Set<String> =
            EntityModelParts.isHorse(entity.data)
            ? ["head_parts"]
            : Set(["head", "main_head"]).union(
                root.children.keys.filter { EntityModelParts.followsHeadPose($0, data: entity.data) })
        let geometry: [ArticulatedModel.Face]
        if entity.id == "minecraft:ender_dragon", let assembled = DragonModel.assembly(root, phase: entity.data["DragonPhase"]?.integer) {
            geometry = ArticulatedModel.geometry(assembled, data: .compound([:]), only: names, animate: false)
        } else {
            geometry = ArticulatedModel.geometry(
                root, data: entity.data, only: names, animate: true,
                animations: models.animations[entity.id.minecraftPath] ?? [:], supportsReaction: models.creatures[entity.id.minecraftPath] != nil,
                riding: appearance.riding, headYaw: appearance.headYaw)
        }
        let coordinates = appearance.placement(yaw: appearance.bodyYaw)
        let offset = SIMD3<Float>(entity.position - origin)
        let placement = coordinates.matrix(appearance.modelTransform(entity, bed: bed), offset: offset)
        let basis = coordinates.matrix(offset: offset)
        let reaction = EntityPartMotion.Root(basis: basis, neutral: basis * (appearance.modelTransform(entity, forDeath: true) ?? matrix_identity_float4x4))
        var grouped: [EntityPartMotion?: Set<SIMD3<Float>>] = [:]
        for face in geometry where face.motion?.visibleAtRest != false {
            let motion = face.motion?.placed(placement, root: reaction)
            for vertex in face.vertices {
                let point = placement * SIMD4(vertex[0], vertex[1], vertex[2], 1)
                grouped[motion, default: []].insert(SIMD3(point.x, point.y, point.z))
            }
        }
        guard !grouped.isEmpty else { return nil }
        self.origin = origin
        parts = grouped.map { Part(vertices: Array($0.value), motion: $0.key) }
    }

    package func position(at time: Double = 0, clip: EntityAnimationID = .still, clipTime: Double? = nil) -> SIMD3<Double> {
        var lower = SIMD3<Float>(repeating: .infinity)
        var upper = SIMD3<Float>(repeating: -.infinity)
        for part in parts {
            let transform = part.motion.map { EntityMotion.sample($0, at: time, clip: clip, clipTime: clipTime) } ?? .identity
            for vertex in part.vertices {
                let point = transform.point(vertex)
                lower = min(lower, point)
                upper = max(upper, point)
            }
        }
        return origin + SIMD3<Double>(SIMD3((lower.x + upper.x) / 2, upper.y, (lower.z + upper.z) / 2))
    }
}
