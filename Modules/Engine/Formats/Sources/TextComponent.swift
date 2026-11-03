import Foundation

package enum TextComponent {
    package static func plainText(_ raw: String) -> String {
        guard raw.utf8.count <= 64 << 20,
            let value = try? JSONSerialization.jsonObject(with: Data(raw.utf8), options: .fragmentsAllowed)
        else { return raw }
        var remaining = 8_388_608
        var text = ""
        return append(value, to: &text, depth: 0, remaining: &remaining) ? text : raw
    }

    private static func append(_ value: Any, to text: inout String, depth: Int, remaining: inout Int) -> Bool {
        guard depth < NBTLimits.maximumDepth, remaining > 0 else { return false }
        remaining -= 1
        if let string = value as? String {
            text.append(string)
            return true
        }
        let children: [Any]
        if let array = value as? [Any] {
            children = array
        } else if let fields = value as? [String: Any] {
            text.append(fields["text"] as? String ?? "")
            children = fields["extra"] as? [Any] ?? []
        } else {
            return true
        }
        for child in children {
            guard append(child, to: &text, depth: depth + 1, remaining: &remaining) else { return false }
        }
        return true
    }
}
