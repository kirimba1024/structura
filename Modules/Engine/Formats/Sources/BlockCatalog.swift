import WorldModel
import Foundation

package struct BlockCatalog: Decodable, Sendable {
    package struct Definition: Decodable, Sendable {
        package let defaults: [String: String]
        package let properties: [String: [String]]
        package let type: String?
        package let variants: [String:String]?
        package init(defaults: [String: String], properties: [String: [String]],type: String? = nil,variants: [String:String]? = nil) {
            self.defaults = defaults
            self.properties = properties
            self.type = type
            self.variants = variants
        }
    }
    package let version: String
    package let dataVersion: Int
    package let blocks: [String: Definition]
    package let replaceable: Set<String>?
    package static let shared: Result<Self,Error> = Result {
        guard let file = Bundle.module.url(forResource: "BlockStates",withExtension: "json") else { throw WorldError.invalid("The block catalog is missing") }
        return try JSONDecoder().decode(Self.self,from: Data(contentsOf: file))
    }

    package func state(_ identifier: String) throws -> BlockState {
        let state = try BlockState(identifier: identifier)
        guard let definition = blocks[state.name] else { throw WorldError.invalid("Unknown block in the Minecraft \(version) catalog: \(state.name)") }
        var properties = definition.defaults
        for (key,value) in state.properties {
            guard definition.properties[key]?.contains(value) == true else { throw WorldError.invalid("Invalid property for \(state.name): \(key)=\(value)") }
            properties[key] = value
        }
        return BlockState(name: state.name,properties: properties)
    }
    package static func resolve(_ identifier: String) throws -> BlockState { try shared.get().state(identifier) }
    package init(version: String, dataVersion: Int, blocks: [String: Definition],replaceable: Set<String> = []) {
        self.version = version
        self.dataVersion = dataVersion
        self.blocks = blocks
        self.replaceable = replaceable
    }
}
