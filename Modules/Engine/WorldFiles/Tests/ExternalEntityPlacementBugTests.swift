import Formats
import Foundation
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Document

final class ExternalEntityPlacementBugTests: XCTestCase {
    func testWholeImportedStructuresKeepOutsideTreesAcrossPositiveAndNegativeSeams() async throws {
        for format in ["nbt", "schem", "litematic"] {
            for origin in [BlockPosition(x: 2, y: 0, z: 1), .init(x: 16, y: 0, z: 1), .init(x: -16, y: 0, z: -1)] {
                try await scenario(format: format, x: -0.28125, creatures: true, origin: origin, native: true)
            }
        }
    }

    func testInsideAndExplicitBlocksOnlyControlsKeepTheSameSaveHistory() async throws {
        for format in ["nbt", "schem", "litematic"] {
            try await scenario(format: format, x: 0.5, creatures: true, origin: .init(x: 2, y: 0, z: 1))
            try await scenario(format: format, x: -0.28125, creatures: false, origin: .init(x: 2, y: 0, z: 1))
        }
    }

    private func scenario(format: String, x: Double, creatures: Bool, origin: BlockPosition, native: Bool = false) async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = folder.appendingPathComponent("source." + format)
        let output = folder.appendingPathComponent("destination.nbt")
        let child = NBT.compound([
            "id": .string("minecraft:chicken"), "UUID": .ints([0, 0, 0, 2]),
            "Pos": .list(type: 6, [.double(x), .double(1.75), .double(0.5)]), "Foreign": .long(42),
        ])
        let root = NBT.compound([
            "id": .string("minecraft:ocelot"), "UUID": .ints([0, 0, 0, 1]),
            "Pos": .list(type: 6, [.double(x), .double(1), .double(0.5)]),
            "Passengers": .list(type: 10, [child]), "Foreign": .long(9_007_199_254_740_993), "Empty": .list(type: 4, []),
        ])
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(repeating: 2), palette: [.init(name: "minecraft:stone", properties: [:])],
            indices: Array(repeating: 0, count: 8), objects: [], entities: [root])
        try StructureFormat.write(value, to: input)
        let imported = try StructureFormat.read(input)
        XCTAssertEqual(imported.entities, [root])
        let size = SIMD3(64, 4, 32)
        var cells = [UInt32](repeating: 0, count: size.x * size.y * size.z)
        cells[2 + 64] = 1
        let destination = BlockClipboard(
            dataVersion: 3955, size: size, palette: [.air, .init(name: "minecraft:diamond_block", properties: [:])], indices: cells, objects: [])
        guard case .compound(var fields) = try StructureFormat.root(destination, spongeVersion: nil) else { return XCTFail("Expected a structure") }
        fields["StructuraOrigin"] = .ints([-32, 0, -16])
        try StructureFormat.writeRoot(.compound(fields), to: output)
        let source = try StructureSource(file: output)
        let backing = DocumentPersistence.structure(source)
        let document = WorldDocument(world: output, bounds: source.bounds, persistence: backing) { try backing.source($0) }
        let bytes = try Data(contentsOf: output)
        let inputBytes = try Data(contentsOf: input)
        let before = await document.snapshot()
        let point = try EntityTree.block(EntityTree.translated([root], by: origin.vector)[0])
        let plan = PlacementPlan(clipboard: imported, origin: origin, blocks: true, creatures: creatures)
        let prepared = try await document.prepareEdit(plan.edits(), label: "Paste", context: [origin.column, point.column])
        XCTAssertEqual(prepared.edit.command.selection, imported.selection(at: origin))
        let blocksAfter = try XCTUnwrap(prepared.after[origin.column])
        let entitiesAfter = try XCTUnwrap(prepared.after[point.column])
        XCTAssertEqual(blocksAfter.sections[origin.section]?.state(origin.x & 15, origin.y & 15, origin.z & 15).name, "minecraft:stone")
        if x < 0 { XCTAssertEqual(entitiesAfter.sections[point.section]?.state(point.x & 15, point.y & 15, point.z & 15) ?? .air, .air) }
        XCTAssertEqual(try EntityTree.roots(entitiesAfter.entities).count, creatures ? 1 : 0)
        XCTAssertEqual(try Data(contentsOf: output), bytes)
        let previewState = await document.snapshot()
        XCTAssertEqual(previewState.stateDigest, before.stateDigest)
        _ = try await document.apply(prepared.edit, id: UUID())
        var copied: [NBT] = []
        for step in ["save", "undo", "redo"] {
            if step == "undo" { _ = try await document.undo(id: UUID()) }
            if step == "redo" { _ = try await document.redo(id: UUID()) }
            _ = try await document.save()
            let saved = try StructureSource(file: output)
            let present = step != "undo"
            XCTAssertEqual(saved.bounds, source.bounds)
            XCTAssertEqual(saved.clipboard.state(origin - saved.bounds.lower)?.name, present ? "minecraft:stone" : "minecraft:air")
            XCTAssertEqual(saved.clipboard.state(.init(x: 2, y: 0, z: 1))?.name, "minecraft:diamond_block")
            let roots = saved.clipboard.entities ?? []
            XCTAssertEqual(roots.count, creatures && present ? 1 : 0)
            if creatures && present {
                let placed = try XCTUnwrap(roots.first)
                let passenger = try XCTUnwrap(placed["Passengers"]?.items.first)
                XCTAssertEqual(try EntityTree.position(placed) + saved.bounds.lower.vector, origin.vector + SIMD3(x, 1, 0.5))
                XCTAssertEqual(try EntityTree.position(passenger) + saved.bounds.lower.vector, origin.vector + SIMD3(x, 1.75, 0.5))
                XCTAssertEqual(placed["Foreign"], root["Foreign"])
                XCTAssertEqual(placed["Empty"], .list(type: 4, []))
                XCTAssertEqual(passenger["Foreign"], child["Foreign"])
                XCTAssertNotEqual(EntityIdentity(placed), EntityIdentity(root))
                XCTAssertNotEqual(EntityIdentity(passenger), EntityIdentity(child))
                if step == "save" { copied = roots } else { XCTAssertEqual(roots, copied) }
            }
            if native, let directory = ProcessInfo.processInfo.environment["STRUCTURA_EXTERNAL_ENTITY_PROBE"] {
                try Data(contentsOf: output).write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(format)_\(origin.x)_\(step).nbt"))
            }
            XCTAssertEqual(try Data(contentsOf: input), inputBytes)
        }
    }
}
