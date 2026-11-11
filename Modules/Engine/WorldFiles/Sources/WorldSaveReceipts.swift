import CryptoKit
import Document
import Foundation
import WorldModel

package struct WorldSaveReceipts {
    private struct Parts {
        var terrain: Data?
        var entities: Data?
        let vacant: Data?

        var digest: Data? {
            terrain.map { Data(SHA256.hash(data: $0 + (entities ?? Data()))) } ?? vacant
        }
    }

    private let original: [ColumnAddress: Parts]
    private let external: [URL: (address: ColumnAddress, compression: UInt8)]

    package init(world: URL, sources: [ColumnAddress: Data], absentVersions: [ColumnAddress: Int]) throws {
        let reader = AnvilReader(world: world)
        var parts: [ColumnAddress: Parts] = [:]
        var external: [URL: (address: ColumnAddress, compression: UInt8)] = [:]
        for (address, digest) in sources {
            let version = absentVersions[address] ?? DocumentSource.vacantVersion(digest)
            let terrain = try reader.source(address)
            let entities = try reader.source(address, folder: "entities")
            let value = Parts(
                terrain: terrain?.digest, entities: entities?.digest,
                vacant: version.map { DocumentSource.vacant(address, version: $0).digest })
            guard value.digest == digest else { throw WorldError.invalid("The source changed before writing") }
            parts[address] = value
            for (folder, source) in [("region", terrain), ("entities", entities)] {
                if let source, source.external {
                    let file = world.appendingPathComponent(folder).appendingPathComponent("c.\(address.x).\(address.z).mcc")
                    external[file] = (address, source.compression)
                }
            }
        }
        original = parts
        self.external = external
    }

    package func sources(after writes: [FileWrite]) -> [ColumnAddress: Data] {
        var parts = original
        for write in writes {
            let folder = write.file.deletingLastPathComponent().lastPathComponent
            guard folder == "region" || folder == "entities" else { continue }
            if let entry = external[write.file], let data = write.data, var value = parts[entry.address] {
                let digest = ChunkSource(compression: entry.compression, payload: data).digest
                if folder == "region" { value.terrain = digest } else { value.entities = digest }
                parts[entry.address] = value
            }
            for address in Set(write.chunkDigests.keys).union(write.removed) {
                guard var value = parts[address] else { continue }
                let digest = write.chunkDigests[address]
                if folder == "region" { value.terrain = digest } else { value.entities = digest }
                parts[address] = value
            }
        }
        return parts.compactMapValues(\.digest)
    }
}
