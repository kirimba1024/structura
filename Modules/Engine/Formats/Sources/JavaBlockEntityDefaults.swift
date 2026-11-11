import Foundation
import WorldModel

package enum JavaBlockEntityDefaults {
    private static let profiles: Result<[Int: NBT], Error> = Result {
        guard let file = Bundle.module.url(forResource: "JavaBlockEntityDefaults.nbt", withExtension: "gz") else {
            throw WorldError.invalid("Verified Java block data defaults are missing")
        }
        var reader = NBTReader(try Inflater.decode(Data(contentsOf: file)))
        guard case .compound(let versions) = try reader.read(), !versions.isEmpty else {
            throw WorldError.invalid("Verified Java block data defaults are invalid")
        }
        var result: [Int: NBT] = [:]
        for (key, value) in versions {
            guard let version = Int(key), case .compound? = value["defaults"], case .compound? = value["variants"] else {
                throw WorldError.invalid("Verified Java block data profile is invalid")
            }
            result[version] = value
        }
        return result
    }

    package static func containsData(in states: [BlockState]) throws -> Bool {
        guard states.contains(where: { $0.name.hasPrefix("minecraft:") }) else { return false }
        let profiles = try Self.profiles.get()
        return states.contains { state in profiles.values.contains { $0["defaults"]?[state.name] != nil } }
    }

    package static func data(for state: BlockState, dataVersion: Int, requiresVerifiedVersion: Bool = true) throws -> NBT? {
        guard state.name.hasPrefix("minecraft:") else { return nil }
        let profiles = try Self.profiles.get()
        guard let profile = profiles[dataVersion], let value = profile["defaults"]?[state.name] else {
            if requiresVerifiedVersion, profiles.values.contains(where: { $0["defaults"]?[state.name] != nil }) {
                throw WorldError.invalid("Block data defaults for \(state.name) are not verified for DataVersion \(dataVersion)")
            }
            return nil
        }
        guard case .compound = value else {
            throw WorldError.invalid("\(state.name) needs movement data from an existing piston; use an exact copy")
        }
        let registry = try JavaBlockRegistry.schema(dataVersion: dataVersion)
        if let reason = registry.restriction(state) { throw WorldError.invalid(reason) }
        guard let variants = profile["variants"]?[state.name], case .compound(let defaults)? = variants["properties"] else { return value }
        var properties: [String: String] = [:]
        for (key, value) in defaults { if let text = value.text { properties[key] = text } }
        properties.merge(state.properties) { _, chosen in chosen }
        let key = properties.sorted { $0.key < $1.key }.map { $0.key + "=" + $0.value }.joined(separator: ",")
        return variants["values"]?[key] ?? value
    }
}
