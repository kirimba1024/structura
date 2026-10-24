import Minecraft

package struct MapEntityFilter: Equatable,Sendable {
    package static let groups: [CreatureFamily] = [.hostile,.passive,.neutral,.items]
    package var families: Set<CreatureFamily>
    package var others: Bool
    package var identifier: String
    package var isAll: Bool { families.isSuperset(of: Self.groups) && others && identifier.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    package init(families: Set<CreatureFamily> = Set(Self.groups),others: Bool = true,identifier: String = "") {
        self.families = families; self.others = others; self.identifier = identifier
    }

    package func matches(_ identifier: String?) -> Bool {
        let exact = self.identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        if !exact.isEmpty { return identifier == ResourceIdentifier(exact).identifier }
        if isAll { return true }
        guard let identifier else { return others }
        let group = Self.groups.first { $0.matches(identifier,value: "") }
        return group.map { families.contains($0) } ?? others
    }

    package mutating func toggle(_ family: CreatureFamily) {
        guard Self.groups.contains(family) else { return }
        if families.contains(family) { families.remove(family) } else { families.insert(family) }
    }
}
