import CryptoKit
import Foundation
import MapsCore
import Meshing
import WorldFiles
import WorldModel

package struct TerrainInputs: Sendable {
    package let address: ColumnAddress
    package let source: ChunkSource
    package let neighbors: [ColumnAddress: ChunkSource]
    package var entities: ChunkSource? = nil

    package func key(world: Data, materials: Data) -> Data {
        var hash = SHA256()
        hash.update(data: Data("Structura terrain recipe 32 native fluid solidity and final surface lighting\0".utf8))
        hash.update(data: world)
        hash.update(data: materials)
        for point in [address] + address.neighbors {
            hash.update(data: Data("\(point.x),\(point.z):".utf8))
            let value = point == address ? source : neighbors[point]
            hash.update(data: Data([value == nil ? 0 : 1]))
            if let value { hash.update(data: value.digest) }
        }
        hash.update(data: Data([entities == nil ? 0 : 1]))
        if let entities { hash.update(data: entities.digest) }
        return Data(hash.finalize())
    }
    package init(address: ColumnAddress, source: ChunkSource, neighbors: [ColumnAddress: ChunkSource], entities: ChunkSource? = nil) {
        self.address = address
        self.source = source
        self.neighbors = neighbors
        self.entities = entities
    }
}
