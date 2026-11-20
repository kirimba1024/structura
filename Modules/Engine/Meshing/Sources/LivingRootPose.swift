import Foundation
import Voxel
import WorldModel
import simd

package enum LivingRootPose {
    package static let common: Set<String> = [
        "allay", "armadillo", "axolotl", "bat", "bee", "blaze", "bogged", "breeze",
        "cat", "cave_spider", "chicken", "cod", "cow", "creeper", "dolphin", "donkey",
        "drowned", "elder_guardian", "enderman", "endermite", "evoker", "fox", "frog", "ghast",
        "giant", "goat", "guardian", "hoglin", "horse", "husk", "illusioner", "iron_golem",
        "llama", "mooshroom", "mule", "ocelot", "panda", "parrot", "pig", "piglin",
        "piglin_brute", "pillager", "polar_bear", "rabbit", "ravager", "salmon", "sheep", "shulker",
        "silverfish", "skeleton", "skeleton_horse", "sniffer", "snow_golem", "spider", "stray", "strider",
        "tadpole", "trader_llama", "tropical_fish", "turtle", "vex", "villager", "vindicator", "wandering_trader",
        "warden", "witch", "wither_skeleton", "wolf", "zoglin", "zombie", "zombie_horse", "zombie_villager",
        "zombified_piglin",
    ]
    static let named = common.union(["camel", "pufferfish", "slime", "magma_cube", "phantom", "wither"])
    private static let facings: [String: (angle: Float, step: SIMD2<Float>)] = [
        "south": (90, SIMD2(0, 1)), "west": (0, SIMD2(-1, 0)), "north": (270, SIMD2(0, -1)), "east": (180, SIMD2(1, 0)),
    ]

    package static func asleep(_ entity: WorldEntity) -> Bool {
        entity.id.hasPrefix("minecraft:") && common.contains(String(entity.id.dropFirst(10))) && !dying(entity.data) && usesSleepingPose(entity.data)
    }

    package static func dying(_ data: NBT) -> Bool { DeathPose.ticks(data) > 0 }

    package static func usesSleepingPose(_ data: NBT) -> Bool {
        sleepingPosition(data) != nil && !(data["id"]?.text == "minecraft:camel" && CamelPose.sitting(data))
    }

    package static func sleepingPosition(_ data: NBT) -> BlockPosition? {
        if case .ints(let values)? = data["sleeping_pos"], values.count == 3 { return BlockPosition(x: Int(values[0]), y: Int(values[1]), z: Int(values[2])) }
        let values = ["SleepingX", "SleepingY", "SleepingZ"].compactMap { data[$0].flatMap(storedInt) }
        return values.count == 3 ? BlockPosition(x: values[0], y: values[1], z: values[2]) : nil
    }

    package static func bed(at position: BlockPosition, in column: ChunkColumn) -> BlockState? {
        guard position.column == column.address, let section = column.sections[position.section] else { return nil }
        return section.state(position.x & 15, position.y & 15, position.z & 15)
    }

    package static func sleeping(_ entity: WorldEntity, bed: BlockState?, body: Float) -> simd_float4x4? {
        guard asleep(entity), EntityBounds.standingEyeHeight(entity) != nil else { return nil }
        var angle = body
        if let bed, bed.name.hasPrefix("minecraft:"), bed.name.hasSuffix("_bed"), let facing = facings[bed.properties["facing"] ?? ""] {
            angle = facing.angle
        }
        let flip: Float = ["spider", "cave_spider", "silverfish", "endermite"].contains(entity.id.minecraftPath) ? 180 : 90
        return bedShift(entity, bed: bed) * rotation(angle, axis: SIMD3(0, 1, 0)) * rotation(flip, axis: SIMD3(0, 0, 1)) * rotation(270, axis: SIMD3(0, 1, 0))
    }

    package static func bedShift(_ entity: WorldEntity, bed: BlockState?) -> simd_float4x4 {
        var result = matrix_identity_float4x4
        if let bed, bed.name.hasPrefix("minecraft:"), bed.name.hasSuffix("_bed"), let facing = facings[bed.properties["facing"] ?? ""],
            let eye = EntityBounds.standingEyeHeight(entity)
        {
            result.columns.3 = SIMD4(-facing.step.x * (eye - 0.1), 0, -facing.step.y * (eye - 0.1), 1)
        }
        return result
    }

    private static func rotation(_ degrees: Float, axis: SIMD3<Float>) -> simd_float4x4 {
        simd_float4x4(simd_quatf(angle: degrees * Float.pi / 180, axis: axis))
    }

    private static func storedInt(_ value: NBT) -> Int? {
        switch value {
        case .byte(let value): Int(value)
        case .short(let value): Int(value)
        case .int(let value): Int(value)
        case .long(let value): Int(Int32(truncatingIfNeeded: value))
        case .float(let value): javaFloor(Double(value))
        case .double(let value): javaFloor(value)
        default: nil
        }
    }

    private static func javaFloor(_ value: Double) -> Int {
        value.isNaN ? 0 : Int(min(Double(Int32.max), max(Double(Int32.min), value.rounded(.down))))
    }
}
