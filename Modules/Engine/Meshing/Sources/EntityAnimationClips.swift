import Assets
import Minecraft
import WorldModel

package enum EntityAnimationClips {
    package static func approximate(_ clip: EntityAnimationID, entity: WorldEntity?) -> Bool {
        guard clip == .idle, let entity, entity.id.hasPrefix("minecraft:") else { return false }
        return EntityIdleMotion.approximateKinds.contains(entity.id.minecraftPath)
    }
    package static func approximationNote(entity: WorldEntity?) -> String? {
        guard approximate(.idle, entity: entity) else { return nil }
        if entity?.id == "minecraft:witch" { return "The witch's runtime ID is not saved. Preview uses a representative nose speed." }
        if entity?.id == "minecraft:ender_dragon" { return "Flight history and flap timing are not saved. Preview uses the native stationary flap cycle." }
        return "Saved data does not include the squid's animation timing."
    }
    package static func available(_ entity: WorldEntity, models: ObjectModels) -> [EntityAnimationID] {
        if models.version == "1.21.1", ["minecraft:item", "minecraft:end_crystal", "minecraft:experience_orb"].contains(entity.id) { return [.still, .idle] }
        guard entity.id.hasPrefix("minecraft:"), models.creatures[entity.id.minecraftPath] != nil,
            !LivingRootPose.dying(entity.data), !LivingRootPose.usesSleepingPose(entity.data)
        else { return [.still] }
        let kind = entity.id.minecraftPath
        let definitions = models.animations[kind] ?? [:]
        var result: [EntityAnimationID] = [.still]
        if EntityIdleMotion.supports(entity.data) || definitions["idle"] != nil { result.append(.idle) }
        let savedRest: Bool =
            switch kind {
            case "wolf", "cat": entity.data["Sitting"]?.integer == 1
            case "fox": ["Sitting", "Sleeping", "Crouching"].contains { entity.data[$0]?.integer == 1 }
            default: false
            }
        let seatedStill = entity.vehicle != nil && (EntityModelParts.isIllager(entity.data) || EndermanPose.carrying(entity.data))
        if EntityWalkMotion.supports(kind) && !savedRest && !seatedStill || definitions["walk"] != nil { result.append(.walk) }
        if kind == "turtle" { result.append(.init(rawValue: "swim")) }
        result += definitions.keys.sorted().filter {
            !["idle", "walk", "baby_transform"].contains($0) && ($0 != "baby_fall" || EntityAppearance.isBaby(entity.data))
        }.map { .init(rawValue: $0) }
        if kind != "armor_stand", kind != "ender_dragon" { result += [.hurt, .death] }
        return result
    }

    package static func duration(_ clip: EntityAnimationID, entity: WorldEntity?, models: ObjectModels?) -> Double {
        if clip == .idle, entity?.id == "minecraft:ender_dragon" { return DragonModel.period(phase: entity?.data["DragonPhase"]?.integer) }
        if clip == .idle, entity?.id == "minecraft:experience_orb" { return ExperienceOrbModel.period }
        if clip == .idle, let entity, ["minecraft:squid", "minecraft:glow_squid"].contains(entity.id) {
            return Double(EntityIdleMotion.squidPeriodTicks) / 20
        }
        if let entity, let definition = models?.animations[entity.id.minecraftPath]?[clip.rawValue] { return max(0.05, definition.length) }
        if clip == .walk, let kind = entity?.id.minecraftPath {
            if kind == "iron_golem" { return 13 / 20 }
            if kind == "rabbit" { return 1 }
            if kind == "warden" { return 2 * .pi / (20 * 0.8662) }
            if kind == "strider" { return 2 * .pi / (20 * 0.75) }
        }
        if clip.rawValue == "swim", entity?.id == "minecraft:turtle" { return 2 * .pi / (20 * 0.6662 * 0.6) }
        return clip == .hurt ? 0.5 : clip == .death ? 1 : clip == .walk ? 2 * .pi / (20 * 0.6662) : 10
    }

    package static func loops(_ clip: EntityAnimationID, entity: WorldEntity?, models: ObjectModels?) -> Bool {
        if let entity, let definition = models?.animations[entity.id.minecraftPath]?[clip.rawValue] { return definition.looping }
        return clip == .idle || clip == .walk || clip.rawValue == "swim"
    }
}
