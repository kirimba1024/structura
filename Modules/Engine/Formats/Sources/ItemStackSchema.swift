import WorldModel

package struct ItemStackSchema: Sendable {
    package static let componentsVersion = 3837
    package let dataVersion: Int

    package init(dataVersion: Int) { self.dataVersion = dataVersion }

    package static func storedCountKey(in stack: NBT) -> String? {
        if stack["count"] != nil { return "count" }
        if stack["Count"] != nil { return "Count" }
        return nil
    }

    package static func countTag(in stack: NBT?) -> NBT? {
        stack?["count"] ?? stack?["Count"]
    }

    package func updateCount(_ count: Int, in fields: inout [String: NBT]) throws {
        let key = Self.storedCountKey(in: .compound(fields)) ?? (dataVersion >= Self.componentsVersion ? "count" : "Count")
        fields[key] = try (fields[key] ?? (key == "count" ? .int(0) : .byte(0))).replacingInteger(count)
    }
}
