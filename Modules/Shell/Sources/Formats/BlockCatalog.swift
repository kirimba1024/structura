import WorldModel
import Foundation

struct BlockCatalog: Decodable, Sendable {
    struct Definition: Decodable, Sendable {
        let defaults: [String: String]
        let properties: [String: [String]]
    }
    let version: String
    let dataVersion: Int
    let blocks: [String: Definition]
    static let shared: Result<Self,Error> = Result {
        guard let file = Bundle.module.url(forResource: "BlockStates",withExtension: "json") else { throw WorldError.invalid("The block catalog is missing") }
        return try JSONDecoder().decode(Self.self,from: Data(contentsOf: file))
    }

    func state(_ identifier: String) throws -> BlockState {
        let state = try BlockState(identifier: identifier)
        guard let definition = blocks[state.name] else { throw WorldError.invalid("Unknown block in the Minecraft \(version) catalog: \(state.name)") }
        var properties = definition.defaults
        for (key,value) in state.properties {
            guard definition.properties[key]?.contains(value) == true else { throw WorldError.invalid("Invalid property for \(state.name): \(key)=\(value)") }
            properties[key] = value
        }
        return BlockState(name: state.name,properties: properties)
    }
    static func resolve(_ identifier: String) throws -> BlockState { try shared.get().state(identifier) }
}
