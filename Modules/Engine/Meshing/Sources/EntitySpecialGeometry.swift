import Assets
import Formats
import Foundation
import Minecraft
import WorldModel

extension EntityItems {
    func special(_ entity: WorldEntity) -> [ObjectQuad]? {
        let kind = entity.id.minecraftPath
        let projectiles = [
            "egg": "egg", "snowball": "snowball", "ender_pearl": "ender_pearl", "eye_of_ender": "ender_eye",
            "experience_bottle": "experience_bottle", "potion": "splash_potion", "firework_rocket": "firework_rocket",
            "fireball": "fire_charge", "small_fireball": "fire_charge",
        ]
        if let item = projectiles[kind] {
            let value = entity.data["Item"] ?? entity.data["item"] ?? .compound(["id": .string("minecraft:" + item)])
            return stack(value).map { orient($0, entity: entity, scale: kind == "small_fireball" ? 0.3125 : 0.5) }
        }
        if kind == "item_display" || kind == "ominous_item_spawner" {
            guard let item = entity.data["item"] ?? entity.data["Item"] else { return [] }
            return stack(item).map { orient($0, entity: entity, scale: 0.5) }
        }
        if kind == "arrow" || kind == "spectral_arrow" {
            let texture = "entity/projectiles/" + (kind == "spectral_arrow" ? "spectral_arrow" : entity.data["Color"] != nil ? "tipped_arrow" : "arrow")
            guard library.atlas.tiles[texture] != nil else { return nil }
            let uv = [SIMD2<Float>(0, 0), SIMD2(16, 0), SIMD2(16, 5), SIMD2(0, 5)].map { library.atlas.uv($0, texture: texture) }
            let quads = (0..<2).map { index in
                let points: [SIMD3<Float>] =
                    index == 0
                    ? [SIMD3(-0.4375, -0.0625, 0), SIMD3(0.4375, -0.0625, 0), SIMD3(0.4375, 0.0625, 0), SIMD3(-0.4375, 0.0625, 0)]
                    : [SIMD3(-0.4375, 0, -0.0625), SIMD3(0.4375, 0, -0.0625), SIMD3(0.4375, 0, 0.0625), SIMD3(-0.4375, 0, 0.0625)]
                return ObjectQuad(points: points, uv: uv)
            }
            return orient(quads, entity: entity, scale: 1)
        }
        if kind == "dragon_fireball" { return sprite("entity/enderdragon/dragon_fireball", entity: entity, size: SIMD2(repeating: 1)) }
        if kind == "fishing_bobber" { return sprite("entity/fishing_hook", entity: entity, size: SIMD2(repeating: 0.25)) }
        if kind == "experience_orb" {
            return sprite("entity/experience_orb", entity: entity, size: SIMD2(repeating: 0.5), uvUpper: SIMD2(repeating: 0.25), tint: 0xff30_ff80)
        }
        if kind == "painting" {
            let variant = entity.data["variant"]?.text ?? entity.data["Variant"]?.text ?? "minecraft:kebab"
            guard ResourceIdentifier(variant).namespace == "minecraft", let tile = library.atlas.tiles["painting/" + variant.minecraftPath] else { return nil }
            return sprite("painting/" + variant.minecraftPath, entity: entity, size: tile.size / 16)
        }
        if kind == "item_frame" || kind == "glow_item_frame" {
            guard let frame = sprite("block/" + kind, entity: entity, size: SIMD2(repeating: 0.75)) else { return nil }
            let item = entity.data["Item"] ?? entity.data["item"]
            let angle = Float(entity.data["ItemRotation"]?.integer ?? 0) * Float.pi / 4
            let c = cos(angle)
            let s = sin(angle)
            let content: [ObjectQuad] =
                item.flatMap(stack)?.map { quad in
                    let points = quad.points.map { p in
                        let x = p.x * 0.5
                        let y = (p.y - 0.5) * 0.5
                        return SIMD3(c * x - s * y, s * x + c * y, p.z * 0.5 + 0.02)
                    }
                    return quad.reshaped(points)
                } ?? []
            return frame + orient(content, entity: entity, scale: 1)
        }
        if kind == "text_display" { return text(entity) }
        return nil
    }

