import Foundation
import Minecraft

package struct MapEntityFilter: Equatable, Sendable {
    package private(set) var identifiers: [String] = []
    package var isAll: Bool { identifiers.isEmpty }

    package init(identifiers: [String] = []) {
        for identifier in identifiers { add(identifier) }
    }

    package func matches(_ identifier: String?) -> Bool {
        if isAll { return true }
        guard let identifier else { return false }
        return identifiers.contains(ResourceIdentifier(identifier).identifier)
    }

    package mutating func add(_ identifier: String) {
        let value = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        let id = ResourceIdentifier(value).identifier
        guard !identifiers.contains(id) else { return }
        identifiers.append(id)
    }

    package mutating func remove(_ identifier: String) {
        identifiers.removeAll { $0 == identifier }
    }
}
