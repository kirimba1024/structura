import Foundation
import WorldModel

package struct BedrockTranslation: Decodable, Sendable {
    package struct Entry: Decodable, Sendable {
        package let state: String
        package let warnings: [String]
        package init(state: String, warnings: [String]) {
            self.state = state
            self.warnings = warnings
        }
    }
    package let bedrockVersion: Int
    package let javaVersion: Int
    package let states: [String: Entry]
    package static let shared: Result<Self, Error> = Result {
        guard let file = Bundle.module.url(forResource: "BedrockStates.json", withExtension: "gz") else {
            throw WorldError.invalid("Bedrock state table is missing")
        }
        return try JSONDecoder().decode(Self.self, from: Inflater.decode(Data(contentsOf: file)))
    }
    package static func key(_ value: NBT) throws -> String {
        guard let name = value["name"]?.text, case .compound(let fields) = value["states"] ?? .compound([:]) else {
            throw WorldError.invalid("Invalid Bedrock block state")
        }
        return try name + "[" + fields.keys.sorted().map { $0 + "=" + (try SNBT.encode(fields[$0]!)) }.joined(separator: ",") + "]"
    }
    package struct Historical: Decodable, Sendable {
        package let overrides: [String: Entry]
        package let absent: Set<String>
        package init(overrides: [String: Entry], absent: Set<String>) {
            self.overrides = overrides
            self.absent = absent
        }
    }
    package static let historical: Result<[Int: Historical], Error> = Result {
        guard let file = Bundle.module.url(forResource: "BedrockHistorical.json", withExtension: "gz") else {
            throw WorldError.invalid("Historical Bedrock tables are missing")
        }
        let tables = try JSONDecoder().decode([String: Historical].self, from: Inflater.decode(Data(contentsOf: file)))
        return Dictionary(
            uniqueKeysWithValues: try tables.map { key, value in
                guard let version = Int(key) else { throw WorldError.invalid("Invalid historical Bedrock version") }
                return (version, value)
            })
    }
    package func entry(_ value: NBT) throws -> Entry? {
        guard let version = value["version"]?.integer else { return nil }
        guard version <= bedrockVersion else { throw WorldError.invalid("Bedrock source is newer than the supported 1.21 schema") }
        let key = try Self.key(value)
        if version == bedrockVersion { return states[key] }
        let tables = try Self.historical.get()
        guard let schema = tables.keys.filter({ $0 <= version }).max(), let table = tables[schema] else {
            throw WorldError.invalid("Bedrock source predates the supported block-state schemas")
        }
        if let entry = table.overrides[key] { return entry }
        return table.absent.contains(key) ? nil : states[key]
    }
    package static let reverse: Result<[BlockState: NBT], Error> = Result { try reverse(allowLoss: false) }
    package static let lossyReverse: Result<[BlockState: NBT], Error> = Result { try reverse(allowLoss: true) }
    private static func reverse(allowLoss: Bool) throws -> [BlockState: NBT] {
        let table = try shared.get()
        var result: [BlockState: NBT] = [:]
        for key in table.states.keys.sorted(by: { a, b in
            let first = table.states[a]!.warnings.count
            let second = table.states[b]!.warnings.count
            return first == second ? a < b : first < second
        }) {
            let entry = table.states[key]!
            guard allowLoss || entry.warnings.isEmpty else { continue }
            let state = try BlockState(identifier: entry.state)
            guard result[state] == nil, let bracket = key.firstIndex(of: "[") else { continue }
            let name = String(key[..<bracket])
            let body = key[key.index(after: bracket)..<key.index(before: key.endIndex)]
            var values: [String: NBT] = [:]
            for pair in body.split(separator: ",") {
                guard let equals = pair.firstIndex(of: "=") else { throw WorldError.invalid("Invalid Bedrock property table") }
                values[String(pair[..<equals])] = try SNBT.decode("{value:" + String(pair[pair.index(after: equals)...]) + "}")["value"]
            }
            let fields = NBT.compound(values)
            result[state] = .compound(["name": .string(name), "states": fields, "version": .int(Int32(table.bedrockVersion))])
        }
        return result
    }
    package init(bedrockVersion: Int, javaVersion: Int, states: [String: Entry]) {
        self.bedrockVersion = bedrockVersion
        self.javaVersion = javaVersion
        self.states = states
    }
}
