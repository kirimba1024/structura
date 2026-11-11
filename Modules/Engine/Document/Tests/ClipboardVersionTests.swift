import Document
import Formats
import MapsCore
import Meshing
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import WorldModel

final class ClipboardVersionTests: XCTestCase {
    private let stone = BlockState(name: "minecraft:stone", properties: [:])

    private func clipboard(version: Int) -> BlockClipboard {
        BlockClipboard(dataVersion: version, size: SIMD3(1, 1, 1), palette: [stone], indices: [0], objects: [])
    }

    func testUpgradeDisclosesUnconvertedObjectNBTAndPreservesTheSource() throws {
        let object = BlockEntity(position: .zero, data: .compound(["id": .string("minecraft:chest"), "Custom": .long(99)]))
        let chest = try BlockCatalog.resolve("minecraft:chest")
        let value = BlockClipboard(dataVersion: 3953, size: SIMD3(1, 1, 1), palette: [chest], indices: [0], objects: [object])
        let restriction = try XCTUnwrap(JavaTranslation.upgradeRestriction(value))
        XCTAssertTrue(restriction.contains("NBT"))
        XCTAssertThrowsError(try JavaTranslation.upgrade(value)) { error in
            XCTAssertEqual(error.localizedDescription, restriction)
        }
        let allowed = try JavaTranslation.upgrade(value, strict: false)
        XCTAssertEqual(allowed.value.dataVersion, 3955)
        XCTAssertEqual(allowed.value.objects, value.objects)
        XCTAssertFalse(allowed.warnings.isEmpty)
        XCTAssertEqual(value.dataVersion, 3953)
        let creature = NBT.compound(["id": .string("minecraft:pig"), "Pos": .list(type: 6, [.double(0.5), .double(0), .double(0.5)])])
        let creatures = BlockClipboard(dataVersion: 3953, size: value.size, palette: [stone], indices: [0], objects: [], entities: [creature])
        XCTAssertEqual(JavaTranslation.upgradeRestriction(creatures), restriction)
        XCTAssertThrowsError(try JavaTranslation.upgrade(creatures))
    }

    func testUpgradeAllowsBlocksOnlyAndCurrentVersionObjectNBT() throws {
        let source = clipboard(version: 3953)
        XCTAssertNil(JavaTranslation.upgradeRestriction(source))
        let result = try JavaTranslation.upgrade(source)
        XCTAssertEqual(result.value.dataVersion, 3955)
        XCTAssertEqual(result.value.palette, source.palette)
        XCTAssertTrue(result.warnings.isEmpty)
        let current = BlockClipboard(
            dataVersion: 3955, size: source.size, palette: [try BlockCatalog.resolve("minecraft:chest")], indices: source.indices,
            objects: [BlockEntity(position: .zero, data: .compound(["id": .string("minecraft:chest")]))])
        XCTAssertNil(JavaTranslation.upgradeRestriction(current))
        XCTAssertEqual(try JavaTranslation.upgrade(current).value.objects, current.objects)
        XCTAssertNotNil(JavaTranslation.upgradeRestriction(clipboard(version: 4000)))
    }

