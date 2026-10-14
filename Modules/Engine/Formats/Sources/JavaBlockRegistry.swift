import Minecraft
import WorldModel
import Foundation

package enum JavaBlockRegistry {
    package struct Schema: Sendable {
        package let dataVersion: Int
        package let names: Set<String>
        package let definitions: [String: BlockCatalog.Definition]?

        package func restriction(_ state: BlockState,preserving previous: BlockState? = nil) -> String? {
            let identifier = ResourceIdentifier(state.name)
            guard identifier.namespace == "minecraft" else { return nil }
            let sameName = previous.map { ResourceIdentifier($0.name) == identifier } ?? false
            if !names.contains(identifier.identifier) && !sameName {
                return "Block \(state.name) is absent from the known Java registry for destination DataVersion \(dataVersion). "
                    + "Choose a supported block or export the selection"
            }
            guard let definition = definitions?[identifier.identifier] else { return nil }
            for (key,value) in state.properties.sorted(by: { $0.key < $1.key }) {
                if definition.properties[key]?.contains(value) == true || sameName && previous?.properties[key] == value { continue }
                return "Invalid block property \(state.name)[\(key)=\(value)] for destination DataVersion \(dataVersion). "
                    + "Choose a supported state or export the selection"
            }
            return nil
        }
    }

    private static let current: Result<Set<String>,Error> = Result { Set(try BlockCatalog.shared.get().blocks.keys) }
    private static let historical: Result<[String: Set<String>],Error> = Result {
        try JavaTranslation.shared.get().tables.mapValues { Set($0.blocks.keys) }
    }

    package static func names(dataVersion: Int) throws -> Set<String> {
        guard dataVersion <= MinecraftTarget.dataVersion else {
            throw WorldError.invalid("Destination DataVersion \(dataVersion) is newer than this editor supports. Export a selection to edit it separately")
        }
        if dataVersion >= JavaTranslation.currentSchemaMinimum { return try current.get() }
        let library = try JavaTranslation.shared.get()
        guard let version = library.versions.keys.compactMap(Int.init).filter({ $0 <= dataVersion }).max(),
              let id = library.versions[String(version)],let names = try historical.get()[id] else {
            throw WorldError.invalid("No Java block registry is known for DataVersion \(dataVersion). Export a selection to edit it separately")
        }
        return names
    }

    package static func schema(dataVersion: Int) throws -> Schema {
        let names = try names(dataVersion: dataVersion)
        let definitions = dataVersion == MinecraftTarget.dataVersion ? try BlockCatalog.shared.get().blocks : nil
        return Schema(dataVersion: dataVersion,names: names,definitions: definitions)
    }
}
