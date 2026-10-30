import Minecraft
import WorldModel
import Foundation

package enum EntityBounds {
    private static let sizes: [String: SIMD2<Double>] = [
        "allay": SIMD2(0.35,0.6),"armadillo": SIMD2(0.7,0.65),"armor_stand": SIMD2(0.5,1.975),"arrow": SIMD2(0.5,0.5),
        "axolotl": SIMD2(0.75,0.42),"bat": SIMD2(0.5,0.9),"bee": SIMD2(0.7,0.6),"blaze": SIMD2(0.6,1.8),"bogged": SIMD2(0.6,1.99),"boat": SIMD2(1.375,0.5625),
        "chest_boat": SIMD2(1.375,0.5625),"breeze": SIMD2(0.6,1.77),"camel": SIMD2(1.7,2.375),"cat": SIMD2(0.6,0.7),
        "cave_spider": SIMD2(0.7,0.5),"chicken": SIMD2(0.4,0.7),"cod": SIMD2(0.5,0.3),"cow": SIMD2(0.9,1.4),"creeper": SIMD2(0.6,1.7),
        "dolphin": SIMD2(0.9,0.6),"donkey": SIMD2(1.3964844,1.5),"drowned": SIMD2(0.6,1.95),"elder_guardian": SIMD2(1.9975,1.9975),
        "end_crystal": SIMD2(2,2),"ender_dragon": SIMD2(16,8),"enderman": SIMD2(0.6,2.9),"endermite": SIMD2(0.4,0.3),
        "evoker": SIMD2(0.6,1.95),"experience_orb": SIMD2(0.5,0.5),"falling_block": SIMD2(0.98,0.98),"fox": SIMD2(0.6,0.7),
        "frog": SIMD2(0.5,0.5),"ghast": SIMD2(4,4),"giant": SIMD2(3.6,12),"glow_squid": SIMD2(0.8,0.8),"goat": SIMD2(0.9,1.3),
        "guardian": SIMD2(0.85,0.85),"hoglin": SIMD2(1.3964844,1.4),"horse": SIMD2(1.3964844,1.6),"husk": SIMD2(0.6,1.95),
        "illusioner": SIMD2(0.6,1.95),"iron_golem": SIMD2(1.4,2.7),"item": SIMD2(0.25,0.25),"llama": SIMD2(0.9,1.87),
        "minecart": SIMD2(0.98,0.7),"chest_minecart": SIMD2(0.98,0.7),"furnace_minecart": SIMD2(0.98,0.7),"hopper_minecart": SIMD2(0.98,0.7),
        "tnt_minecart": SIMD2(0.98,0.7),"spawner_minecart": SIMD2(0.98,0.7),"command_block_minecart": SIMD2(0.98,0.7),
        "mooshroom": SIMD2(0.9,1.4),"mule": SIMD2(1.3964844,1.6),"ocelot": SIMD2(0.6,0.7),"panda": SIMD2(1.3,1.25),
        "parrot": SIMD2(0.5,0.9),"phantom": SIMD2(0.9,0.5),"pig": SIMD2(0.9,0.9),"piglin": SIMD2(0.6,1.95),"piglin_brute": SIMD2(0.6,1.95),
        "pillager": SIMD2(0.6,1.95),"player": SIMD2(0.6,1.8),"polar_bear": SIMD2(1.4,1.4),"pufferfish": SIMD2(0.7,0.7),
        "rabbit": SIMD2(0.4,0.5),"ravager": SIMD2(1.95,2.2),"salmon": SIMD2(0.7,0.4),"sheep": SIMD2(0.9,1.3),"shulker": SIMD2(1,1),
        "silverfish": SIMD2(0.4,0.3),"skeleton": SIMD2(0.6,1.99),"skeleton_horse": SIMD2(1.3964844,1.6),"sniffer": SIMD2(1.9,1.75),
        "snow_golem": SIMD2(0.7,1.9),"spider": SIMD2(1.4,0.9),"squid": SIMD2(0.8,0.8),"stray": SIMD2(0.6,1.99),"strider": SIMD2(0.9,1.7),
        "tadpole": SIMD2(0.4,0.3),"tnt": SIMD2(0.98,0.98),"trader_llama": SIMD2(0.9,1.87),"tropical_fish": SIMD2(0.5,0.4),
        "turtle": SIMD2(1.2,0.4),"vex": SIMD2(0.4,0.8),"villager": SIMD2(0.6,1.95),"vindicator": SIMD2(0.6,1.95),
        "wandering_trader": SIMD2(0.6,1.95),"warden": SIMD2(0.9,2.9),"witch": SIMD2(0.6,1.95),"wither": SIMD2(0.9,3.5),
        "wither_skeleton": SIMD2(0.7,2.4),"wolf": SIMD2(0.6,0.85),"zoglin": SIMD2(1.3964844,1.4),"zombie": SIMD2(0.6,1.95),
        "zombie_horse": SIMD2(1.3964844,1.6),"zombie_villager": SIMD2(0.6,1.95),"zombified_piglin": SIMD2(0.6,1.95),
        "leash_knot": SIMD2(0.375,0.5),"block_display": SIMD2(1,1),"item_display": SIMD2(0.5,0.5),"text_display": SIMD2(1,0.5)
    ]
    private static let ageable: Set<String> = ["armadillo","axolotl","bee","camel","cat","chicken","cow","dolphin","donkey","drowned","fox",
        "frog","goat","hoglin","horse","husk","llama","mooshroom","mule","ocelot","panda","pig","piglin","polar_bear","rabbit","sheep",
        "skeleton_horse","sniffer","squid","glow_squid","strider","trader_llama","turtle","villager","wolf","zoglin","zombie",
        "zombie_horse","zombie_villager","zombified_piglin"]
    private static let hanging: Set<String> = ["painting","item_frame","glow_item_frame"]
    private static let hidden: Set<String> = ["marker"]

    package static func isBaby(_ data: NBT) -> Bool {
        (data["IsBaby"]?.number ?? data["is_baby"]?.number ?? 0) != 0 || (data["Age"]?.number ?? data["age"]?.number ?? 0) < 0
    }

    package static func camelSitting(_ data: NBT) -> Bool {
        data["id"]?.text == "minecraft:camel" && (data["LastPoseTick"]?.integer ?? 0) < 0
    }

    package static func box(_ entity: WorldEntity) -> (lower: SIMD3<Double>,upper: SIMD3<Double>)? {
        let kind = entity.id.minecraftPath,data = entity.data,p = entity.position
        guard !hidden.contains(kind) else { return nil }
        if entity.id == "minecraft:area_effect_cloud" {
            let value = data["Radius"]?.number ?? data["radius"]?.number ?? 3
            let radius = value.isFinite ? min(16,max(0.1,value)) : 3
            return (p-SIMD3(radius,0,radius),p+SIMD3(radius,0.9,radius))
        }
        if entity.id == "minecraft:lightning_bolt" { return (p-SIMD3(0.6,0,0.6),p+SIMD3(0.6,24,0.6)) }
        if kind == "item" { return (p-SIMD3(0.25,0,0.25),p+SIMD3(0.25,0.5,0.25)) }
        if hanging.contains(kind) { return (p-SIMD3(repeating: 0.5),p+SIMD3(repeating: 0.5)) }
        var size = sizes[kind] ?? SIMD2(0.6,1.8)
        if kind == "interaction",let width = data["width"]?.number,let height = data["height"]?.number,width.isFinite,height.isFinite {
            size = SIMD2(min(64,max(0.1,width)),min(64,max(0.1,height)))
        }
        if kind == "slime" || kind == "magma_cube" {
            let count = min(126,max(0,data["Size"]?.integer ?? 0))+1
            size = SIMD2(repeating: 0.52*Double(count))
        }
        if kind == "armor_stand",(data["Small"]?.integer ?? 0) != 0 { size *= 0.5 }
        let baby = isBaby(data)
        if entity.id == "minecraft:camel" {
            var native = SIMD2<Float>(Float(size.x),Float(size.y))
            if camelSitting(data) { native.y -= 1.43 }
            if baby { native *= 0.45 }
            size = SIMD2(Double(native.x),Double(native.y))
        } else if baby && ageable.contains(kind) { size *= 0.5 }
        let half = size.x/2
        return (SIMD3(p.x-half,p.y,p.z-half),SIMD3(p.x+half,p.y+size.y,p.z+half))
    }
}
