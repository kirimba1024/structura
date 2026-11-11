import Document
import Formats
import Foundation
import Voxel
import WorldFiles
import WorldModel
import XCTest

final class LegacyStructurePreservationTests: XCTestCase {
    func testTrimRebuildsExtendedIDsWithoutChangingTheSourceOrForeignMetadata() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = try fixture(in: folder)
        let original = try Data(contentsOf: file)
        let source = try StructureSource(file: file)
        let trimmed = try PlacementCleanup.trim(source.clipboard)
        let extent = trimmed.value.selection(at: source.bounds.lower + trimmed.offset)
        let output = folder.appendingPathComponent("trimmed.schematic")
        try source.export(trimmed.value, to: output, extent: extent)
        let saved = try StructureSource(file: output)
        XCTAssertEqual(saved.clipboard.size, SIMD3(1, 1, 1))
        XCTAssertEqual(saved.clipboard.state(.zero)?.name, "minecraft:stone")
        XCTAssertNil(saved.root["AddBlocks"])
        XCTAssertEqual(saved.root["Foreign"], source.root["Foreign"])
        XCTAssertEqual(saved.root["WEOriginX"], source.root["WEOriginX"])
        XCTAssertEqual(try Data(contentsOf: file), original)
    }

    func testGrowSaveUndoAndRedoKeepAReadableLegacyStructure() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = try fixture(in: folder)
        let source = try StructureSource(file: file)
        let backing = DocumentPersistence.structure(source)
        let document = WorldDocument(world: file, bounds: source.bounds, persistence: backing) { address in
            source.columns[address] == nil ? nil : try backing.source(address)
        }
        let extent = BlockSelection(.init(x: -1, y: 0, z: 0), source.bounds.upper)
        _ = try await document.growStructure(to: extent, id: UUID())
        for phase in 0..<3 {
            if phase == 1 { _ = try await document.undo(id: UUID()) }
            if phase == 2 { _ = try await document.redo(id: UUID()) }
            _ = try await document.save()
            let saved = try StructureSource(file: file)
            XCTAssertEqual(saved.bounds, phase == 1 ? source.bounds : extent)
            XCTAssertEqual(saved.clipboard.state(.init(x: phase == 1 ? 1 : 2, y: 0, z: 0))?.name, "minecraft:stone")
            XCTAssertNil(saved.root["AddBlocks"])
            XCTAssertEqual(saved.root["Foreign"], source.root["Foreign"])
            XCTAssertEqual(saved.root["WEOriginX"], source.root["WEOriginX"])
            let status = await document.status()
            XCTAssertFalse(status.isDirty)
        }
    }

    private func fixture(in folder: URL) throws -> URL {
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(4, 1, 1), palette: [.air, .init(name: "minecraft:stone", properties: [:])], indices: [0, 1, 0, 0], objects: [])
        guard case .compound(var fields) = try LegacySchematic.root(value) else { throw WorldError.invalid("Invalid legacy fixture") }
        fields["AddBlocks"] = .bytes(Data(repeating: 0, count: 2))
        fields["Foreign"] = .compound(["exact": .long(9_007_199_254_740_993), "empty": .list(type: 4, [])])
        fields["WEOriginX"] = .int(-17)
        let file = folder.appendingPathComponent("source.schematic")
        try StructureFormat.writeRoot(.compound(fields), to: file)
        return file
    }

    private func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Structura-legacy-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }
}
