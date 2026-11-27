import Foundation

package enum TextComponent {
    package static func plainText(_ raw: String, literalOnly: Bool = false) -> String {
        plainText(raw, maximumBytes: 64 << 20, maximumDepth: NBTLimits.maximumDepth) { value in
            guard let fields = value as? [String: Any] else { return literalOnly ? nil : ("", []) }
            guard !literalOnly || fields["text"] is String else { return nil }
            return (fields["text"] as? String ?? "", fields["extra"] as? [Any] ?? [])
        } ?? raw
    }

    package static func plainText(
        _ raw: String, maximumBytes: Int, maximumDepth: Int, component: (Any) -> (text: String, children: [Any])?
    ) -> String? {
        guard maximumBytes >= 0, maximumDepth > 0, maximumDepth <= NBTLimits.maximumDepth, raw.utf8.count <= maximumBytes,
            let value = try? JSONSerialization.jsonObject(with: Data(raw.utf8), options: .fragmentsAllowed)
        else { return nil }
        var remaining = 8_388_608
        var text = ""
        return append(value, to: &text, depth: 0, maximumDepth: maximumDepth, remaining: &remaining, component: component) ? text : nil
    }

    private static func append(
        _ value: Any, to text: inout String, depth: Int, maximumDepth: Int, remaining: inout Int, component: (Any) -> (text: String, children: [Any])?
    ) -> Bool {
        guard depth < maximumDepth, remaining > 0 else { return false }
        remaining -= 1
        if let string = value as? String {
            text.append(string)
            return true
        }
        let children: [Any]
        if let array = value as? [Any] {
            children = array
        } else {
            guard let node = component(value) else { return false }
            text.append(node.text)
            children = node.children
        }
        for child in children {
            guard append(child, to: &text, depth: depth + 1, maximumDepth: maximumDepth, remaining: &remaining, component: component) else { return false }
        }
        return true
    }
}
