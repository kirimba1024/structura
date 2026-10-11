import Foundation

extension BlockState {
    package var identifier: String { properties.isEmpty ? name : name+"["+properties.keys.sorted().map { "\($0)=\(properties[$0]!)" }.joined(separator: ",")+"]" }
    package init(identifier: String) throws {
        let parts = identifier.split(separator: "[",maxSplits: 1,omittingEmptySubsequences: false)
        guard !parts[0].isEmpty else { throw WorldError.invalid("Empty block name") }
        var properties: [String: String] = [:]
        if parts.count == 2 {
            guard parts[1].last == "]" else { throw WorldError.invalid("Invalid block properties") }
            for pair in parts[1].dropLast().split(separator: ",") {
                let kv = pair.split(separator: "=",maxSplits: 1)
                guard kv.count == 2,properties[String(kv[0])] == nil else { throw WorldError.invalid("Invalid block properties") }
                properties[String(kv[0])] = String(kv[1])
            }
        }
        let name = String(parts[0])
        guard name.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || [95,58,47,46,45].contains($0) }),
              name.filter({ $0 == ":" }).count <= 1,!name.hasSuffix(":"),!name.hasPrefix(":") else { throw WorldError.invalid("Invalid block identifier") }
        self.init(name: name.contains(":") ? name : "minecraft:"+name,properties: properties)
    }
}

extension BlockState {
    package var nbt: NBT {
        var fields: [String: NBT] = ["Name":.string(name)]
        if !properties.isEmpty { fields["Properties"] = .compound(properties.mapValues(NBT.string)) }
        return .compound(fields)
    }
}
