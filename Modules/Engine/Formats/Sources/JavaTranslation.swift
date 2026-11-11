import Foundation
import Minecraft
import WorldModel

package struct JavaTranslation: Decodable, Sendable {
    package static let currentSchemaMinimum = 3953
    package struct Schema: Decodable, Sendable {
        package let blocks: [String: BlockCatalog.Definition]
        package let translations: [String: BedrockTranslation.Entry]
        package init(blocks: [String: BlockCatalog.Definition], translations: [String: BedrockTranslation.Entry]) {
            self.blocks = blocks
            self.translations = translations
        }
    }
    package let versions: [String: String]
    package let tables: [String: Schema]
    package static let shared: Result<Self, Error> = Result {
        guard let url = Bundle.module.url(forResource: "JavaHistorical.json", withExtension: "gz") else {
            throw WorldError.invalid("Java version tables are missing")
        }
        return try JSONDecoder().decode(Self.self, from: Inflater.decode(Data(contentsOf: url)))
    }

    package static func upgradeRestriction(_ value: BlockClipboard) -> String? {
        if value.dataVersion > MinecraftTarget.dataVersion { return "This source is newer than the Java \(MinecraftTarget.name) target" }
        if value.dataVersion < MinecraftTarget.dataVersion, !value.objects.isEmpty || value.entities?.isEmpty == false {
            return "This clipboard contains block entities or creatures. Their NBT cannot be upgraded safely; use a clipboard containing blocks only."
        }
        return nil
    }

    package static func upgrade(_ value: BlockClipboard, strict: Bool = true) throws -> (value: BlockClipboard, warnings: [String]) {
        try value.validate()
        if strict, let restriction = upgradeRestriction(value) { throw WorldError.invalid(restriction) }
        guard value.dataVersion < MinecraftTarget.dataVersion else {
            guard value.dataVersion == MinecraftTarget.dataVersion else {
                throw WorldError.invalid("This source is newer than the Java \(MinecraftTarget.name) target")
            }
            return (value, [])
        }
        var warnings = Set<String>()
        if !value.objects.isEmpty || value.entities?.isEmpty == false {
            warnings.insert("Entity NBT is preserved with its original types; entity schemas require version-specific review")
        }
        let palette: [BlockState]
        if value.dataVersion >= currentSchemaMinimum {
            palette = try value.palette.map { try BlockCatalog.resolve($0.identifier) }
        } else {
            let library = try shared.get()
            guard let version = library.versions.keys.compactMap(Int.init).filter({ $0 <= value.dataVersion }).max(),
                let id = library.versions[String(version)], let schema = library.tables[id]
            else { throw WorldError.invalid("Java upgrade supports flattened structures from 1.13 onward") }
            let definitions = try JavaBlockRegistry.schema(dataVersion: value.dataVersion).definitions ?? schema.blocks
            palette = try value.palette.map { state in
                guard let definition = definitions[state.name] else {
                    throw WorldError.invalid("Block is unknown in source DataVersion \(value.dataVersion): \(state.name)")
                }
                var properties = definition.defaults
                for (key, value) in state.properties {
                    guard definition.properties[key]?.contains(value) == true else { throw WorldError.invalid("Invalid source state: \(state.identifier)") }
                    properties[key] = value
                }
                let source = BlockState(name: state.name, properties: properties)
                if let entry = schema.translations[source.identifier] {
                    warnings.formUnion(entry.warnings)
                    return try BlockState(identifier: entry.state)
                }
                return source
            }
        }
        guard !strict || warnings.isEmpty else { throw WorldError.invalid("Strict version conversion refused: " + warnings.sorted().joined(separator: "; ")) }
        let result = BlockClipboard(
            dataVersion: MinecraftTarget.dataVersion, size: value.size, palette: palette, indices: value.indices, objects: value.objects,
            entities: value.entities, entityScope: value.anchorScope)
        return (try result.compactingPalette(), warnings.sorted())
    }
    package init(versions: [String: String], tables: [String: Schema]) {
        self.versions = versions
        self.tables = tables
    }
}
