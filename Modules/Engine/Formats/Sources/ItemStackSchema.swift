import WorldModel

package struct ItemStackSchema: Sendable {
    package static let componentsVersion = 3837
    package let dataVersion: Int
    package var maximumCount: Int { dataVersion >= Self.componentsVersion ? 99 : 127 }

    package init(dataVersion: Int) { self.dataVersion = dataVersion }

    package static func identifier(_ value: String) throws -> String {
        let state: BlockState
        do { state = try BlockState(identifier: value) } catch {
            throw WorldError.invalid("Invalid item ID. Use a name such as minecraft:diamond or example:part.")
        }
        guard state.properties.isEmpty, !value.contains("[") else { throw WorldError.invalid("Use an item ID without block properties") }
        return state.name
    }

    package static func storedCountKey(in stack: NBT) -> String? {
        if stack["count"] != nil { return "count" }
        if stack["Count"] != nil { return "Count" }
        return nil
    }

    package static func countTag(in stack: NBT?) -> NBT? {
        stack?["count"] ?? stack?["Count"]
    }

    package func updateCount(_ count: Int, in fields: inout NBTCompound) throws {
        guard (1...maximumCount).contains(count) else { throw WorldError.invalid("Item count must be 1…\(maximumCount)") }
        let key = Self.storedCountKey(in: .compound(fields)) ?? (dataVersion >= Self.componentsVersion ? "count" : "Count")
        fields[key] = try (fields[key] ?? (key == "count" ? .int(0) : .byte(0))).replacingInteger(count)
    }
}
