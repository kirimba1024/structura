import Foundation
import CryptoKit

struct ChunkSource: Sendable {
    let compression: UInt8
    let payload: Data
    let digest: Data

    init(compression: UInt8,payload: Data) {
        self.compression = compression; self.payload = payload
        var hash = SHA256()
        hash.update(data: Data([compression])); hash.update(data: payload)
        digest = Data(hash.finalize())
    }
}

