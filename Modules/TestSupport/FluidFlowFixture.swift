import Assets
import Foundation
import WorldModel

package struct FluidFlowFixture: Decodable, Sendable {
    package struct Cell: Decodable, Sendable {
        package let position: [Int]
        package let name: String
        package let properties: [String: String]
    }
    package struct Row: Decodable, Sendable {
        package let kind: String
        package let name: String
        package let flow: [Double]
        package let cells: [Cell]
        package func columns(at origin: BlockPosition) -> [ColumnAddress: ChunkColumn] {
            let values = Dictionary(
                uniqueKeysWithValues: cells.map { cell in
                    (origin + SIMD3(cell.position[0], cell.position[1], cell.position[2]), BlockState(name: cell.name, properties: cell.properties))
                })
            return MeshColumnsFixture.columns(values, around: origin)
        }
    }
    private enum CodingKeys: String, CodingKey {
        case minecraft, rows
        case clientSHA256 = "client_sha256"
    }
    private let minecraft: String
    private let clientSHA256: String
    package let rows: [Row]

    package static func load() throws -> Self {
        let url = try TestResources.repositoryURL("Modules/Engine/Meshing/Tests/Fixtures/NativeFluidFlow1211.json")
        let value = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
        guard value.minecraft == "1.21.1", value.clientSHA256 == "499f6897d1837516680f3114072d8106e11c9adcd933fe5cf051b551089b0c99",
            value.rows.count == 32,
            value.rows.allSatisfy({ $0.flow.count == 2 && $0.flow.allSatisfy(\.isFinite) && $0.cells.allSatisfy { $0.position.count == 3 } })
        else { throw WorldError.invalid("Native fluid flow fixture is incomplete") }
        return value
    }

    package static func materials() throws -> MaterialLibrary {
        let native = try TestResources.java1211Materials()
        var textures = native.textures
        for kind in ["water", "lava"] {
            for flow in [false, true] {
                let name = kind + (flow ? "_flow" : "_still")
                guard let layer = native.layers[name] else { throw WorldError.invalid("Native fluid texture is missing") }
                var rgba: [UInt8] = []
                rgba.reserveCapacity(1024)
                for i in 0..<256 {
                    if flow {
                        let red = UInt8(16 + (i % 16) * 14)
                        let green = UInt8(16 + (i / 16) * 14)
                        let blue: UInt8 = i % 16 < 8 ? 32 : 224
                        rgba.append(contentsOf: [red, green, blue, 255])
                    } else {
                        rgba.append(contentsOf: [24, 224, 48, 255])
                    }
                }
                textures[Int(layer)] = TexturePixels(name: name, rgba: rgba)
            }
        }
        return MaterialLibrary(
            textures: textures, layers: native.layers, models: native.models, objects: native.objects, biomes: native.biomes,
            guide: native.guide, surfaceRules: native.surfaceRules, blockCatalog: native.blockCatalog)
    }
}
