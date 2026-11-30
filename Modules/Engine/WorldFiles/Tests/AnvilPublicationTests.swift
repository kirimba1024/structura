import Document
import Formats
import TestSupport
import WorldFiles
import WorldModel
import XCTest

final class AnvilPublicationTests: XCTestCase {
    func testEveryExternalReplacementFailureKeepsTheCodecReceiptsAndNeighbors() throws {
        let updated = try payload(noiseCount: 1_100_000)
        for compression: UInt8 in [1, 2, 3, 4] {
            for step in 0..<2 {
                for after in [false, true] {
                    try checkPublication(compression: compression, external: true, updated: updated, step: step, after: after)
                }
            }
        }
    }

    func testBothSidesOfThe255SectorBoundarySurviveEveryPublicationFailure() throws {
        let inside = try payload(noiseCount: 255 * 4096 - 4096)
        let outside = try payload(noiseCount: 255 * 4096 + 4096)
        XCTAssertEqual((try Deflater.encode(inside).count + 5 + 4095) / 4096, 255)
        XCTAssertGreaterThan(try Deflater.encode(outside).count + 5, 255 * 4096)
        for compression: UInt8 in [1, 2, 3, 4] {
            for external in [false, true] {
                for updated in [inside, outside] {
                    let steps = external || updated == outside ? 2 : 1
                    for step in 0..<steps {
                        for after in [false, true] {
                            try checkPublication(compression: compression, external: external, updated: updated, step: step, after: after)
                        }
                    }
                }
            }
        }
    }

    func testUnsupportedExternalCodecRefusesPreparationWithoutPublishingFiles() throws {
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        let region = fixture.world.appendingPathComponent("region/r.0.0.mca")
        let external = fixture.world.appendingPathComponent("region/c.0.0.mcc")
        var bytes = try Data(contentsOf: region)
        let sector = bytes.prefix(3).reduce(0) { $0 << 8 | Int($1) }
        bytes.replaceSubrange(sector * 4096..<sector * 4096 + 5, with: [0, 0, 0, 1, 0x85])
        try bytes.write(to: region)
        let original = Data([1, 2, 3])
        try original.write(to: external)
        let updated = try payload(noiseCount: 1_100_000)
        XCTAssertThrowsError(try AnvilWriter.prepare([SaveWorldFixture.first: updated], to: region.deletingLastPathComponent())) {
            XCTAssertTrue($0.localizedDescription.contains("Cannot safely replace external chunk compression 5"))
        }
        XCTAssertEqual(try Data(contentsOf: region), bytes)
        XCTAssertEqual(try Data(contentsOf: external), original)
    }

    func testRetryKeepsANewReferencedExternalPayloadAndCanRemoveAnUnpublishedOne() throws {
        let firstPayload = try payload(noiseCount: 1_060_000)
        let secondPayload = try payload(noiseCount: 1_070_000)
        for failBeforeRegion in [false, true] {
            let fixture = try SaveWorldFixture()
            defer { fixture.remove() }
            let address = SaveWorldFixture.first
            let reader = AnvilReader(world: fixture.world)
            let backing = DocumentPersistence.world(fixture.world)
            let region = reader.regions.appendingPathComponent("r.0.0.mca")
            let external = reader.regions.appendingPathComponent("c.0.0.mcc")
            let inline = try NBTWriter.encode(XCTUnwrap(fixture.original[address]))
            try AnvilWriter.write([address: firstPayload], to: reader.regions)
            XCTAssertTrue(try XCTUnwrap(reader.source(address)).external)
            let lease = try SaveLease(document: fixture.world, isWorld: true)
            defer { lease.release() }
            let sources = [address: try XCTUnwrap(backing.source(address)).digest]
            let interrupted = DocumentWrite(
                backing: backing, writes: try AnvilWriter.prepare([address: inline], to: reader.regions), lease: lease
            ) { write in
                if write.file == external { throw WorldError.invalid("Injected cleanup failure") }
                try write.install()
            }
            var first: SaveInstallation?
            do { _ = try interrupted.install(sources: sources, absentVersions: [:]) } catch let error as SaveInstallationFailure { first = error.installation }
            let partial = try XCTUnwrap(first)
            let retry = DocumentWrite(
                backing: try XCTUnwrap(partial.backing as? DocumentPersistence),
                writes: try AnvilWriter.prepare([address: secondPayload], to: reader.regions), lease: lease
            ) { write in
                if failBeforeRegion, write.file == region { throw WorldError.invalid("Injected region failure") }
                try write.install()
            }
            let second: SaveInstallation
            do {
                second = try retry.install(sources: partial.sources, absentVersions: [:])
                XCTAssertFalse(failBeforeRegion)
            } catch let error as SaveInstallationFailure {
                XCTAssertTrue(failBeforeRegion)
                second = error.installation
            }
            let check = DocumentWrite(backing: try XCTUnwrap(second.backing as? DocumentPersistence), writes: [], lease: lease)
            let last = try check.install(sources: second.sources, absentVersions: [:])
            XCTAssertEqual(last.files, failBeforeRegion ? [SavedFileChange(file: external, removed: true)] : [])
            XCTAssertEqual(FileManager.default.fileExists(atPath: external.path), !failBeforeRegion)
            XCTAssertEqual(try AnvilReader.payload(XCTUnwrap(reader.source(address))), failBeforeRegion ? inline : secondPayload)
        }
    }

