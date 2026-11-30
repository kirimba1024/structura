import Meshing
import WorldModel
import simd

struct TerrainDrawOrder {
    private var position: SIMD2<Double>?
    private var addresses: [ColumnAddress] = []

    mutating func invalidate() { position = nil }

    mutating func ordered<Columns: Sequence>(_ columns: Columns, at camera: SIMD3<Double>) -> [ColumnAddress]
    where Columns.Element == ColumnAddress {
        let position = SIMD2(camera.x, camera.z)
        guard self.position != position else { return addresses }
        self.position = position
        func distance(_ address: ColumnAddress) -> Double {
            let delta = SIMD2(Double(address.x * 16 + 8), Double(address.z * 16 + 8)) - position
            return simd_length_squared(delta)
        }
        addresses = columns.map { (address: $0, distance: distance($0)) }.sorted { $0.distance < $1.distance }.map(\.address)
        return addresses
    }
}
