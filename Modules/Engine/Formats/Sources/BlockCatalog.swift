import CryptoKit
import Foundation
import WorldModel

package struct BlockCatalog: Decodable, Sendable {
    private enum CodingKeys: String, CodingKey { case version, dataVersion, blocks, replaceable }
    package struct Definition: Decodable, Sendable {
        package let defaults: [String: String]
        package let properties: [String: [String]]
        package let type: String?
        package let variants: [String: String]?
        package init(defaults: [String: String], properties: [String: [String]], type: String? = nil, variants: [String: String]? = nil) {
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
    package let fingerprint: Data
    package static let shared: Result<Self, Error> = Result {
        guard let file = Bundle.module.url(forResource: "BlockStates", withExtension: "json") else { throw WorldError.invalid("The block catalog is missing") }
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: file))
    }

    package func state(_ identifier: String) throws -> BlockState {
        let state = try BlockState(identifier: identifier)
        guard let definition = blocks[state.name] else { throw WorldError.invalid("Unknown block in the Minecraft \(version) catalog: \(state.name)") }
        var properties = definition.defaults
        for (key, value) in state.properties {
            guard definition.properties[key]?.contains(value) == true else { throw WorldError.invalid("Invalid property for \(state.name): \(key)=\(value)") }
            properties[key] = value
        }
        return BlockState(name: state.name, properties: properties)
    }
    package static func resolve(_ identifier: String) throws -> BlockState { try shared.get().state(identifier) }
    package init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            version: try values.decode(String.self, forKey: .version), dataVersion: try values.decode(Int.self, forKey: .dataVersion),
            blocks: try values.decode([String: Definition].self, forKey: .blocks),
            replaceable: try values.decodeIfPresent(Set<String>.self, forKey: .replaceable))
    }

    package init(version: String, dataVersion: Int, blocks: [String: Definition], replaceable: Set<String>? = []) {
        self.version = version
        self.dataVersion = dataVersion
        self.blocks = blocks
        self.replaceable = replaceable
        var hash = SHA256()
        func add(_ value: String) {
            let bytes = Data(value.utf8)
            var count = UInt64(bytes.count).littleEndian
            withUnsafeBytes(of: &count) { hash.update(bufferPointer: $0) }
            hash.update(data: bytes)
        }
        func map(_ values: [String: String]) {
            add(String(values.count))
            for key in values.keys.sorted() {
                add(key)
                add(values[key]!)
            }
        }
        add(version)
        add(String(dataVersion))
        add(String(blocks.count))
        for name in blocks.keys.sorted() {
            let block = blocks[name]!
            add(name)
            map(block.defaults)
            add(String(block.properties.count))
            for key in block.properties.keys.sorted() {
                add(key)
                let values = block.properties[key]!
                add(String(values.count))
                for value in values { add(value) }
            }
            add(block.type == nil ? "0" : "1")
            if let type = block.type { add(type) }
            add(block.variants == nil ? "0" : "1")
            if let variants = block.variants { map(variants) }
        }
        add(replaceable == nil ? "0" : "1")
        if let replaceable {
            add(String(replaceable.count))
            for name in replaceable.sorted() { add(name) }
        }
        fingerprint = Data(hash.finalize())
    }
}

package enum BlockMaterialRequirement: Hashable, Sendable {
    case block
    case solid

    package func resolve(_ identifier: String) throws -> BlockState {
        let state = try BlockCatalog.resolve(identifier.trimmingCharacters(in: .whitespacesAndNewlines))
        guard self != .solid || !state.isAir && !state.isOmitted else {
            throw WorldError.invalid("Expand requires a solid fill material")
        }
        return state
    }

    package func accepts(_ identifier: String) -> Bool { (try? resolve(identifier)) != nil }

    package func unavailableReason(for identifier: String) -> String? {
        do {
            _ = try resolve(identifier)
            return nil
        } catch {
            return error.localizedDescription
        }
    }
}
