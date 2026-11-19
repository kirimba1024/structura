import Foundation
import WorldModel

package struct NativeFluidOracle: Decodable, Sendable {
    package struct Row: Decodable, Sendable {
        package let kind: String
        package let level: Int
        package let wall: String
        package let properties: [String: String]
        package let solid: Bool
        package let above: Bool
        package let heights: [Float]
        package let packed: [UInt32]
    }
    private enum CodingKeys: String, CodingKey {
        case minecraft, rows
        case clientSHA256 = "client_sha256"
    }
    package let minecraft: String
    package let clientSHA256: String
    package let rows: [Row]
    package static func load() throws -> Self {
        let path = try TestResources.repositoryURL("Modules/Engine/Meshing/Tests/Fixtures/NativeFluidCorners1211.json")
        let value = try JSONDecoder().decode(Self.self, from: Data(contentsOf: path))
        guard value.minecraft == "1.21.1", value.clientSHA256 == "499f6897d1837516680f3114072d8106e11c9adcd933fe5cf051b551089b0c99",
            value.rows.count == 43, value.rows.allSatisfy({ $0.heights.count == 4 && $0.packed.count == 4 && $0.packed.allSatisfy { $0 <= 127 } })
        else { throw WorldError.invalid("Native fluid corner fixture is incomplete") }
        return value
    }
    package func row(kind: String, level: Int, wall: BlockState, above: Bool = false) throws -> Row {
        guard
            let result = rows.first(where: {
                $0.kind == kind && $0.level == level && $0.wall == wall.name && $0.properties == wall.properties && $0.above == above
            })
        else { throw WorldError.invalid("Native fluid corner fixture is missing a requested state") }
        return result
    }
}
