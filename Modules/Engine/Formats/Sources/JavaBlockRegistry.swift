import Minecraft
import WorldModel
import Foundation

package enum JavaBlockRegistry {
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
}
