import Foundation

extension BlockState {
    package var identifier: String {
        guard !properties.isEmpty else { return name }
        let assignments = properties.keys.sorted().map { key in "\(key)=\(properties[key]!)" }.joined(separator: ",")
        return "\(name)[\(assignments)]"
    }
    package init(identifier: String) throws {
        let parts = identifier.split(separator: "[", maxSplits: 1, omittingEmptySubsequences: false)
        guard !parts[0].isEmpty else { throw WorldError.invalid("Empty block name") }
        var properties: [String: String] = [:]
        if parts.count == 2 {
            guard parts[1].last == "]" else { throw WorldError.invalid("Invalid block properties") }
            let assignments = parts[1].dropLast()
            guard !assignments.contains("["), !assignments.contains("]") else { throw WorldError.invalid("Invalid block properties") }
            if !assignments.isEmpty {
                for assignment in assignments.split(separator: ",", omittingEmptySubsequences: false) {
                    let pair = assignment.split(separator: "=", omittingEmptySubsequences: false)
                    guard pair.count == 2, !pair[0].isEmpty, !pair[1].isEmpty else { throw WorldError.invalid("Invalid block properties") }
                    let key = String(pair[0])
                    guard properties[key] == nil else { throw WorldError.invalid("Duplicate block property: \(key)") }
                    properties[key] = String(pair[1])
                }
            }
        }
        let name = String(parts[0])
        guard name.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || [95, 58, 47, 46, 45].contains($0) }),
            name.lazy.filter({ $0 == ":" }).count <= 1, !name.hasSuffix(":"), !name.hasPrefix(":")
        else { throw WorldError.invalid("Invalid block identifier") }
        self.init(name: name.contains(":") ? name : "minecraft:" + name, properties: properties)
    }
}

extension BlockState {
    package var nbt: NBT {
        var fields: [String: NBT] = ["Name": .string(name)]
        if !properties.isEmpty { fields["Properties"] = .compound(properties.mapValues(NBT.string)) }
        return .compound(fields)
    }
}
