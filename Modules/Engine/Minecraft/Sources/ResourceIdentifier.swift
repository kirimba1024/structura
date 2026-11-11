import Foundation

package struct ResourceIdentifier: Hashable, Sendable {
    package let namespace: String
    package let path: String

    package init(_ identifier: String) {
        let parts = identifier.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        namespace = parts.count == 2 ? String(parts[0]) : "minecraft"
        path = String(parts.last ?? "")
    }

    package var identifier: String { namespace + ":" + path }
}

extension String {
    package var minecraftPath: String { hasPrefix("minecraft:") ? String(dropFirst("minecraft:".count)) : self }
}