    private func checkPublication(compression: UInt8, external: Bool, updated: Data, step: Int, after: Bool) throws {
        let label = "codec=\(compression), external=\(external), bytes=\(updated.count), step=\(step), after=\(after)"
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        let address = SaveWorldFixture.first
        let reader = AnvilReader(world: fixture.world)
        let region = fixture.world.appendingPathComponent("region/r.0.0.mca")
        let externalFile = fixture.world.appendingPathComponent("region/c.0.0.mcc")
        let original = try NBTWriter.encode(XCTUnwrap(fixture.original[address]))
        let encoded: Data
        switch compression {
        case 1: encoded = try Deflater.encode(original, gzip: true)
        case 2: encoded = try Deflater.encode(original)
        case 4: encoded = try LZ4Chunk.encode(original)
        default: encoded = original
        }
        var bytes = try Data(contentsOf: region)
        if external {
            let sector = bytes.prefix(3).reduce(0) { $0 << 8 | Int($1) }
            bytes.replaceSubrange(sector * 4096..<sector * 4096 + 5, with: [0, 0, 0, 1, 128 | compression])
            try encoded.write(to: externalFile)
        } else {
            let sector = bytes.count / 4096
            let count = (encoded.count + 5 + 4095) / 4096
            var record = Data()
            var length = UInt32(encoded.count + 1).bigEndian
            withUnsafeBytes(of: &length) { record.append(contentsOf: $0) }
            record.append(compression)
            record.append(encoded)
            record.append(Data(repeating: 0, count: count * 4096 - record.count))
            bytes.append(record)
            var location = UInt32(sector << 8 | count).bigEndian
            withUnsafeBytes(of: &location) { bytes.replaceSubrange(0..<4, with: $0) }
        }
        try bytes.write(to: region)
        XCTAssertEqual(try AnvilReader.payload(XCTUnwrap(reader.source(address))), original, label)
        let entities = try Data(contentsOf: fixture.world.appendingPathComponent("entities/r.0.0.mca"))
        let poi = try Data(contentsOf: fixture.world.appendingPathComponent("poi/r.0.0.mca"))
        let backing = DocumentPersistence.world(fixture.world)
        let sources = [address: try XCTUnwrap(backing.source(address)).digest]
        let writes = try AnvilWriter.prepare([address: updated], to: region.deletingLastPathComponent())
        let target = writes[step].file
        let lease = try SaveLease(document: fixture.world, isWorld: true)
        defer { lease.release() }
        let prepared = DocumentWrite(backing: backing, writes: writes, lease: lease) { write in
            if write.file == target, !after { throw WorldError.invalid("Injected before install") }
            try write.install()
            if write.file == target { throw WorldError.invalid("Injected after install") }
        }
        var receipt = sources
        do {
            _ = try prepared.install(sources: sources, absentVersions: [:])
            XCTFail("Expected a save failure: \(label)")
        } catch let failure as SaveInstallationFailure {
            receipt = failure.installation.sources
            XCTAssertEqual(failure.installation.files, Array(writes.prefix(step + (after ? 1 : 0))).map(\.savedChange), label)
        } catch {
            XCTAssertEqual(step, 0, label)
            XCTAssertFalse(after, label)
        }
        let reopened = AnvilReader(world: fixture.world)
        XCTAssertNotNil(try reopened.read(address), label)
        let current = try AnvilReader.payload(XCTUnwrap(reopened.source(address)))
        let published = writes.prefix(step + (after ? 1 : 0))
        let changed = published.contains { $0.file == region || external && $0.file == externalFile }
        XCTAssertEqual(current, changed ? updated : original, label)
        XCTAssertEqual(receipt, [address: try XCTUnwrap(DocumentPersistence.world(fixture.world).source(address)).digest], label)
        let retryWrites = try AnvilWriter.prepare([address: updated], to: region.deletingLastPathComponent())
        let retry = DocumentWrite(backing: backing, writes: retryWrites, lease: lease)
        let installed = try retry.install(sources: receipt, absentVersions: [:])
        let saved = try XCTUnwrap(AnvilReader(world: fixture.world).source(address))
        XCTAssertEqual(try AnvilReader.payload(saved), updated, label)
        XCTAssertEqual(installed.sources, [address: try XCTUnwrap(DocumentPersistence.world(fixture.world).source(address)).digest], label)
        XCTAssertEqual(try AnvilReader.payload(XCTUnwrap(reader.source(SaveWorldFixture.neighbor))), fixture.neighborPayload, label)
        XCTAssertEqual(try Data(contentsOf: fixture.world.appendingPathComponent("entities/r.0.0.mca")), entities, label)
        XCTAssertEqual(try Data(contentsOf: fixture.world.appendingPathComponent("poi/r.0.0.mca")), poi, label)
        XCTAssertEqual(saved.external, try Deflater.encode(updated).count + 5 > 255 * 4096, label)
        XCTAssertEqual(saved.compression, saved.external && external ? compression : 2, label)
    }

    private func payload(noiseCount: Int) throws -> Data {
        var generator: UInt64 = 0x123_4567_89ab_cdef
        let noise = Data(
            (0..<noiseCount).map { _ -> UInt8 in
                generator ^= generator << 13
                generator ^= generator >> 7
                generator ^= generator << 17
                return UInt8(truncatingIfNeeded: generator)
            })
        return try NBTWriter.encode(
            .compound([
                "DataVersion": .int(3955), "xPos": .int(0), "zPos": .int(0),
                "sections": .list(type: 10, []), "test:payload": .bytes(noise), "test:foreign": SaveWorldFixture.typed,
            ]))
    }
}
