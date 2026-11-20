import Foundation
import Voxel
import WorldModel
import simd

package enum NamedEntityPose {
    package static func active(_ data: NBT) -> Bool {
        upsideDown(data) && !LivingRootPose.dying(data) && LivingRootPose.sleepingPosition(data) == nil
    }

    package static func upsideDown(_ data: NBT) -> Bool {
        guard let id = data["id"]?.text, id.hasPrefix("minecraft:"), LivingRootPose.common.contains(String(id.dropFirst(10))) else { return false }
        return named(data)
    }

    package static func invertsLook(_ data: NBT) -> Bool {
        upsideDown(data) || data["id"]?.text == "minecraft:camel" && named(data)
    }

    private static func named(_ data: NBT) -> Bool {
        guard let raw = data["CustomName"]?.text, raw.utf8.count <= 65_536, let id = data["id"]?.text,
            id.hasPrefix("minecraft:")
        else { return false }
        let text: String
        if let first = raw.first, "{[\"".contains(first), let value = raw.data(using: .utf8),
            let json = try? JSONSerialization.jsonObject(with: value, options: .fragmentsAllowed),
            let plain = plain(json, depth: 0)
        {
            text = plain
        } else {
            text = raw
        }
        let scalars = Array(text.unicodeScalars)
        var visible = ""
        var index = 0
        while index < scalars.count {
            if scalars[index] == "§", index + 1 < scalars.count,
                "0123456789abcdefklmnorABCDEFKLMNOR".unicodeScalars.contains(scalars[index + 1])
            {
                index += 2
            } else {
                visible.unicodeScalars.append(scalars[index])
                index += 1
            }
        }
        return visible == "Dinnerbone" || visible == "Grumm"
    }

    package static func transform(_ entity: WorldEntity, baseline: Float, scale: Float) -> simd_float4x4? {
        guard active(entity.data), scale > 0, let box = EntityBounds.box(entity) else { return nil }
        let height = Float(box.upper.y - box.lower.y)
        var result = matrix_identity_float4x4
        result.columns.0.x = -1
        result.columns.1.y = -1
        result.columns.3.y = 2 * baseline - 16 * (height + 0.1) / scale
        return result
    }

    private static func plain(_ value: Any, depth: Int) -> String? {
        guard depth < 32 else { return nil }
        if let text = value as? String { return text }
        if let list = value as? [Any] {
            let strings = list.compactMap { plain($0, depth: depth + 1) }
            return strings.count == list.count ? strings.joined() : nil
        }
        guard let fields = value as? [String: Any] else { return nil }
        let content: String
        if let text = fields["text"] as? String {
            content = text
        } else if let key = fields["translate"] as? String, ["Dinnerbone", "Grumm"].contains(key) {
            content = fields["fallback"] as? String ?? key
        } else {
            return nil
        }
        if let extra = fields["extra"] { return plain(extra, depth: depth + 1).map { content + $0 } }
        return content
    }
}