    private func sprite(_ texture: String, entity: WorldEntity, size: SIMD2<Float>, uvUpper: SIMD2<Float> = SIMD2(repeating: 1), tint: UInt32 = 0xffff_ffff)
        -> [ObjectQuad]?
    {
        guard library.atlas.tiles[texture] != nil else { return nil }
        let attachment = try? EntityAttachment.read(entity.data)
        let bottom: Float = attachment == nil ? 0 : -size.y / 2
        let points: [SIMD3<Float>] = [
            SIMD3(-size.x / 2, bottom, 0), SIMD3(size.x / 2, bottom, 0), SIMD3(size.x / 2, bottom + size.y, 0), SIMD3(-size.x / 2, bottom + size.y, 0),
        ]
        let uv = [SIMD2<Float>(0, uvUpper.y), uvUpper, SIMD2(uvUpper.x, 0), SIMD2.zero].map { library.atlas.uv($0, texture: texture, normalized: true) }
        return orient([ObjectQuad(points: points, uv: uv, tint: tint)], entity: entity, scale: 1)
    }

    private func text(_ entity: WorldEntity) -> [ObjectQuad] {
        let raw = entity.data["text"]?.text ?? ""
        let value = TextComponent.plainText(raw)
        let glyphs = value.unicodeScalars.prefix(128).compactMap { library.glyphs[$0.value] ?? library.glyphs[63] }
        let scale: Float = 0.025
        let width = glyphs.reduce(Float(0)) { $0 + $1.advance }
        var x = -width * scale / 2
        var result: [ObjectQuad] = []
        for glyph in glyphs {
            let left = x + glyph.offset * scale
            let top = glyph.ascent * scale
            let uv = [glyph.origin, glyph.origin + SIMD2(glyph.pixels.x, 0), glyph.origin + glyph.pixels, glyph.origin + SIMD2(0, glyph.pixels.y)]
            result.append(
                ObjectQuad(
                    points: [
                        SIMD3(left, top, 0), SIMD3(left + glyph.width * scale, top, 0), SIMD3(left + glyph.width * scale, top - glyph.height * scale, 0),
                        SIMD3(left, top - glyph.height * scale, 0),
                    ], uv: uv.map { library.atlas.uv($0, texture: glyph.texture) }))
            x += glyph.advance * scale
        }
        return orient(result, entity: entity, scale: 1)
    }

    private func orient(_ quads: [ObjectQuad], entity: WorldEntity, scale: Float) -> [ObjectQuad] {
        let attachment = try? EntityAttachment.read(entity.data)
        let angles = attachment?.angles
        let yaw = Float(angles?.x ?? Double(entity.yaw)) * Float.pi / 180
        let pitch = Float(angles?.y ?? entity.data["Rotation"]?.items.dropFirst().first?.number ?? 0) * Float.pi / 180
        let cy = cos(yaw)
        let sy = sin(yaw)
        let cp = cos(pitch)
        let sp = sin(pitch)
        let offset = attachmentOffset(entity, attachment: attachment)
        return quads.map { quad in
            let points = quad.points.map { p in
                let x = p.x * scale
                let y = (p.y * cp - p.z * sp) * scale
                let z = (p.y * sp + p.z * cp) * scale
                return SIMD3(cy * x - sy * z, y, sy * x + cy * z) + offset
            }
            return quad.reshaped(points)
        }
    }

    private func attachmentOffset(_ entity: WorldEntity, attachment: EntityAttachment?) -> SIMD3<Float> {
        guard let attachment, attachment.kind == .painting else { return .zero }
        let variant = entity.data["variant"]?.text ?? entity.data["Variant"]?.text ?? "minecraft:kebab"
        guard let tile = library.atlas.tiles["painting/" + variant.minecraftPath] else { return .zero }
        return SIMD3<Float>(attachment.position(fallback: entity.position, pixels: SIMD2(Int(tile.size.x), Int(tile.size.y))) - entity.position)
    }
}
