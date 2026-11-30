import Darwin
import Document
import Formats
import TestSupport
import WorldFiles
import WorldModel
import XCTest

final class AnvilWriterTests: XCTestCase {
    func testOversizedRegionIsRejectedBeforeReadingAndTruncatedRegionIsUnchanged() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("r.0.0.mca")
        let header = Data([1, 2, 3])
        try header.write(to: file)
        XCTAssertThrowsError(try AnvilWriter.prepare([ColumnAddress(x: 0, z: 0): Data()], to: folder))
        XCTAssertEqual(try Data(contentsOf: file), header)
        let writer = try FileHandle(forWritingTo: file)
        try writer.truncate(atOffset: UInt64(513 << 20))
        try writer.close()
        var before = rusage()
        var after = rusage()
        XCTAssertEqual(getrusage(RUSAGE_SELF, &before), 0)
        XCTAssertThrowsError(try AnvilWriter.prepare([ColumnAddress(x: 0, z: 0): Data()], to: folder)) {
            XCTAssertEqual($0.localizedDescription, "Invalid region export size")
        }
        XCTAssertEqual(getrusage(RUSAGE_SELF, &after), 0)
        XCTAssertLessThan(after.ru_maxrss - before.ru_maxrss, 64 << 20)
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        XCTAssertEqual((attributes[.size] as? NSNumber)?.intValue, 513 << 20)
        let reader = try FileHandle(forReadingFrom: file)
        defer { try? reader.close() }
        XCTAssertEqual(try reader.read(upToCount: header.count), header)
    }

    func testReplacingAnExternalChunkPublishesTheRegionBeforeRemovingItsOldPayload() throws {
        try checkExternalCleanup(removing: false)
    }

    func testRemovingAnExternalChunkKeepsNeighboringChunksAndUnrelatedExternalFiles() throws {
        try checkExternalCleanup(removing: true)
    }

    func testAChangedExternalPayloadRejectsTheSaveBeforeReplacingTheRegion() throws {
        let fixture = try externalWorld()
        defer { try? FileManager.default.removeItem(at: fixture.world) }
        let backing = DocumentPersistence.world(fixture.world)
        let sources = [fixture.address: try XCTUnwrap(backing.source(fixture.address)).digest]
        let regions = fixture.external.deletingLastPathComponent()
        let region = regions.appendingPathComponent("r.0.0.mca")
        let writes = try AnvilWriter.prepare([fixture.address: fixture.original], to: regions)
        let originalRegion = try Data(contentsOf: region)
        let foreign = try Data(contentsOf: fixture.external) + Data([1])
        try foreign.write(to: fixture.external)
        let lease = try SaveLease(document: fixture.world, isWorld: true)
        defer { lease.release() }
        let prepared = DocumentWrite(backing: backing, writes: writes, lease: lease)
        XCTAssertThrowsError(try prepared.install(sources: sources, absentVersions: [:]))
        XCTAssertEqual(try Data(contentsOf: region), originalRegion)
        XCTAssertEqual(try Data(contentsOf: fixture.external), foreign)
    }

    func testLateSourceCheckBuildsReceiptsFromOneReadOfEachChunkPart() throws {
        let fixture = try externalWorld()
        defer { try? FileManager.default.removeItem(at: fixture.world) }
        let backing = DocumentPersistence.world(fixture.world)
        let sources = [fixture.address: try XCTUnwrap(backing.source(fixture.address)).digest]
        var reads: [String] = []
        let verified = try WorldSaveReceipts(backing: backing, sources: sources, absentVersions: [:]) { reader, address, folder in
            XCTAssertEqual(address, fixture.address)
            reads.append(folder)
            let source = try reader.source(address, folder: folder)
            if folder == "region" { XCTAssertTrue(source?.external == true) }
            return source
        }
        XCTAssertEqual(reads, ["region", "entities"])
        XCTAssertEqual(verified.sources(after: []), sources)

        let changed = try Data(contentsOf: fixture.external) + Data([1])
        try changed.write(to: fixture.external)
        XCTAssertThrowsError(try WorldSaveReceipts(backing: backing, sources: sources, absentVersions: [:])) {
            XCTAssertTrue($0.localizedDescription.contains("changed on disk"), $0.localizedDescription)
        }
        XCTAssertEqual(try Data(contentsOf: fixture.external), changed)
    }

    func testLateSourceCheckValidatesAbsentColumnAgainstTheWorldVersion() throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let backing = DocumentPersistence.world(world)
        let address = ColumnAddress(x: 1, z: 0)
        let sources = [address: DocumentSource.vacant(address, version: 3955).digest]
        let level = world.appendingPathComponent("level.dat")
        func writeVersion(_ version: Int32) throws {
            let root: NBT = .compound(["Data": .compound(["DataVersion": .int(version)])])
            try Deflater.encode(NBTWriter.encode(root), gzip: true).write(to: level)
        }
        try writeVersion(3955)
        let verified = try WorldSaveReceipts(backing: backing, sources: sources, absentVersions: [address: 3955])
        XCTAssertEqual(verified.sources(after: []), sources)
        XCTAssertThrowsError(try WorldSaveReceipts(backing: backing, sources: sources, absentVersions: [address: 3465]))

        try writeVersion(3465)
        XCTAssertThrowsError(try WorldSaveReceipts(backing: backing, sources: sources, absentVersions: [address: 3955])) {
            XCTAssertTrue($0.localizedDescription.contains("changed on disk"), $0.localizedDescription)
        }
    }

    func testRemovalRefusesAStillReferencedExternalFileWithTheOriginalDigest() throws {
        let fixture = try externalWorld()
        defer { try? FileManager.default.removeItem(at: fixture.world) }
        let bytes = try Data(contentsOf: fixture.external)
        let writes = try AnvilWriter.prepare([fixture.address: fixture.original], to: fixture.external.deletingLastPathComponent())
        let cleanup = try XCTUnwrap(writes.last)
        XCTAssertEqual(cleanup.file, fixture.external)
        XCTAssertThrowsError(try cleanup.install()) { XCTAssertTrue($0.localizedDescription.contains("still referenced"), $0.localizedDescription) }
        XCTAssertEqual(try Data(contentsOf: fixture.external), bytes)
        let source = try XCTUnwrap(AnvilReader(world: fixture.world).source(fixture.address))
        XCTAssertTrue(source.external)
        XCTAssertEqual(try AnvilReader.payload(source), fixture.original)
    }

    func testFailureBeforeExternalCleanupLeavesAReadableChunkAndAllowsRetry() throws {
        try checkCleanupFailure(afterDeletion: false)
    }

    func testFailureAfterExternalCleanupKeepsTheReceiptAndAllowsRetry() throws {
        try checkCleanupFailure(afterDeletion: true)
    }

    private func checkCleanupFailure(afterDeletion: Bool) throws {
        let fixture = try externalWorld()
        defer { try? FileManager.default.removeItem(at: fixture.world) }
        let backing = DocumentPersistence.world(fixture.world)
        let sources = [fixture.address: try XCTUnwrap(backing.source(fixture.address)).digest]
        var reader = NBTReader(fixture.original)
        guard case .compound(var fields) = try reader.read() else { return XCTFail("Invalid fixture") }
        fields["mod:updated"] = .long(7)
        let updated = try NBTWriter.encode(.compound(fields))
        let regions = fixture.external.deletingLastPathComponent()
        let abandoned = regions.appendingPathComponent(".structura-write-2147483647-" + UUID().uuidString)
        try Data("unfinished write".utf8).write(to: abandoned)
        let writes = try AnvilWriter.prepare([fixture.address: updated], to: regions)
        let lease = try SaveLease(document: fixture.world, isWorld: true)
        defer { lease.release() }
        let external = fixture.external
        let prepared = DocumentWrite(backing: backing, writes: writes, lease: lease) { write in
            if write.file == external, !afterDeletion { throw WorldError.invalid("Injected cleanup failure") }
            try write.install()
            if write.file == external { throw WorldError.invalid("Injected synchronization failure after deletion") }
        }
        var receipt: [ColumnAddress: Data] = [:]
        var changedFiles: [SavedFileChange] = []
        do {
            _ = try prepared.install(sources: sources, absentVersions: [:])
            XCTFail("Expected a partial save failure")
        } catch let error as SaveInstallationFailure {
            receipt = error.installation.sources
            changedFiles = error.installation.files
        }
        XCTAssertEqual(changedFiles, writes.filter { $0.file != external || afterDeletion }.map(\.savedChange))
        XCTAssertEqual(changedFiles.filter(\.removed).map(\.file), afterDeletion ? [external] : [])
        let actual = try XCTUnwrap(backing.source(fixture.address))
        XCTAssertEqual(receipt, [fixture.address: actual.digest])
        XCTAssertFalse(try XCTUnwrap(AnvilReader(world: fixture.world).source(fixture.address)).external)
        var savedNBT = NBTReader(try AnvilReader.payload(XCTUnwrap(AnvilReader(world: fixture.world).source(fixture.address))))
        XCTAssertEqual(try savedNBT.read()["mod:updated"], .long(7))
        XCTAssertEqual(FileManager.default.fileExists(atPath: external.path), !afterDeletion)
        XCTAssertFalse(FileManager.default.fileExists(atPath: abandoned.path))
        let retry = DocumentWrite(backing: backing, writes: try AnvilWriter.prepare([fixture.address: updated], to: regions), lease: lease)
        let saved = try retry.install(sources: receipt, absentVersions: [:])
        let allFiles = SavedFileChange.merging(changedFiles, with: saved.files)
        XCTAssertEqual(allFiles.filter(\.removed).map(\.file), [external])
        XCTAssertEqual(allFiles.filter { !$0.removed }.map(\.file), [regions.appendingPathComponent("r.0.0.mca")])
        XCTAssertEqual(saved.sources, [fixture.address: try XCTUnwrap(backing.source(fixture.address)).digest])
        XCTAssertFalse(FileManager.default.fileExists(atPath: external.path))
        XCTAssertEqual(try AnvilReader.payload(XCTUnwrap(AnvilReader(world: fixture.world).source(fixture.address))), updated)
    }

    private func externalWorld() throws -> (world: URL, address: ColumnAddress, original: Data, external: URL) {
        let world = try makeTestWorld()
        let address = ColumnAddress(x: 0, z: 0)
        let original = try AnvilReader.payload(XCTUnwrap(AnvilReader(world: world).source(address)))
        let external = world.appendingPathComponent("region/c.0.0.mcc")
        try Deflater.encode(original).write(to: external)
        let region = world.appendingPathComponent("region/r.0.0.mca")
        var bytes = try Data(contentsOf: region)
        bytes.replaceSubrange(8192..<8197, with: [0, 0, 0, 1, 0x82])
        try bytes.write(to: region)
        return (world, address, original, external)
    }

    private func checkExternalCleanup(removing: Bool) throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let regions = world.appendingPathComponent("region")
        let reader = AnvilReader(world: world)
        let address = ColumnAddress(x: 0, z: 0)
        let neighbor = address.offset(1, 0)
        let source = try XCTUnwrap(reader.source(address))
        let original = try AnvilReader.payload(source)
        try AnvilWriter.write([neighbor: original], to: regions)
        let neighborSource = try XCTUnwrap(reader.source(neighbor))
        let external = regions.appendingPathComponent("c.0.0.mcc")
        let unrelated = regions.appendingPathComponent("c.2.0.mcc")
        let externalBytes = try Deflater.encode(original)
        try externalBytes.write(to: external)
        try Data("keep unrelated chunk".utf8).write(to: unrelated)
        let region = regions.appendingPathComponent("r.0.0.mca")
        var bytes = try Data(contentsOf: region)
        bytes.replaceSubrange(8192..<8197, with: [0, 0, 0, 1, 0x82])
        try bytes.write(to: region)
        XCTAssertTrue(try XCTUnwrap(reader.source(address)).external)
        let writes = try AnvilWriter.prepare(removing ? [:] : [address: original], to: regions, removing: removing ? [address] : [])
        for write in writes {
            if write.file == external {
                let current = try reader.source(address)
                if removing {
                    XCTAssertNil(current)
                } else {
                    XCTAssertFalse(try XCTUnwrap(current).external)
                    XCTAssertEqual(try AnvilReader.payload(XCTUnwrap(current)), original)
                }
                XCTAssertEqual(try Data(contentsOf: external), externalBytes)
            }
            try write.install()
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: external.path))
        XCTAssertEqual(try reader.source(neighbor)?.digest, neighborSource.digest)
        XCTAssertEqual(try Data(contentsOf: unrelated), Data("keep unrelated chunk".utf8))
        if removing { XCTAssertNil(try reader.source(address)) } else { XCTAssertEqual(try AnvilReader.payload(XCTUnwrap(reader.source(address))), original) }
    }
}
