import Formats
import Foundation
import WorldFiles
import WorldModel

package final class AtlasTerrainSource {
    package let address: ColumnAddress
    package let sections: [Int]
    package private(set) var decodedSections = 0
    package private(set) var sectionDecodeSeconds = 0.0
    private let nodes: [Int: NBT]
    private let template: [String: NBT]
    private let body: [String: NBT]
    private let wrapped: Bool
    private let sectionKey: String

    package init(_ source: ChunkSource, address: ColumnAddress) throws {
        self.address = address
        var reader = NBTReader(try AnvilReader.payload(source))
        guard case .compound(var root) = try reader.read(), case .compound(var body) = root["Level"] ?? .compound(root) else {
            throw WorldError.invalid("Atlas terrain root must be a compound")
        }
        let wrapped = root["Level"] != nil
        let sectionKey = body["sections"] == nil ? "Sections" : "sections"
        let originalSections = body[sectionKey]
        for key in ["Entities", "TileEntities", "block_entities"] { body.removeValue(forKey: key) }
        body[sectionKey] = .list(type: 10, [])
        if wrapped { root["Level"] = .compound(body) } else { root = body }
        _ = try AnvilReader.column(.compound(root), address: address, sourceBytes: 0, fingerprint: 0)
        guard case .list(let type, let items)? = originalSections, type == 10 || type == 0 && items.isEmpty else {
            throw WorldError.invalid("Invalid terrain section list")
        }
        var nodes: [Int: NBT] = [:]
        for item in items {
            guard let value = item["Y"]?.number, value >= -128, value < 128, value.rounded() == value,
                nodes[Int(value)] == nil
            else { throw WorldError.invalid("Invalid or duplicate atlas section Y") }
            nodes[Int(value)] = item
        }
        self.nodes = nodes
        sections = nodes.keys.sorted(by: >)
        template = root
        self.body = body
        self.wrapped = wrapped
        self.sectionKey = sectionKey
    }

    package func section(_ y: Int) throws -> (SectionPage, BiomePage?)? {
        guard let node = nodes[y] else { return nil }
        let at = ProcessInfo.processInfo.systemUptime
        defer { sectionDecodeSeconds += ProcessInfo.processInfo.systemUptime - at }
        var root = template
        var fields = body
        fields[sectionKey] = .list(type: 10, [node])
        if wrapped { root["Level"] = .compound(fields) } else { root = fields }
        let column = try AnvilReader.column(.compound(root), address: address, sourceBytes: 0, fingerprint: 0)
        decodedSections += 1
        return column.sections[y].map { ($0, column.biomes?[y]) }
    }
}
