import Foundation

struct ResourceIdentifier: Hashable, Sendable {
    let namespace: String
    let path: String

    init(_ identifier: String) {
        let parts = identifier.split(separator: ":",maxSplits: 1,omittingEmptySubsequences: false)
        namespace = parts.count == 2 ? String(parts[0]) : "minecraft"
        path = String(parts.last ?? "")
    }

    var identifier: String { namespace+":"+path }
}

extension String {
    var minecraftPath: String { hasPrefix("minecraft:") ? String(dropFirst(10)) : self }
}
