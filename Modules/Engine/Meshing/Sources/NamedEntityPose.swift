import Formats
import Voxel
import WorldModel
import simd

package enum NamedEntityPose {
    package static func active(_ data: NBT) -> Bool {
        upsideDown(data) && !LivingRootPose.dying(data) && !LivingRootPose.usesSleepingPose(data)
    }

    package static func upsideDown(_ data: NBT) -> Bool {
        guard let id = data["id"]?.text, id.hasPrefix("minecraft:"), LivingRootPose.supported.contains(String(id.dropFirst(10)))
        else { return false }
        return named(data)
    }

    package static func invertsLook(_ data: NBT) -> Bool {
        upsideDown(data)
    }

    private static func named(_ data: NBT) -> Bool {
        let maximumBytes = 65_536
        guard let raw = data["CustomName"]?.text, raw.utf8.count <= maximumBytes, let id = data["id"]?.text,
            id.hasPrefix("minecraft:")
        else { return false }
        let text: String
        if let first = raw.first, "{[\"".contains(first) {
            text = TextComponent.plainText(raw, maximumBytes: maximumBytes, maximumDepth: 32, component: component) ?? raw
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
        guard active(entity.data), scale.isFinite, scale != 0, let box = EntityBounds.box(entity) else { return nil }
        let height = Float(box.upper.y - box.lower.y)
        var result = matrix_identity_float4x4
        result.columns.0.x = -1
        result.columns.1.y = -1
        result.columns.3.y = 2 * baseline - 16 * (height + 0.1) / scale
        return result
    }

    private static func component(_ value: Any) -> (text: String, children: [Any])? {
        guard let fields = value as? [String: Any] else { return nil }
        let content: String
        if let text = fields["text"] as? String {
            content = text
        } else if let key = fields["translate"] as? String, ["Dinnerbone", "Grumm"].contains(key) {
            content = fields["fallback"] as? String ?? key
        } else {
            return nil
        }
        return (content, fields["extra"].map { [$0] } ?? [])
    }
}
