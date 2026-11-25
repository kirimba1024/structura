import Foundation
import WorldModel

package struct LegacyBlockContext {
    private struct Tables: Decodable {
        let names: [String: Int]
        let heads: [String: String]
        let incomplete: [String: String]
    }
    private static let encodedNames = tables.map { table in
        Dictionary(uniqueKeysWithValues: table.names.map { name, key in (encodedRegistry(name), key / 16) })
    }
    private static let chainedPreviewName = encodedRegistry("minecraft:chained_command_block")
    private static let tables: Result<Tables, Error> = Result {
        guard let file = Bundle.module.url(forResource: "LegacyContext", withExtension: "json") else {
            throw WorldError.invalid("Legacy context table is missing")
        }
        return try JSONDecoder().decode(Tables.self, from: Data(contentsOf: file))
    }
    private let names: [Int: String]
    private let canonical: [Int: Int]
    package static let unresolvedName = "structura:legacy_block"
    package static let recoveryField = "StructuraUnnamedFields"
    package static let unplacedField = "StructuraUnplacedEntity"
    package static let unplacedName = "structura:legacy_entity"

    package init(_ root: NBT) throws {
        var names: [Int: String] = [:]
        func insert(_ id: Int, _ name: String) throws {
            guard (0..<4096).contains(id), !name.isEmpty, names[id] == nil || names[id] == name else {
                throw WorldError.invalid("Invalid or conflicting legacy block registry")
            }
            names[id] = name
        }
        if let mapping = root["SchematicaMapping"] {
            guard case .compound(let fields) = mapping else { throw WorldError.invalid("Invalid SchematicaMapping") }
            for (name, value) in fields {
                guard let id = value.integer else { throw WorldError.invalid("Invalid SchematicaMapping block ID") }
                try insert(id, name)
            }
        }
        if let mapping = root["BlockIDs"] {
            guard case .compound(let fields) = mapping else { throw WorldError.invalid("Invalid BlockIDs registry") }
            for (key, value) in fields {
                guard let id = Int(key), let name = value.text else { throw WorldError.invalid("Invalid BlockIDs entry") }
                try insert(id, name)
            }
        }
        self.names = names
        let verified = try Self.tables.get().names
        canonical = names.compactMapValues { verified[$0].map { $0 / 16 } }
    }

    package func canonicalID(_ id: Int) -> Int? { names[id] == nil ? id : canonical[id] }

    package func unresolved(_ id: Int, data: Int, blockEntity: String? = nil) -> BlockState {
        var properties = ["id": String(id), "data": String(data)]
        if let name = names[id] { properties["registry"] = Self.encodedRegistry(name) }
        if let blockEntity { properties["block_entity"] = Self.encodedRegistry(blockEntity) }
        return BlockState(name: Self.unresolvedName, properties: properties)
    }

    package func state(_ id: Int, data: Int) throws -> BlockState {
        guard let canonical = canonicalID(id), let state = try LegacySchematic.translations.get()[canonical * 16 + data] else {
            return unresolved(id, data: data)
        }
        return state
    }

    package func head(_ id: Int, data: Int, object: NBT?) throws -> BlockState {
        guard let kind = object?["SkullType"]?.integer, (0..<6).contains(kind), (1...5).contains(data) else {
            return unresolved(id, data: data)
        }
        let rotation = data == 1 ? object?["Rot"]?.integer ?? 0 : data - 2
        guard (0..<16).contains(rotation), let name = try Self.tables.get().heads["skull:\(kind):\(data):\(rotation)"] else {
            return unresolved(id, data: data)
        }
        return try BlockState(identifier: name)
    }

    private static func encodedRegistry(_ name: String) -> String {
        name.utf8.map { String(format: "%02x", $0) }.joined()
    }

    package static func displayState(_ state: BlockState) -> BlockState? {
        guard state.name == unresolvedName, state.properties["block_entity"] == nil, let rawID = Int(state.properties["id"] ?? ""), (0..<4096).contains(rawID),
            let data = Int(state.properties["data"] ?? ""), (0..<16).contains(data), let table = try? tables.get()
        else { return nil }
        let id: Int
        if let registry = state.properties["registry"] {
            if rawID == 211, registry == chainedPreviewName { return try? LegacySchematic.state(rawID, data: data) }
            guard let mapped = try? encodedNames.get()[registry] else { return nil }
            id = mapped
        } else {
            id = rawID
        }
        let name =
            id == 144
            ? table.heads["skull:0:\(data):\(data == 1 ? 0 : data - 2)"]
            : table.incomplete["incomplete:\(id):\(data)"]
        return name.flatMap { try? BlockState(identifier: $0) }
    }

    package static func warnings(_ root: NBT, value: BlockClipboard) -> [String] {
        var warnings: [String] = []
        let numeric = value.palette.filter { $0.name == unresolvedName }
        if !numeric.isEmpty {
            do {
                _ = try tables.get()
                if numeric.contains(where: { $0.properties["registry"] != nil }) { _ = try encodedNames.get() }
            } catch { warnings.append("Legacy block preview is unavailable: " + error.localizedDescription) }
        }
        let unresolved = numeric.filter { displayState($0) == nil }
        if !unresolved.isEmpty {
            let examples = unresolved.prefix(8).map { "\($0.properties["id"] ?? "?"):\($0.properties["data"] ?? "?")" }.joined(separator: ", ")
            warnings.append(
                "Unresolved legacy blocks are preserved as visible placeholders (\(unresolved.count) states: \(examples)). They require their original registry or missing block context before game export."
            )
        }
        if numeric.count > unresolved.count {
            warnings.append(
                "Incomplete legacy block context or registry spelling uses vanilla models for preview (\(numeric.count - unresolved.count) states). Missing skull types use a generic skull. Original numeric data is preserved; game export still requires complete context."
            )
        }
        let legacy = StructureContainer.alpha.matches(root)
        if legacy, !value.objects.isEmpty || value.entities?.isEmpty == false {
            warnings.append("Legacy object and item NBT is preserved. Opening does not certify a complete migration to modern Minecraft.")
        }
        let records = (legacy ? [root] : []) + value.objects.map(\.data) + (value.entities ?? [])
        if hasRecoveredFields(records) {
            warnings.append(
                "Repeated unnamed legacy NBT fields are preserved with their types in StructuraUnnamedFields; their original field names are unavailable.")
        }
        if hasRecoveredFields(records, field: unplacedField) {
            warnings.append(
                "Unplaced legacy entities are preserved with their original typed NBT. Their positions are unusable; they must be resolved before game export.")
        }
        return warnings
    }

    private static func hasRecoveredFields(_ records: [NBT], field: String = recoveryField) -> Bool {
        var stack = records
        while let node = stack.popLast() {
            switch node {
            case .compound(let fields):
                if fields[field] != nil { return true }
                stack.append(contentsOf: fields.values)
            case .list(_, let items): stack.append(contentsOf: items)
            default: break
            }
        }
        return false
    }

    package static func validateGameOutput(_ value: BlockClipboard) throws {
        try validateGameOutput(value.palette)
        try validateGameNBT(value.objects.map(\.data) + (value.entities ?? []))
    }

    package static func validateGameNBT(_ records: [NBT]) throws {
        guard !hasRecoveredFields(records), !hasRecoveredFields(records, field: unplacedField) else {
            throw WorldError.invalid(
                "Unresolved legacy NBT (unnamed fields or unplaced entities) must be resolved before game export or World Save; preserve it in a document")
        }
    }

    package static func validateGameOutput(_ palette: [BlockState]) throws {
        guard !palette.contains(where: { $0.name == unresolvedName }) else {
            throw WorldError.invalid("Resolve legacy numeric placeholders before game export; they are preserved for editing, not playable Minecraft blocks")
        }
    }
}
