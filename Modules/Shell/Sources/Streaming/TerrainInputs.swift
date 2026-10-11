import WorldModel
import Foundation
import CryptoKit

struct TerrainInputs: Sendable {
    let address: ColumnAddress
    let source: ChunkSource
    let neighbors: [ColumnAddress: ChunkSource]
    var entities: ChunkSource? = nil

    func key(world: Data,materials: Data) -> Data {
        var hash = SHA256()
        hash.update(data: Data("Structura terrain recipe 21\0".utf8))
        hash.update(data: world)
        hash.update(data: materials)
        for point in [address]+address.neighbors {
            hash.update(data: Data("\(point.x),\(point.z):".utf8))
            let value = point == address ? source : neighbors[point]
            hash.update(data: Data([value == nil ? 0 : 1]))
            if let value { hash.update(data: value.digest) }
        }
        hash.update(data: Data([entities == nil ? 0 : 1]))
        if let entities { hash.update(data: entities.digest) }
        return Data(hash.finalize())
    }
}