    func testStructureAndSpongeRetainTheSourceVersionAcrossConversions() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for version in [2844, 3105, 3955] {
            var value = clipboard(version: version)
            for ext in ["nbt", "schem", "nbt"] {
                let file = folder.appendingPathComponent("structure.\(ext)")
                try StructureFormat.write(value, to: file)
                var reader = NBTReader(try Inflater.decode(Data(contentsOf: file)))
                let root = try reader.read()
                XCTAssertEqual((root["Schematic"] ?? root)["DataVersion"], .int(Int32(version)))
                value = try StructureFormat.read(file)
                XCTAssertEqual(value.dataVersion, version)
                XCTAssertEqual(value.palette, [stone])
                XCTAssertEqual(value.indices, [0])
            }
        }
    }

    func testUnknownVersionsAreRejectedWithoutReplacingAnExistingFile() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".nbt")
        defer { try? FileManager.default.removeItem(at: file) }
        let original = Data([1, 2, 3])
        try original.write(to: file)
        XCTAssertThrowsError(try StructureFormat.write(clipboard(version: 0), to: file))
        XCTAssertEqual(try Data(contentsOf: file), original)
        let versions: [NBT?] = [nil, .int(-1), .string(String(3955))]
        for value in versions {
            var fields: [String: NBT] = [
                "size": .list(type: 3, [.int(1), .int(1), .int(1)]), "palette": .list(type: 10, [stone.nbt]), "blocks": .list(type: 10, []),
            ]
            fields["DataVersion"] = value
            try NBTWriter.encode(.compound(fields)).write(to: file)
            XCTAssertThrowsError(try StructureFormat.read(file)) { error in
                XCTAssertTrue(error.localizedDescription.contains("DataVersion"))
            }
        }
    }

    func testCopyCarriesTheChunkVersionAndRejectsMixedVersions() throws {
        let a = ColumnAddress(x: 0, z: 0)
        let b = a.offset(1, 0)
        let page = SectionPage(y: 0, palette: [stone], indices: [UInt16](repeating: 0, count: 4096))
        let first = ChunkColumn(address: a, dataVersion: 3105, sections: [0: page], sourceBytes: 0, fingerprint: 0)
        let second = ChunkColumn(address: b, dataVersion: 3955, sections: [0: page], sourceBytes: 0, fingerprint: 0)
        let point = BlockPosition(x: 15, y: 1, z: 1)
        let copied = try ClipboardCapture.read(BlockSelection(point, point), columns: [a: first])
        XCTAssertEqual(copied.dataVersion, 3105)
        XCTAssertThrowsError(try ClipboardCapture.read(BlockSelection(point, BlockPosition(x: 16, y: 1, z: 1)), columns: [a: first, b: second]))
    }

    @MainActor func testCrossVersionMoveCannotDeleteItsSourceOrCreateHistory() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let document = Self.versionedDocument(world)
        try await rejectCrossVersionMove(document)
        try await verifyProtectedSource(document)
    }

    @MainActor private func rejectCrossVersionMove(_ document: WorldDocument) async throws {
        let source = BlockSelection(BlockPosition(x: 1, y: 1, z: 1), BlockPosition(x: 1, y: 1, z: 1))
        let copied = try await document.readSelection(SelectionRequest(selection: source))
        let destination = BlockPosition(x: 17, y: 1, z: 1)
        let edits = [
            RegionEdit(selection: source, state: BlockState.air),
            RegionEdit(selection: copied.value.selection(at: destination), pasting: copied.value),
        ]
        let result = await Task { try await document.edit(edits, label: "Move", id: UUID()) }.result
        switch result {
        case .success: XCTFail("Cross-version move accepted")
        case .failure(let error): XCTAssertTrue(error.localizedDescription.contains("DataVersion"))
        }
    }

    @MainActor private func verifyProtectedSource(_ document: WorldDocument) async throws {
        let state = await document.status()
        XCTAssertEqual(state.revision, 0)
        XCTAssertFalse(state.canUndo)
        let view = await document.snapshot()
        XCTAssertTrue(view.pages.isEmpty)
        let column = try await document.column(ColumnAddress(x: 0, z: 0))
        XCTAssertEqual(column?.sections[0]?.state(1, 1, 1), stone)
    }

    private static func versionedDocument(_ world: URL) -> WorldDocument {
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let a = ColumnAddress(x: 0, z: 0)
        let b = a.offset(1, 0)
        let page = SectionPage(y: 0, palette: [stone], indices: [UInt16](repeating: 0, count: 4096))
        let first = ChunkColumn(address: a, dataVersion: 3105, sections: [0: page], sourceBytes: 0, fingerprint: 0)
        let second = ChunkColumn(address: b, dataVersion: 3955, sections: [0: page], sourceBytes: 0, fingerprint: 0)
        return WorldDocument(world: world) { address in
            address == a ? DocumentSource(column: first, digest: Data([1])) : address == b ? DocumentSource(column: second, digest: Data([2])) : nil
        }
    }

}
