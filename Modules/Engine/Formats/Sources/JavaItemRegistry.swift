import Foundation
import Minecraft
import WorldModel

package enum JavaItemRegistry {
    private struct Profile: Decodable, Sendable {
        let version: String
        let dataVersion: Int
        let names: Set<String>
    }

    private static let profiles = Result<[Int: Profile], Error> {
        guard let file = Bundle.module.url(forResource: "JavaItemRegistries", withExtension: "json.gz") else {
            throw WorldError.invalid("Verified Minecraft item registries are missing")
        }
        let values = try JSONDecoder().decode([Profile].self, from: Inflater.decode(Data(contentsOf: file)))
        guard !values.isEmpty, Set(values.map(\.dataVersion)).count == values.count,
            values.allSatisfy({ $0.dataVersion > 0 && $0.names.contains("minecraft:diamond") && $0.names.contains("minecraft:debug_stick") })
        else { throw WorldError.invalid("Verified Minecraft item registries are invalid") }
        return Dictionary(uniqueKeysWithValues: values.map { ($0.dataVersion, $0) })
    }

    package static func names(gameVersion: Int) throws -> Set<String> {
        guard let profile = try profiles.get()[gameVersion] else {
            throw WorldError.invalid("Cannot verify items for this Minecraft version. Your input is kept.")
        }
        return profile.names
    }

    package static func validateChoice(_ name: String, previous: String?, gameVersion: Int, fromCatalog: Bool) throws {
        guard name.hasPrefix("minecraft:") else { return }
        guard name != "minecraft:air" else { throw WorldError.invalid("Air is not an inventory item. Use Remove to clear this slot.") }
        guard previous.flatMap({ try? ItemStackSchema.identifier($0) }) != name else { return }
        let values = try profiles.get()
        guard fromCatalog || values.values.contains(where: { $0.names.contains(name) }) else { return }
        guard let profile = values[gameVersion] else {
            if !fromCatalog { return }
            throw WorldError.invalid("Cannot verify items for this Minecraft version. Your input is kept.")
        }
        guard profile.names.contains(name) else {
            throw WorldError.invalid("Minecraft \(profile.version) does not support \(name). Your input is kept.")
        }
    }
}
