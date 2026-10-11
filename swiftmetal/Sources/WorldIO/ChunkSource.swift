import Foundation
import CryptoKit

struct ChunkSource: Sendable {
    let compression: UInt8
    let payload: Data
    let digest: Data
    let external: Bool

    init(compression: UInt8,payload: Data,external: Bool = false) {
        self.compression = compression; self.payload = payload
        self.external = external
        var hash = SHA256()
        hash.update(data: Data([compression])); hash.update(data: payload)
        digest = Data(hash.finalize())
    }
}
