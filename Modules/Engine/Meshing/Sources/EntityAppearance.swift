import Assets
import Foundation
import Minecraft
import Voxel
import WorldModel
import simd

package struct EntityAppearance {
    private static let nativeLivingOrientation = LivingRootPose.supported.union(["armor_stand", "glow_squid", "player", "squid"])

    package static func boatWood(_ data: NBT) -> String? {
        if let type = data["Type"] { return type.text }
        return "oak"
    }

    package static func isBaby(_ data: NBT) -> Bool {
        EntityBounds.isBaby(data, identifier: data["id"]?.text ?? "")
    }
    package struct Placement {
        let c: Float
        let s: Float
        let scale: Float
        let baseline: Float
        package func point(_ vertex: SIMD3<Float>) -> SIMD3<Float> {
            let x = -vertex.x / 16 * scale
            let z = vertex.z / 16 * scale
            return SIMD3(c * x - s * z, (baseline - vertex.y) / 16 * scale, s * x + c * z)
        }
        package func matrix(_ transform: simd_float4x4? = nil, offset: SIMD3<Float> = .zero) -> simd_float4x4 {
            func placed(_ vertex: SIMD3<Float>) -> SIMD3<Float> {
                guard let transform else { return point(vertex) }
                let p = transform * SIMD4(vertex, 1)
                return point(SIMD3(p.x, p.y, p.z))
            }
            let base = placed(.zero)
            return simd_float4x4(
                SIMD4(placed(SIMD3(1, 0, 0)) - base, 0), SIMD4(placed(SIMD3(0, 1, 0)) - base, 0),
                SIMD4(placed(SIMD3(0, 0, 1)) - base, 0), SIMD4(base + offset, 1))
        }
    }
    package func placement(yaw: Float) -> Placement {
        let angle = placementYaw(yaw) * Float.pi / 180
        let sign: Float = usesNativeLivingOrientation && layer != "SHULKER" ? -1 : 1
        return Placement(c: sign * cos(angle), s: sign * sin(angle), scale: scale, baseline: baseline)
    }

    private func placementYaw(_ yaw: Float) -> Float { layer == "SHULKER" && !riding ? 0 : yaw }

    package func modelTransform(_ entity: WorldEntity, bed: BlockState? = nil, forDeath: Bool = false) -> simd_float4x4? {
        let attachment = ShulkerPose.attachment(entity.data, baseline: baseline)
        let sleepingYaw = layer == "SHULKER" ? 180 + placementYaw(bodyYaw) : bodyYaw
        let death: simd_float4x4? =
            !forDeath && DeathPose.active(entity)
            ? LivingRootPose.usesSleepingPose(entity.data)
                ? placed(LivingRootPose.bedShift(entity, bed: bed) * DeathPose.rotation(entity), yaw: bodyYaw)
                : DeathPose.transform(entity, baseline: baseline)
            : nil
        let pose: simd_float4x4? =
            forDeath
            ? nil
            : (death ?? LivingRootPose.sleeping(entity, bed: bed, body: sleepingYaw).map { placed($0, yaw: bodyYaw) }
                ?? NamedEntityPose.transform(entity, baseline: baseline, scale: scale))
        var renderer: simd_float4x4?
        if offset != .zero {
            renderer = matrix_identity_float4x4
            renderer!.columns.3 = SIMD4(offset, 1)
        }
        let parts = [prefix(entity), pose, root(entity).map(modelSpace), attachment, renderer].compactMap { $0 }
        return parts.first.map { parts.dropFirst().reduce($0, *) }
    }

    package func reactionRoot(_ entity: WorldEntity, coordinates: Placement, offset: SIMD3<Float>) -> EntityPartMotion.Root {
        EntityPartMotion.Root(
            basis: coordinates.matrix(prefix(entity), offset: offset),
            neutral: coordinates.matrix(modelTransform(entity, forDeath: true), offset: offset))
    }

    private func prefix(_ entity: WorldEntity) -> simd_float4x4? {
        guard entity.id == "minecraft:pufferfish" else { return nil }
        var shift = matrix_identity_float4x4
        shift.columns.3.y = 0.08
        return modelSpace(shift)
    }

    private func root(_ entity: WorldEntity) -> simd_float4x4? {
        var world = matrix_identity_float4x4
        switch entity.id {
        case "minecraft:squid", "minecraft:glow_squid": world.columns.3.y = -0.7
        case "minecraft:salmon": world.columns.3.z = -0.4
        case "minecraft:phantom":
            guard let pitch = entity.data["Rotation"]?.items.dropFirst().first?.number, pitch.isFinite, pitch != 0 else { return nil }
            world = simd_float4x4(simd_quatf(angle: Float(pitch) * Float.pi / 180, axis: SIMD3(1, 0, 0)))
        default: return nil
        }
        return world
    }

    private func placed(_ world: simd_float4x4, yaw: Float) -> simd_float4x4 {
        let turn = placement(yaw: yaw)
        return modelSpace(simd_float4x4(SIMD4(turn.c, 0, turn.s, 0), SIMD4(0, 1, 0, 0), SIMD4(-turn.s, 0, turn.c, 0), SIMD4(0, 0, 0, 1)).transpose * world)
    }

    private func modelSpace(_ world: simd_float4x4) -> simd_float4x4 {
        let size = simd_float4x4(diagonal: SIMD4(-scale / 16, -scale / 16, scale / 16, 1))
        var lift = matrix_identity_float4x4
        lift.columns.3.y = baseline * scale / 16
        return size.inverse * lift.inverse * world * lift * size
    }
    package let layer: String
    package let texture: String
    package let scale: Float
    package let offset: SIMD3<Float>
    package let baby: Bool
    package let exactBaby: Bool
    package let approximateBaby: Bool
    package let baseline: Float
    package let riding: Bool
    package let bodyYaw: Float
    package let headYaw: Float
    private let usesNativeLivingOrientation: Bool

    package init?(_ entity: WorldEntity, models: ObjectModels) {
        guard ResourceIdentifier(entity.id).namespace == "minecraft" else { return nil }
        let kind = entity.id.minecraftPath
        let data = entity.data
        var layer: String
        var texture: String
        var scale: Float = 1
        var offset = SIMD3<Float>.zero
        let details: [String: (String, String, Float)] = [
            "end_crystal": ("END_CRYSTAL", "entity/end_crystal/end_crystal", 4),
            "evoker_fangs": ("EVOKER_FANGS", "entity/illager/evoker_fangs", 38),
            "leash_knot": ("LEASH_KNOT", "entity/lead_knot", 0),
            "llama_spit": ("LLAMA_SPIT", "entity/llama/spit", 0),
            "shulker_bullet": ("SHULKER_BULLET", "entity/shulker/spark", 0),
            "trident": ("TRIDENT", "entity/trident", 0),
            "wind_charge": ("WIND_CHARGE", "entity/projectiles/wind_charge", 0),
            "breeze_wind_charge": ("WIND_CHARGE", "entity/projectiles/wind_charge", 0),
            "wither_skull": ("WITHER_SKULL", "entity/wither/wither", 0),
        ]
        if let detail = details[kind] {
            layer = detail.0
            texture = detail.1
        } else if kind == "boat" || kind == "chest_boat" {
            guard let wood = Self.boatWood(data) else { return nil }
            layer = "minecraft:\(kind)/\(wood)#main"
            texture = "entity/\(kind)/\(wood)"
        } else if kind.hasSuffix("minecart") {
            guard models.models[kind.uppercased()] != nil else { return nil }
            layer = "MINECART"
            texture = "entity/minecart"
        } else {
            guard let model = models.creatures[kind] else { return nil }
            layer = model.layer
            texture = model.texture
        }
        func number(_ key: String) -> Int { max(-65536, min(65536, data[key]?.integer ?? 0)) }
        func variant(_ key: String, _ names: [String]) -> String { names[max(0, min(names.count - 1, number(key)))] }
        let named = (data["variant"]?.text ?? data["Variant"]?.text ?? "").minecraftPath
        switch kind {
        case "axolotl": texture = "entity/axolotl/axolotl_" + variant("Variant", ["lucy", "wild", "gold", "cyan", "blue"])
        case "cat":
            let coat =
                if !named.isEmpty {
                    named
                } else if data["CatType"] != nil {
                    variant(
                        "CatType", ["tabby", "black", "red", "siamese", "british_shorthair", "calico", "persian", "ragdoll", "white", "jellie", "all_black"])
                } else {
                    "black"
                }
            texture = "entity/cat/" + coat
            scale = 0.8
        case "fox":
            texture = (data["Type"]?.text == "snow" ? "entity/fox/snow_fox" : "entity/fox/fox") + (data["Sleeping"]?.integer == 1 ? "_sleep" : "")
        case "frog": texture = "entity/frog/" + (named.isEmpty ? "temperate" : named) + "_frog"
        case "horse":
            texture = "entity/horse/horse_" + ["white", "creamy", "chestnut", "brown", "black", "gray", "darkbrown"][min(6, number("Variant") & 255)]
            scale = 1.1
        case "llama", "trader_llama": texture = "entity/llama/" + variant("Variant", ["creamy", "white", "brown", "gray"])
        case "mooshroom": texture = "entity/cow/" + (data["Type"]?.text ?? "red") + "_mooshroom"
        case "parrot": texture = "entity/parrot/parrot_" + variant("Variant", ["red_blue", "blue", "green", "yellow_blue", "grey"])
        case "rabbit":
            let name = number("RabbitType") == 99 ? "caerbannog" : variant("RabbitType", ["brown", "white", "black", "white_splotched", "gold", "salt"])
            texture = "entity/rabbit/" + ((data["CustomName"]?.text?.lowercased().contains("toast") ?? false) ? "toast" : name)
        case "wolf":
            texture = "entity/wolf/wolf" + (named.isEmpty || named == "pale" ? "" : "_" + named)
            if data["Owner"] != nil { texture += "_tame" } else if number("AngerTime") > 0 { texture += "_angry" }
        case "pufferfish": layer = ["PUFFERFISH_SMALL", "PUFFERFISH_MEDIUM", "PUFFERFISH_BIG"][EntityBounds.pufferState(data)]
        case "cave_spider": scale = 0.7
        case "giant": scale = 6
        case "elder_guardian": scale = 2.35
        case "ghast": scale = 4.5
        case "wither_skeleton", "polar_bear": scale = 1.2
        case "villager", "wandering_trader", "witch", "evoker", "illusioner", "pillager", "vindicator", "player": scale = 0.9375
        case "husk": scale = 1.0625
        case "donkey": scale = 0.87
        case "mule": scale = 0.92
        case "wither": scale = 2 - Float(max(0, data["Invul"]?.javaInt ?? 0)) / 440
        case "slime":
            let size = Float(EntityBounds.slimeSize(data))
            scale = 0.999 * size
            offset = SIMD3(0, 0.016 / size, 0)
        case "magma_cube": scale = Float(EntityBounds.slimeSize(data))
        case "phantom":
            scale = 1 + Float(EntityBounds.phantomSize(data)) * 0.15
            offset = SIMD3(0, 21, 3)
        default: break
        }
        baby = EntityBounds.isBaby(data, identifier: entity.id)
        exactBaby = baby && models.models[layer + "_BABY"] != nil
        approximateBaby = baby && !exactBaby && kind != "villager" && kind != "strider"
        self.offset = offset
        let smallStand = kind == "armor_stand" && (data["Small"]?.integer ?? data["small"]?.integer ?? 0) != 0
        self.scale = (baby && !exactBaby) || smallStand ? scale * 0.5 : scale
        guard models.models[layer] != nil else { return nil }
        if models.atlas.tiles[texture] == nil {
            guard let fallback = models.creatures[kind]?.texture, models.atlas.tiles[fallback] != nil else { return nil }
            texture = fallback
        }
        self.layer = layer
        self.texture = texture
        usesNativeLivingOrientation = Self.nativeLivingOrientation.contains(kind)
        riding = entity.vehicle != nil
        bodyYaw = RidingPose.bodyYaw(
            entity,
            livingVehicle: models.creatures[kind] != nil
                && (entity.vehicle.map { $0.id.hasPrefix("minecraft:") && models.creatures[$0.id.minecraftPath] != nil } ?? false))
        headYaw = RidingPose.wrapped(entity.yaw - bodyYaw)
        baseline = details[kind]?.2 ?? (kind == "boat" || kind == "chest_boat" ? 0 : kind.hasSuffix("minecart") ? 24 : 24.016)
    }
}
