import Meshing
import WorldModel
import Foundation

package enum ObjectNames {
    package static func display(_ identity: String) -> String {
        let base = identity.split(separator: "[",maxSplits: 1).first.map(String.init) ?? identity
        let path = base.split(separator: ":").last.map(String.init) ?? base
        return path.replacingOccurrences(of: "_",with: " ").capitalized
    }

    package static func label(_ entity: WorldEntity) -> String {
        let stack = entity.id == "minecraft:item" ? entity.data["Item"] ?? entity.data["item"] : nil
        let count = stack?["count"]?.integer ?? stack?["Count"]?.integer ?? 1
        let name = stack?["id"]?.text.map { display($0)+(count > 1 ? " × \(count)" : "") } ?? display(entity.id)
        guard let custom = entity.data["CustomName"]?.text,!custom.isEmpty else { return name }
        if let data = custom.data(using: .utf8),let object = try? JSONSerialization.jsonObject(with: data,options: [.fragmentsAllowed]) {
            if let text = object as? String,!text.isEmpty { return "\(text) (\(name))" }
            if let fields = object as? [String: Any],let text = fields["text"] as? String,!text.isEmpty { return "\(text) (\(name))" }
        }
        return "\(custom) (\(name))"
    }
}
