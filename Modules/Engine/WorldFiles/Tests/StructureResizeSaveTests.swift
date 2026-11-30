import Document
import Formats
import Foundation
import Voxel
import WorldFiles
import WorldModel
import XCTest

final class StructureResizeSaveTests: XCTestCase {
    func testNBTTrimSaveUndoRedoAndRegrowth() async throws { try await assertCycle("nbt") }
    func testSpongeTrimSaveUndoRedoAndRegrowth() async throws { try await assertCycle("schem") }
    func testLitematicTrimSaveUndoRedoAndRegrowth() async throws { try await assertCycle("litematic") }

    func testNamedNegativeLitematicTrimPreservesItsNeighborAndRestoresTypedTicksAfterSave() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Structura-bounds-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var phase = "fixture"
        do {
            let file = folder.appendingPathComponent("named.litematic")
            let value = BlockClipboard(dataVersion: 3955, size: SIMD3(32, 2, 2), palette: [.air], indices: [UInt32](repeating: 0, count: 128), objects: [])
            guard case .compound(var root) = try LitematicFormat.root(value), case .compound(var regions)? = root["Regions"],
                case .compound(var selected)? = regions["Selection"]
            else { throw WorldError.invalid("Invalid fixture") }
            func vector(_ x: Int32, _ y: Int32, _ z: Int32) -> NBT { .compound(["x": .int(x), "y": .int(y), "z": .int(z)]) }
            let ticks = NBT.list(
                type: 10,
                [Int16(10), 24].map { x in
                    .compound(["x": .short(x), "y": .short(0), "z": .short(0), "Foreign": .long(9_007_199_254_740_993)])
                })
            selected["Position"] = vector(31, 0, 0)
            selected["Size"] = vector(-32, 2, 2)
            selected["ForeignRegion"] = .long(77)
            selected["PendingBlockTicks"] = ticks
            selected["PendingFluidTicks"] = ticks
            var neighbor = selected
            neighbor["Position"] = vector(100, 0, 0)
            regions["Neighbor"] = .compound(neighbor)
            regions["Selection"] = .compound(selected)
            root["Regions"] = .compound(regions)
            try StructureFormat.writeRoot(.compound(root), to: file)
            let source = try StructureSource(file: file, region: "Selection")
            let backing = DocumentPersistence.structure(source)
            let reader = ResizeSourceReader(backing)
            let document = WorldDocument(
                world: file, bounds: source.bounds, persistence: backing, sourcesChanged: { backing, _ in await reader.update(backing) },
                read: { address in try await reader.source(address) })
            let extent = BlockSelection(.init(x: 8, y: 0, z: 0), .init(x: 15, y: 1, z: 1))
            phase = "trim"
            _ = try await document.resizeStructure(to: extent, revision: 0, trimming: true, id: UUID())
            phase += " / save"
            _ = try await document.save()
            func verifyTrim() throws {
                let saved = try StructureSource(file: file, region: "Selection")
                XCTAssertEqual(saved.bounds, extent)
                XCTAssertEqual(saved.root["Regions"]?["Neighbor"], .compound(neighbor))
                let region = try XCTUnwrap(saved.root["Regions"]?["Selection"])
                XCTAssertEqual(region["Position"], vector(15, 0, 0))
                XCTAssertEqual(region["Size"], vector(-8, 2, 2))
                XCTAssertEqual(region["ForeignRegion"], .long(77))
                for key in ["PendingBlockTicks", "PendingFluidTicks"] {
                    XCTAssertEqual(region[key]?.items.count, 1)
                    XCTAssertEqual(region[key]?.items.first?["x"], .short(2))
                    XCTAssertEqual(region[key]?.items.first?["Foreign"], .long(9_007_199_254_740_993))
                }
            }
            try verifyTrim()
            _ = try await document.fill(.init(extent.lower, extent.lower), with: .init(name: "minecraft:gold_block", properties: [:]), id: UUID())
            phase += " / save"
            _ = try await document.save()
            try verifyTrim()
            phase = "undo"
            _ = try await document.undo(id: UUID())
            phase = "undo"
            _ = try await document.undo(id: UUID())
            phase += " / save"
            _ = try await document.save()
            let restored = try StructureSource(file: file, region: "Selection")
            XCTAssertEqual(restored.bounds, source.bounds)
            XCTAssertEqual(restored.root["Regions"]?["Selection"]?["PendingBlockTicks"], ticks)
            XCTAssertEqual(restored.root["Regions"]?["Selection"]?["PendingFluidTicks"], ticks)
            phase = "redo"
            _ = try await document.redo(id: UUID())
            phase += " / save"
            _ = try await document.save()
            try verifyTrim()
        } catch { throw WorldError.invalid("Named negative Litematic \(phase): \(error)") }
    }

    private func assertCycle(_ ext: String) async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Structura-bounds-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var phase = "write fixture"
        do {
            let file = folder.appendingPathComponent("structure." + ext)
            let indices = (0..<128).map { UInt32($0 < 64 ? 1 : 0) }
            let nodes = [4.5, 24.5].enumerated().map { index, x in
                NBT.compound([
                    "id": .string("minecraft:pig"), "UUID": .ints([0, 0, 0, Int32(index + 1)]),
                    "Pos": .list(type: 6, [.double(x), .double(1), .double(0.5)]),
                    "Foreign": .long(9_007_199_254_740_993), "Empty": .list(type: 4, []),
                ])
            }
            let value = BlockClipboard(
                dataVersion: 3955, size: SIMD3(32, 2, 2), palette: [.air, .init(name: "minecraft:stone", properties: [:])], indices: indices,
                objects: [], entities: nodes)
            try StructureFormat.write(value, to: file)
            let source = try StructureSource(file: file)
            let reader = ResizeSourceReader(DocumentPersistence.structure(source))
            let document = WorldDocument(
                world: file, bounds: source.bounds, persistence: DocumentPersistence.structure(source),
                sourcesChanged: { backing, _ in await reader.update(backing) }, read: { address in try await reader.source(address) })
            let trimmed = BlockSelection(source.bounds.lower, source.bounds.upper.replacing(.x, with: 15))
            phase = "trim"
            _ = try await document.resizeStructure(to: trimmed, revision: 0, trimming: true, id: UUID())
            phase += " / save"
            _ = try await document.save()
            XCTAssertEqual(try StructureSource(file: file).clipboard.entities?.count, 1, ext)
            phase = "undo"
            _ = try await document.undo(id: UUID())
            let returned = try await document.column(.init(x: 1, z: 0))
            XCTAssertEqual(returned?.sections[0]?.state(8, 0, 0).name, "minecraft:stone", ext)
            phase += " / save"
            _ = try await document.save()
            let restored = try StructureSource(file: file)
            XCTAssertEqual(restored.bounds, source.bounds, ext)
            XCTAssertEqual(restored.clipboard.entities?.count, 2, ext)
            XCTAssertEqual(restored.clipboard.entities?.last?["Foreign"], .long(9_007_199_254_740_993), ext)
            XCTAssertEqual(restored.clipboard.entities?.last?["Empty"], .list(type: 4, []), ext)
            phase = "redo"
            _ = try await document.redo(id: UUID())
            phase += " / save"
            _ = try await document.save()
            XCTAssertEqual(try StructureSource(file: file).bounds, trimmed, ext)
            phase = "grow"
            let revision = await document.revision
            _ = try await document.resizeStructure(to: source.bounds, revision: revision, trimming: false, id: UUID())
            phase += " / save"
            _ = try await document.save()
            let regrown = try StructureSource(file: file)
            XCTAssertEqual(regrown.clipboard.state(.init(x: 24, y: 0, z: 0)), .air, ext)
            XCTAssertEqual(regrown.clipboard.entities?.count, 1, ext)
        } catch { throw WorldError.invalid("\(ext) \(phase): \(error)") }
    }
}

private actor ResizeSourceReader {
    private var backing: any DocumentBacking
    init(_ backing: any DocumentBacking) { self.backing = backing }
    func update(_ backing: any DocumentBacking) { self.backing = backing }
    func source(_ address: ColumnAddress) throws -> DocumentSource? { try backing.source(address) }
}
