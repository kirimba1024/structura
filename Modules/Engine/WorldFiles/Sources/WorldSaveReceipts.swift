import Document
import Foundation
import WorldModel

package struct WorldSaveReceipts {
    private struct Parts {
        var terrain: Data?
        var entities: Data?
        let vacant: Data?

        var existingDigest: Data? { terrain.map { AnvilReader.documentDigest(terrainDigest: $0, entityDigest: entities) } }
        var digest: Data? { existingDigest ?? vacant }
    }

    private let original: [ColumnAddress: Parts]
    private let external: [URL: (address: ColumnAddress, compression: UInt8)]

    package init(
        backing: DocumentPersistence, sources: [ColumnAddress: Data], absentVersions: [ColumnAddress: Int],
        readSource: (AnvilReader, ColumnAddress, String) throws -> ChunkSource? = { try $0.source($1, folder: $2) }
    ) throws {
        let reader = AnvilReader(world: backing.url)
        var parts: [ColumnAddress: Parts] = [:]
        var external: [URL: (address: ColumnAddress, compression: UInt8)] = [:]
        try backing.checkSourceDigests(sources) { address, absentVersion in
            let version = absentVersions[address] ?? absentVersion
            let terrain = try readSource(reader, address, "region")
            let entities = try readSource(reader, address, "entities")
            guard terrain != nil || version == absentVersion else { throw WorldError.invalid("The source changed before writing") }
            let value = Parts(
                terrain: terrain?.digest, entities: entities?.digest,
                vacant: version.map { DocumentSource.vacant(address, version: $0).digest })
            parts[address] = value
            for (folder, source) in [("region", terrain), ("entities", entities)] {
                if let source, source.external {
                    let file = backing.url.appendingPathComponent(folder).appendingPathComponent("c.\(address.x).\(address.z).mcc")
                    external[file] = (address, source.compression)
                }
            }
            return value.existingDigest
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
