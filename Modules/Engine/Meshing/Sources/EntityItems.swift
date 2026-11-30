import Assets
import Formats
import Foundation
import Minecraft
import Voxel
import WorldModel

package struct EntityItems {
    package let library: ObjectModels
    package let materials: MaterialLibrary?

    package func stack(_ item: NBT) -> [ObjectQuad]? {
        guard let id = item["id"]?.text, id != "minecraft:air" else { return [] }
        guard ResourceIdentifier(id).namespace == "minecraft" else { return nil }
        let name = id.minecraftPath
        if let materials {
            guard case .success(let catalog) = materials.blockCatalog else { return nil }
            if let definition = catalog.blocks[id], library.itemTextures[id] == nil {
                var properties = definition.defaults
                if case .compound(let fields)? = item["components"]?["minecraft:block_state"] ?? item["tag"]?["BlockStateTag"] {
                    for (key, value) in fields {
                        if let text = value.text, definition.properties[key]?.contains(text) == true { properties[key] = text }
                    }
                }
                if definition.type == "minecraft:bed", let facing = properties["facing"].flatMap(BlockDirection.init(rawValue:)) {
                    properties["part"] = "foot"
                    guard let foot = block(BlockState(name: id, properties: properties)) else { return nil }
                    properties["part"] = "head"
                    guard let head = block(BlockState(name: id, properties: properties)) else { return nil }
                    let offset = SIMD3<Float>(facing.vector)
                    return foot.map { $0.translated(-offset / 2) } + head.map { $0.translated(offset / 2) }
                }
                if let quads = block(BlockState(name: id, properties: properties)) { return quads }
            }
        }
        if name == "shield", let model = library.models["SHIELD"], library.atlas.tiles["entity/shield_base_nopattern"] != nil {
            return model.map { face in
                ObjectQuad(
                    points: face.map { SIMD3(-$0[0] / 16, (11 - $0[1]) / 16, $0[2] / 16) },
                    uv: face.map { library.atlas.uv(SIMD2($0[3], $0[4]), texture: "entity/shield_base_nopattern", normalized: true) })
            }
        }
        let textures =
            library.itemTextures[id] ?? ["item/" + name, "block/" + name, "block/" + name + "_side"].first(where: { library.atlas.tiles[$0] != nil }).map {
                [$0]
            } ?? []
        guard !textures.isEmpty else { return nil }
        var result: [ObjectQuad] = []
        for (index, texture) in textures.enumerated() {
            guard let layer = sprite(texture, depth: Float(index) / 1024) else { return nil }
            result += layer
        }
        return result
    }

    private func sprite(_ texture: String, depth: Float) -> [ObjectQuad]? {
        guard let tile = library.atlas.tiles[texture] else { return nil }
        let width = Int(tile.size.x)
        let height = Int(tile.size.y)
        guard width <= 128, height <= 128 else { return nil }
        func opaque(_ x: Int, _ y: Int) -> Bool {
            guard (0..<width).contains(x), (0..<height).contains(y) else { return false }
            return library.atlas.pixels[(Int(tile.origin.x) + x + (Int(tile.origin.y) + y) * library.atlas.width) * 4 + 3] >= 128
        }
        func quad(_ points: [SIMD3<Float>], _ uv: [SIMD2<Float>]) -> ObjectQuad {
            ObjectQuad(points: points, uv: uv.map { library.atlas.uv($0, texture: texture, normalized: true) })
        }
        let thickness: Float = 0.03125 + depth
        var minX = width
        var minY = height
        var maxX = -1
        var maxY = -1
        for y in 0..<height {
            for x in 0..<width where library.atlas.pixels[(Int(tile.origin.x) + x + (Int(tile.origin.y) + y) * library.atlas.width) * 4 + 3] > 0 {
                minX = min(minX, x)
                maxX = max(maxX, x)
                minY = min(minY, y)
                maxY = max(maxY, y)
            }
        }
        guard maxX >= minX, maxY >= minY else { return [] }
        let u0 = Float(minX) / Float(width)
        let u1 = Float(maxX + 1) / Float(width)
        let v0 = Float(minY) / Float(height)
        let v1 = Float(maxY + 1) / Float(height)
        let front = [
            SIMD3<Float>(u0 - 0.5, 1 - v1, thickness), SIMD3(u1 - 0.5, 1 - v1, thickness), SIMD3(u1 - 0.5, 1 - v0, thickness),
            SIMD3(u0 - 0.5, 1 - v0, thickness),
        ]
        let uv: [SIMD2<Float>] = [SIMD2(u0, v1), SIMD2(u1, v1), SIMD2(u1, v0), SIMD2(u0, v0)]
        var result = [quad(front, uv), quad(front.reversed().map { SIMD3($0.x, $0.y, -$0.z) }, Array(uv.reversed()))]
        for y in 0..<height {
            for x in 0..<width where opaque(x, y) {
                let left = Float(x) / Float(width) - 0.5
                let right = Float(x + 1) / Float(width) - 0.5
                let top = 1 - Float(y) / Float(height)
                let bottom = 1 - Float(y + 1) / Float(height)
                let edges = [
                    (x - 1, y, SIMD2(left, bottom), SIMD2(left, top)), (x + 1, y, SIMD2(right, top), SIMD2(right, bottom)),
                    (x, y - 1, SIMD2(left, top), SIMD2(right, top)), (x, y + 1, SIMD2(right, bottom), SIMD2(left, bottom)),
                ]
                for (nx, ny, a, b) in edges where !opaque(nx, ny) {
                    let points = [SIMD3(a.x, a.y, -thickness), SIMD3(b.x, b.y, -thickness), SIMD3(b.x, b.y, thickness), SIMD3(a.x, a.y, thickness)]
                    let texel = SIMD2((Float(x) + 0.5) / Float(width), (Float(y) + 0.5) / Float(height))
                    result.append(quad(points, [texel, texel, texel, texel]))
                }
            }
        }
        return result
    }

    package func quads(_ entity: WorldEntity) throws -> [ObjectQuad]? {
        guard ResourceIdentifier(entity.id).namespace == "minecraft" else { return nil }
        if EntityDisplay.supports(entity) { return try EntityDisplay(entity).quads(entity, items: self) }
        if let special = special(entity) { return special }
        let kind = entity.id.minecraftPath
        if kind == "falling_block" || kind == "tnt" {
            let data = entity.data["BlockState"] ?? entity.data["block_state"]
            guard let name = data?["Name"]?.text ?? (kind == "tnt" ? "minecraft:tnt" : kind == "falling_block" ? "minecraft:sand" : nil), materials != nil
            else { return nil }
            var properties: [String: String] = [:]
            if case .compound(let fields)? = data?["Properties"] {
                for (key, value) in fields { if let text = value.text { properties[key] = text } }
            }
            let seed = TerrainMesher.seed(x: Int(floor(entity.position.x)), y: Int(floor(entity.position.y)), z: Int(floor(entity.position.z)))
            return block(BlockState(name: name, properties: properties), seed: seed)
        }
        if kind == "item" {
            guard let item = entity.data["Item"] ?? entity.data["item"] else { return [] }
            guard let quads = stack(item) else { return nil }
            let ground = library.itemVisuals[item["id"]?.text ?? ""]?.first?.transforms["ground"] ?? ItemGUITransform()
            let rest = Self.droppedItemPose(entity.data)
            return quads.map { quad in
                let points = quad.points.map { p in
                    let value = ground.rotate((SIMD3(p.x, p.y, p.z) - SIMD3(0, 0.5, 0)) * ground.scale) + ground.translation / 16
                    return rest.point(SIMD3(-value.x, value.y + ground.scale.y * 0.25, -value.z))
                }
                return quad.reshaped(points)
            }
        }
        return nil
    }
    static func spriteBillboard(_ entity: WorldEntity) -> EntityBillboard? {
        guard
            [
                "minecraft:experience_orb", "minecraft:dragon_fireball", "minecraft:fishing_bobber", "minecraft:egg", "minecraft:snowball",
                "minecraft:ender_pearl", "minecraft:eye_of_ender", "minecraft:experience_bottle", "minecraft:potion", "minecraft:fireball",
                "minecraft:small_fireball",
            ].contains(entity.id)
        else { return nil }
        return EntityBillboard(orientation: .init(mode: .center, yaw: entity.yaw, pitch: Float(entity.data["Rotation"]?.items.dropFirst().first?.number ?? 0)))
    }

    private static func droppedItemPose(_ data: NBT) -> EntityPartTransform {
        var phase: Float = 0
        if let identity = EntityIdentity(data) {
            var hash: UInt64 = 14_695_981_039_346_656_037
            for word in identity.words { hash = (hash ^ UInt64(UInt32(bitPattern: word))) &* 1_099_511_628_211 }
            phase = Float(Double(hash % 1_000_003) / 1000).truncatingRemainder(dividingBy: 2 * .pi)
        }
        let age = Float(max(-32768, min(32767, data["Age"]?.integer ?? 0)))
        let height = 0.1 + 0.1 * Float(sin(Double(phase + age * 0.1)))
        let yaw = (phase + age * 0.05).truncatingRemainder(dividingBy: 2 * .pi)
        return EntityPartTransform(EntityPartTransform.local(translation: SIMD3(0, height, 0), rotation: SIMD3(0, yaw, 0), scale: SIMD3(repeating: 1)))
    }

    package init(library: ObjectModels, materials: MaterialLibrary?) {
        self.library = library
        self.materials = materials
    }
}
