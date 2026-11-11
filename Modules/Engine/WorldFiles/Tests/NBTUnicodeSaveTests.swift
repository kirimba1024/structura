import Document
import Formats
import Foundation
import WorldFiles
import WorldModel
import XCTest

final class NBTUnicodeSaveTests: XCTestCase {
    func testSaveAndUndoKeepCanonicalVariantsInRootAndBlockMetadata() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("source.nbt")
        let composed = "\u{e9}"
        let decomposed = "e\u{301}"
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(2, 1, 1), palette: [stone], indices: [0, 0], objects: [])
        guard case .compound(var fields) = try StructureFormat.root(value, spongeVersion: nil),
            var records = fields["blocks"]?.items, case .compound(var block) = records[0]
        else { return XCTFail("Invalid fixture") }
        fields[composed] = .long(9_007_199_254_740_993)
        fields[decomposed] = .short(7)
        block[composed] = .list(type: 4, [])
        block[decomposed] = .list(type: 2, [])
        records[0] = .compound(block)
        fields["blocks"] = .list(type: 10, records)
        try StructureFormat.writeRoot(.compound(fields), to: file)
        let source = try StructureSource(file: file)
        let backing = DocumentPersistence.structure(source)
        let document = WorldDocument(world: file, bounds: source.bounds, persistence: backing) { try backing.source($0) }
        let point = BlockPosition(x: 1, y: 0, z: 0)
        _ = try await document.fill(BlockSelection(point, point), with: BlockState(name: "minecraft:glass", properties: [:]), id: UUID())
        for step in 0..<2 {
            if step == 1 { _ = try await document.undo(id: UUID()) }
            _ = try await document.save()
            let saved = try StructureSource(file: file)
            XCTAssertEqual(saved.root[composed], fields[composed])
            XCTAssertEqual(saved.root[decomposed], fields[decomposed])
            let expanded = StructureFormat.fullRoot(saved.root, blocks: saved.blocks)
            let originalBlock = try XCTUnwrap(expanded["blocks"]?.items.first)
            XCTAssertEqual(originalBlock[composed], .list(type: 4, []))
            XCTAssertEqual(originalBlock[decomposed], .list(type: 2, []))
            XCTAssertEqual(saved.clipboard.state(point)?.name, step == 0 ? "minecraft:glass" : stone.name)
        }
    }
}
