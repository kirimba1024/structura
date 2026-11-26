import Darwin
import Document
import FileIO
import Formats
import Foundation
import Voxel
import WorldFiles
import WorldModel
import XCTest

final class StructureSourceCheckTests: XCTestCase {
    func testAllFormatsKeepColumnAndAbsentVersionsAndRejectWrongExpectedData() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        for format in StructureFormat.extensions {
            let file = folder.appendingPathComponent("source." + format)
            try StructureFormat.write(value(), to: file)
            let source = try StructureSource(file: file)
            let backing = DocumentPersistence.structure(source)
            let addresses = source.columns.keys.sorted() + [ColumnAddress(x: 7, z: 7)]
            let expected = try versions(backing, addresses)
            XCTAssertNoThrow(try backing.checkSources(expected), format)
            let reloaded = DocumentPersistence.structure(try source.reloaded())
            XCTAssertEqual(try versions(reloaded, addresses), expected, format)
            var invalid = expected
            invalid[addresses[0]] = Data([1, 2, 3])
            XCTAssertThrowsError(try backing.checkSources(invalid), format)
        }
    }

    func testHeaderOnlyChangeWithEqualSizeAndNanosecondMtimeStillConflicts() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("source.nbt")
        try StructureFormat.write(value(), to: file)
        let source = try StructureSource(file: file)
        let backing = DocumentPersistence.structure(source)
        let expected = try versions(backing, source.columns.keys.sorted())
        var before = stat()
        XCTAssertEqual(stat(file.path, &before), 0)
        var bytes = try Data(contentsOf: file)
        XCTAssertEqual(bytes.prefix(2), Data([0x1f, 0x8b]))
        bytes[4] ^= 1
        try bytes.write(to: file)
        let times = [before.st_atimespec, before.st_mtimespec]
        let code = times.withUnsafeBufferPointer { buffer in file.path.withCString { utimensat(AT_FDCWD, $0, buffer.baseAddress, 0) } }
        XCTAssertEqual(code, 0)
        var after = stat()
        XCTAssertEqual(stat(file.path, &after), 0)
        XCTAssertEqual(after.st_size, before.st_size)
        XCTAssertEqual(after.st_mtimespec.tv_sec, before.st_mtimespec.tv_sec)
        XCTAssertEqual(after.st_mtimespec.tv_nsec, before.st_mtimespec.tv_nsec)
        let reloaded = try source.reloaded()
        XCTAssertEqual(reloaded.root, source.root)
        XCTAssertEqual(reloaded.clipboard.indices, source.clipboard.indices)
        XCTAssertEqual(reloaded.clipboard.palette, source.clipboard.palette)
        XCTAssertThrowsError(try backing.checkSources(expected)) { XCTAssertTrue($0.localizedDescription.contains("changed")) }
        XCTAssertThrowsError(try backing.checkSources([:]))
        XCTAssertEqual(try Data(contentsOf: file), bytes)
    }

    func testTruncatedMissingAndOversizedFilesAreNotAcceptedAsTheOpenedSource() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("source.nbt")
        try StructureFormat.write(value(), to: file)
        let source = try StructureSource(file: file)
        let backing = DocumentPersistence.structure(source)
        let expected = try versions(backing, source.columns.keys.sorted())
        let original = try Data(contentsOf: file)
        for mode in ["truncated", "missing", "oversized"] {
            try original.write(to: file)
            switch mode {
            case "truncated": try Data(original.prefix(original.count / 2)).write(to: file)
            case "missing": try FileManager.default.removeItem(at: file)
            default:
                let handle = try FileHandle(forWritingTo: file)
                try handle.truncate(atOffset: UInt64(IOLimits.structureBytes) + 1)
                try handle.close()
            }
            XCTAssertThrowsError(try backing.checkSources(expected), mode)
        }
    }

    func testSelectedPaletteAndNamedRegionRemainPartOfTheVersion() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let native = folder.appendingPathComponent("variants.nbt")
        guard case .compound(var fields) = try StructureFormat.root(value(size: SIMD3(repeating: 1)), spongeVersion: nil) else {
            return XCTFail("Expected a compound")
        }
        fields["palette"] = nil
        fields["palettes"] = .list(type: 9, [stone, glass].map { .list(type: 10, [$0.nbt]) })
        try StructureFormat.writeRoot(.compound(fields), to: native)
        let first = DocumentPersistence.structure(try StructureSource(file: native, paletteIndex: 0))
        let second = DocumentPersistence.structure(try StructureSource(file: native, paletteIndex: 1))
        let a = try versions(first, [.init(x: 0, z: 0)])
        let b = try versions(second, [.init(x: 0, z: 0)])
        XCTAssertNotEqual(a, b)
        XCTAssertNoThrow(try first.checkSources(a))
        XCTAssertNoThrow(try second.checkSources(b))
        XCTAssertThrowsError(try second.checkSources(a))
        let file = folder.appendingPathComponent("regions.litematic")
        func region(_ state: BlockState, x: Int32) -> NBT {
            .compound([
                "Position": .compound(["x": .int(x), "y": .int(0), "z": .int(0)]),
                "Size": .compound(["x": .int(1), "y": .int(1), "z": .int(1)]),
                "BlockStatePalette": .list(type: 10, [state.nbt]), "BlockStates": .longs([0]),
            ])
        }
        try StructureFormat.writeRoot(
            .compound(["Version": .int(6), "MinecraftDataVersion": .int(3955), "Regions": .compound(["A": region(stone, x: 0), "B": region(glass, x: 16)])]),
            to: file)
        let regionA = DocumentPersistence.structure(try StructureSource(file: file, region: "A"))
        let regionB = DocumentPersistence.structure(try StructureSource(file: file, region: "B"))
        let av = try versions(regionA, [.init(x: 0, z: 0)])
        let bv = try versions(regionB, [.init(x: 0, z: 0)])
        XCTAssertNotEqual(av, bv)
        XCTAssertNoThrow(try regionA.checkSources(av))
        XCTAssertNoThrow(try regionB.checkSources(bv))
        XCTAssertThrowsError(try regionB.checkSources(av))
    }

    func testMemoryAndFirstSaveSourcesKeepTheirExistingSnapshotWithoutReadingAFile() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = try StructureSource(value: value(), file: folder.appendingPathComponent("memory.nbt"))
        let memory = DocumentPersistence.structure(source)
        let expected = try versions(memory, source.columns.keys.sorted())
        XCTAssertNoThrow(try memory.checkSources(expected))
        let fresh = DocumentPersistence.newStructure(source, folder.appendingPathComponent("new.nbt"))
        XCTAssertNoThrow(try fresh.checkSources(expected))
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
    }

    func testFileWriteStillRejectsAHeaderChangeAfterItsSourceAndInitialFileChecks() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("source.nbt")
        try StructureFormat.write(value(), to: file)
        let source = try StructureSource(file: file)
        let backing = DocumentPersistence.structure(source)
        let document = WorldDocument(world: file, bounds: source.bounds, persistence: backing) { try backing.source($0) }
        _ = try await document.fill(BlockSelection(.zero, .zero), with: glass, id: UUID())
        let view = await document.snapshot()
        let expected = try versions(backing, source.columns.keys.sorted())
        let original = try XCTUnwrap(backing.prepare(view: view, sources: expected) as? DocumentWrite)
        defer { original.release() }
        var external = try Data(contentsOf: file)
        external[4] ^= 1
        let externalBytes = external
        let raced = DocumentWrite(
            backing: backing, writes: original.writes, lease: original.lease, savedBacking: original.savedBacking,
            installFile: { write in
                try externalBytes.write(to: file)
                try write.install()
            })
        XCTAssertThrowsError(try raced.install(sources: expected, absentVersions: [:])) { XCTAssertTrue($0.localizedDescription.contains("changed")) }
        XCTAssertEqual(try Data(contentsOf: file), external)
        let after = await document.snapshot()
        XCTAssertEqual(after.stateDigest, view.stateDigest)
        let status = await document.status()
        XCTAssertTrue(status.isDirty)
        XCTAssertTrue(status.canUndo)
    }

    private let stone = BlockState(name: "minecraft:stone", properties: [:])
    private let glass = BlockState(name: "minecraft:glass", properties: [:])

    private func value(size: SIMD3<Int> = SIMD3(2, 1, 1)) -> BlockClipboard {
        BlockClipboard(dataVersion: 3955, size: size, palette: [stone, glass], indices: Array(repeating: 0, count: size.x * size.y * size.z), objects: [])
    }

    private func versions(_ backing: DocumentPersistence, _ addresses: [ColumnAddress]) throws -> [ColumnAddress: Data] {
        try Dictionary(uniqueKeysWithValues: addresses.map { ($0, try XCTUnwrap(backing.source($0)).digest) })
    }

    private func folder() throws -> URL {
        let result = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: result, withIntermediateDirectories: false)
        return result
    }
}
