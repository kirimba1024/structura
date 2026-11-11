import Foundation
import Minecraft
import WorldModel

package enum JavaBlockRegistry {
    package struct Schema: Sendable {
        package let dataVersion: Int
        package let names: Set<String>
        package let definitions: [String: BlockCatalog.Definition]?

        package func replacingMaterial(of source: BlockState, with target: BlockState) throws -> BlockState {
            guard let original = definitions?[source.name], let destination = definitions?[target.name] else {
                throw WorldError.invalid(
                    "Material replacement needs verified block properties for DataVersion \(dataVersion). Use Exact state for an explicit replacement")
            }
            for (key, value) in source.properties where original.properties[key]?.contains(value) != true {
                throw WorldError.invalid("Cannot preserve unknown source property \(source.name)[\(key)=\(value)]")
            }
            var properties = destination.defaults
            for (key, value) in original.defaults.merging(source.properties, uniquingKeysWith: { _, saved in saved }) {
                if destination.properties[key]?.contains(value) == true { properties[key] = value }
            }
            for (key, value) in target.properties {
                guard destination.properties[key]?.contains(value) == true else {
                    throw WorldError.invalid("Invalid material property \(target.name)[\(key)=\(value)] for DataVersion \(dataVersion)")
                }
                properties[key] = value
            }
            return BlockState(name: target.name, properties: properties)
        }

        package func restriction(_ state: BlockState, preserving previous: BlockState? = nil) -> String? {
            let identifier = ResourceIdentifier(state.name)
            guard identifier.namespace == "minecraft" else { return nil }
            let sameName = previous.map { ResourceIdentifier($0.name) == identifier } ?? false
            if !names.contains(identifier.identifier) && !sameName {
                return "Block \(state.name) is absent from the known Java registry for destination DataVersion \(dataVersion). "
                    + "Choose a supported block or export the selection"
            }
            guard let definition = definitions?[identifier.identifier] else { return nil }
            for (key, value) in state.properties.sorted(by: { $0.key < $1.key }) {
                if definition.properties[key]?.contains(value) == true || sameName && previous?.properties[key] == value { continue }
                return "Invalid block property \(state.name)[\(key)=\(value)] for destination DataVersion \(dataVersion). "
                    + "Choose a supported state or export the selection"
            }
            return nil
        }
    }

    private static let current: Result<Set<String>, Error> = Result { Set(try BlockCatalog.shared.get().blocks.keys) }
    private static let historical: Result<[String: Set<String>], Error> = Result {
        try JavaTranslation.shared.get().tables.mapValues { Set($0.blocks.keys) }
    }
    private static let verified: Result<[Int: Schema], Error> = Result {
        guard let file = Bundle.module.url(forResource: "JavaBlockSchemas.json", withExtension: "gz") else {
            throw WorldError.invalid("Verified Java block schemas are missing")
        }
        let catalogs = try JSONDecoder().decode([String: BlockCatalog].self, from: Inflater.decode(Data(contentsOf: file)))
        guard !catalogs.isEmpty, catalogs.allSatisfy({ Int($0.key) == $0.value.dataVersion && !$0.value.blocks.isEmpty }) else {
            throw WorldError.invalid("Verified Java block schema versions are invalid")
        }
        return Dictionary(
            uniqueKeysWithValues: catalogs.values.map {
                ($0.dataVersion, Schema(dataVersion: $0.dataVersion, names: Set($0.blocks.keys), definitions: $0.blocks))
            })
    }

    package static func names(dataVersion: Int) throws -> Set<String> {
        guard dataVersion <= MinecraftTarget.dataVersion else {
            throw WorldError.invalid("Destination DataVersion \(dataVersion) is newer than this editor supports. Export a selection to edit it separately")
        }
        if dataVersion >= JavaTranslation.currentSchemaMinimum { return try current.get() }
        if let schema = try verified.get()[dataVersion] { return schema.names }
        let library = try JavaTranslation.shared.get()
        guard let version = library.versions.keys.compactMap(Int.init).filter({ $0 <= dataVersion }).max(),
            let id = library.versions[String(version)], let names = try historical.get()[id]
        else {
            throw WorldError.invalid("No Java block registry is known for DataVersion \(dataVersion). Export a selection to edit it separately")
        }
        return names
    }

    package static func schema(dataVersion: Int) throws -> Schema {
        let names = try names(dataVersion: dataVersion)
        if dataVersion == MinecraftTarget.dataVersion {
            return Schema(dataVersion: dataVersion, names: names, definitions: try BlockCatalog.shared.get().blocks)
        }
        if let schema = try verified.get()[dataVersion] { return schema }
        return Schema(dataVersion: dataVersion, names: names, definitions: nil)
    }
}
