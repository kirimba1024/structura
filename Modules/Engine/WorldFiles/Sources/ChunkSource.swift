import Meshing
import MapsCore
import Foundation
import CryptoKit

package struct ChunkSource: Sendable {
    package let compression: UInt8
    package let payload: Data
    package let digest: Data
    package let external: Bool

    package init(compression: UInt8,payload: Data,external: Bool = false) {
        self.compression = compression; self.payload = payload
        self.external = external
        var hash = SHA256()
        hash.update(data: Data([compression])); hash.update(data: payload)
        digest = Data(hash.finalize())
    }
}
