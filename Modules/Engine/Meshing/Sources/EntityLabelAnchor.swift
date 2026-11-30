import Assets
import Minecraft
import Voxel
import WorldModel
import simd

package struct EntityLabelAnchor: Sendable {
    package let position: SIMD3<Double>

    init(position: SIMD3<Double>) { self.position = position }

    package init?(_ entity: WorldEntity, models: ObjectModels?, origin: SIMD3<Double>, bed: BlockState? = nil) {
        guard let models, let appearance = EntityAppearance(entity, models: models),
            let root = models.parts[appearance.layer + (appearance.exactBaby ? "_BABY" : "")]
        else { return nil }
        let names: Set<String> =
            EntityModelParts.isHorse(entity.data)
            ? ["head_parts"]
            : Set(["head", "main_head"]).union(
                root.children.keys.filter { EntityModelParts.followsHeadPose($0, data: entity.data) })
        let geometry: [[[Float]]]
        if entity.id == "minecraft:ender_dragon", let assembled = DragonModel.assembly(root, phase: entity.data["DragonPhase"]?.integer) {
            geometry = ArticulatedModel.faces(assembled, data: .compound([:]), only: names)
        } else {
            geometry = ArticulatedModel.faces(root, data: entity.data, only: names, riding: appearance.riding, headYaw: appearance.headYaw)
        }
        guard !geometry.isEmpty else { return nil }
        let coordinates = appearance.placement(yaw: appearance.bodyYaw)
        let placement = coordinates.matrix(appearance.modelTransform(entity, bed: bed), offset: SIMD3<Float>(entity.position - origin))
        var lower = SIMD3<Float>(repeating: .infinity)
        var upper = SIMD3<Float>(repeating: -.infinity)
        for face in geometry {
            for vertex in face {
                let transformed = placement * SIMD4(vertex[0], vertex[1], vertex[2], 1)
                let point = SIMD3(transformed.x, transformed.y, transformed.z)
                lower = min(lower, point)
                upper = max(upper, point)
            }
        }
        position = origin + SIMD3<Double>(SIMD3((lower.x + upper.x) / 2, upper.y, (lower.z + upper.z) / 2))
    }
}
