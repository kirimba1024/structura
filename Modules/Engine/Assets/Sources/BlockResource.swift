import Minecraft

package enum BlockResource {
    package static func identifier(_ path: String, category: String, suffix: String) -> ResourceIdentifier? {
        let parts = path.split(separator: "/", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0] == "assets", !parts[1].isEmpty,
            parts[2].hasPrefix(category + "/"), parts[2].hasSuffix(suffix)
        else { return nil }
        let value = String(parts[2].dropFirst(category.count + 1).dropLast(suffix.count))
        guard !value.isEmpty, !value.split(separator: "/", omittingEmptySubsequences: false).contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) else {
            return nil
        }
        return ResourceIdentifier(String(parts[1]) + ":" + value)
    }

    package static func layerKey(_ identifier: ResourceIdentifier) -> String {
        identifier.namespace == "minecraft" ? identifier.path : identifier.identifier
    }
}
