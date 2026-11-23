import Document
import Formats
import Foundation
import Voxel
import WorldFiles
import WorldModel
import XCTest

final class AlternatePaletteSaveTests: XCTestCase {
    private let glass = BlockState(name: "minecraft:glass", properties: [:])

    func testSaveUndoRedoKeepsEveryUnselectedCellAndItsTypedMetadata() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        for format in ["nbt", "snbt"] {
            for selected in 0..<2 {
                let file = folder.appendingPathComponent("\(selected)." + format)
                let original = try root(emptyType: format == "snbt" ? 0 : 4)
                try StructureFormat.writeRoot(original, to: file)
                let document = try document(file, selected: selected)
                _ = try await document.fill(BlockSelection(.zero, .zero), with: glass, id: UUID())
                for phase in 0..<3 {
                    if phase == 1 { _ = try await document.undo(id: UUID()) }
                    if phase == 2 { _ = try await document.redo(id: UUID()) }
                    _ = try await document.save()
                    let saved = try native(file)
                    try assertUnselected(saved, original: original, selected: selected)
                    let active = try StructureFormat.read(saved, paletteIndex: selected)
                    XCTAssertEqual(active.state(.zero), phase == 1 ? try StructureFormat.read(original, paletteIndex: selected).state(.zero) : glass)
                    XCTAssertEqual(saved["ForeignRoot"], original["ForeignRoot"])
                    let status = await document.status()
                    XCTAssertFalse(status.isDirty)
                }
            }
        }
    }

    func testSharedCoverageAndInventoryChangesRefuseSaveAndKeepUndoRedo() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        for selected in 0..<2 {
            for action in ["replace-container", "edit-inventory", "add-container", "fill-omitted"] {
                let file = folder.appendingPathComponent("\(selected)-\(action).nbt")
                try StructureFormat.writeRoot(root(containers: true, sparse: true), to: file)
                let before = try Data(contentsOf: file)
                let source = try StructureSource(file: file, paletteIndex: selected)
                let document = try document(file, selected: selected)
                if action == "edit-inventory" {
                    let object = try XCTUnwrap(source.clipboard.objects.first)
                    let data = try NBTPath(components: [.key("Items"), .index(0), .key("count")]).replacing(in: object.data, with: .int(1))
                    let replacement = BlockClipboard(
                        dataVersion: 3955, size: SIMD3(repeating: 1), palette: [try XCTUnwrap(source.clipboard.state(.zero))], indices: [0],
                        objects: [BlockEntity(position: .zero, data: data)])
                    _ = try await document.edit([RegionEdit(selection: BlockSelection(.zero, .zero), pasting: replacement)], label: "Inventory", id: UUID())
                } else {
                    let x = action == "replace-container" ? 0 : action == "add-container" ? 1 : 2
                    let point = BlockPosition(x: x, y: 0, z: 0)
                    _ = try await document.fill(
                        BlockSelection(point, point), with: action == "add-container" ? try BlockCatalog.resolve("barrel") : glass, id: UUID())
                }
                for phase in 0..<3 {
                    if phase == 1 { _ = try await document.undo(id: UUID()) }
                    if phase == 2 { _ = try await document.redo(id: UUID()) }
                    if phase == 1 {
                        _ = try await document.save()
                    } else {
                        do {
                            _ = try await document.save()
                            XCTFail("Shared data changed in an unselected variant: \(action)")
                        } catch { XCTAssertTrue(error.localizedDescription.contains("another palette"), error.localizedDescription) }
                    }
                    XCTAssertEqual(try Data(contentsOf: file), before)
                    let status = await document.status()
                    let files = await document.savedFiles
                    XCTAssertEqual(status.isDirty, phase != 1)
                    XCTAssertEqual(status.canUndo, phase != 1)
                    XCTAssertEqual(status.canRedo, phase == 1)
                    XCTAssertTrue(files.isEmpty)
                }
            }
        }
    }

    func testGrowthAndUndoAcrossSavesKeepInventoryAndGrowOtherVariantsWithAir() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let extent = BlockSelection(.init(x: -2, y: 0, z: 0), .init(x: 4, y: 0, z: 0))
        for selected in 0..<2 {
            let file = folder.appendingPathComponent("grown-\(selected).nbt")
            let original = try root(containers: true)
            var step = "write input"
            do {
                try StructureFormat.writeRoot(original, to: file)
                step = "open input"
                let document = try document(file, selected: selected)
                step = "grow"
                _ = try await document.growStructure(to: extent, id: UUID())
                for phase in 0..<6 {
                    step = "phase \(phase) edit"
                    if phase == 1 {
                        let point = BlockPosition(x: -1, y: 0, z: 0)
                        _ = try await document.fill(BlockSelection(point, point), with: glass, id: UUID())
                    }
                    if phase == 2 || phase == 3 { _ = try await document.undo(id: UUID()) }
                    if phase == 4 || phase == 5 { _ = try await document.redo(id: UUID()) }
                    step = "phase \(phase) save"
                    _ = try await document.save()
                    step = "phase \(phase) verify"
                    let source = try StructureSource(file: file, paletteIndex: selected)
                    let saved = StructureFormat.fullRoot(source.root, blocks: source.blocks)
                    let grown = phase != 3
                    XCTAssertEqual(source.bounds, grown ? extent : BlockSelection(.zero, .init(x: 2, y: 0, z: 0)))
                    try assertUnselected(saved, original: original, selected: selected, offset: grown ? .init(x: 2, y: 0, z: 0) : .zero)
                    if grown {
                        for variant in 0..<2 {
                            let value = try StructureFormat.read(saved, paletteIndex: variant)
                            for x in [0, 1, 5, 6] {
                                let edited = variant == selected && x == 1 && (phase == 1 || phase == 5)
                                XCTAssertEqual(value.state(.init(x: x, y: 0, z: 0)), edited ? glass : .air)
                            }
                        }
                    }
                    let status = await document.status()
                    XCTAssertFalse(status.isDirty)
                }
            } catch {
                XCTFail("Palette \(selected), \(step): \(String(reflecting: error))")
                return
            }
        }
    }

    func testNativeExportRefusesInternalCoverageLossAndCroppingNonAirFromAnotherVariant() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("source.nbt")
        try StructureFormat.writeRoot(root(sparse: true), to: file)
        let before = try Data(contentsOf: file)
        let source = try StructureSource(file: file)
        for (name, indices) in [("add", [UInt32(0), 1, 0]), ("remove", [UInt32(0), BlockClipboard.omitted, BlockClipboard.omitted]), ("crop", [UInt32(0)])] {
            let value = BlockClipboard(
                dataVersion: source.clipboard.dataVersion, size: SIMD3(indices.count, 1, 1), palette: source.clipboard.palette, indices: indices, objects: [])
            let output = folder.appendingPathComponent(name + ".nbt")
            XCTAssertThrowsError(try source.export(value, to: output, extent: value.selection(at: .zero))) {
                XCTAssertTrue($0.localizedDescription.contains("another palette"), $0.localizedDescription)
            }
            XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
            XCTAssertEqual(try Data(contentsOf: file), before)
        }
    }

    func testOneVariantCanReplaceAContainerAndFillAnOmittedCell() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("single.nbt")
        try StructureFormat.writeRoot(root(containers: true, sparse: true, variants: 1), to: file)
        let document = try document(file, selected: 0)
        for x in [0, 2] {
            let point = BlockPosition(x: x, y: 0, z: 0)
            _ = try await document.fill(BlockSelection(point, point), with: glass, id: UUID())
        }
        _ = try await document.save()
        let saved = try StructureFormat.read(file)
        XCTAssertTrue(saved.objects.isEmpty)
        for x in [0, 2] { XCTAssertEqual(saved.state(.init(x: x, y: 0, z: 0)), glass) }
    }

    private func root(containers: Bool = false, sparse: Bool = false, emptyType: UInt8 = 4, variants: Int = 2) throws -> NBT {
        let names = containers ? [["barrel", "stone"], ["barrel", "dirt"]] : [["stone", "dirt"], ["gold_block", "iron_block"]]
        let palettes = try names.prefix(variants).enumerated().map { variant, names in
            try names.enumerated().map { index, name -> NBT in
                guard case .compound(var fields) = try BlockCatalog.resolve(name).nbt else { throw WorldError.invalid("Missing fixture entry") }
                fields["Foreign"] = .long(9_007_199_254_740_993 + Int64(variant * 10 + index))
                fields["Empty"] = .list(type: emptyType, [])
                return .compound(fields)
            }
        }
        let objects: [BlockEntity] =
            containers
            ? [
                BlockEntity(
                    position: .zero,
                    data: .compound([
                        "id": .string("minecraft:barrel"), "x": .int(0), "y": .int(0), "z": .int(0),
                        "Items": .list(type: 10, [.compound(["Slot": .byte(0), "id": .string("minecraft:diamond"), "count": .int(64)])]),
                        "Foreign": .long(9_007_199_254_740_993), "Empty": .list(type: emptyType, []),
                    ]))
            ] : []
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(3, 1, 1), palette: try palettes[0].map(StructureFormat.state), indices: [0, 1, sparse ? BlockClipboard.omitted : 1],
            objects: objects)
        guard case .compound(var fields) = try StructureFormat.root(value, spongeVersion: nil), var blocks = fields["blocks"]?.items else {
            throw WorldError.invalid("Missing fixture root")
        }
        for i in blocks.indices {
            guard case .compound(var record) = blocks[i] else { throw WorldError.invalid("Missing fixture block") }
            record["ForeignRecord"] = .long(101 + Int64(i))
            record["EmptyRecord"] = .list(type: emptyType, [])
            blocks[i] = .compound(record)
        }
        fields["blocks"] = .list(type: 10, blocks)
        fields["palette"] = nil
        fields["palettes"] = .list(type: 9, palettes.map { .list(type: 10, $0) })
        fields["ForeignRoot"] = .long(9_007_199_254_740_993)
        return .compound(fields)
    }

    private func assertUnselected(_ saved: NBT, original: NBT, selected: Int, offset: BlockPosition = .zero) throws {
        for variant in 0..<2 where variant != selected {
            let before = try StructureFormat.read(original, paletteIndex: variant)
            let after = try StructureFormat.read(saved, paletteIndex: variant)
            for block in original["blocks"]?.items ?? [] {
                let xyz = block["pos"]!.items.map { $0.integer! }
                let point = BlockPosition(x: xyz[0], y: xyz[1], z: xyz[2]) + offset
                let record = try XCTUnwrap(saved["blocks"]?.items.first { $0["pos"]?.items.compactMap(\.integer) == [point.x, point.y, point.z] })
                let index = try XCTUnwrap(record["state"]?.integer)
                let oldIndex = try XCTUnwrap(block["state"]?.integer)
                XCTAssertEqual(saved["palettes"]?.items[variant].items[index], original["palettes"]?.items[variant].items[oldIndex])
                for key in ["ForeignRecord", "EmptyRecord"] { XCTAssertEqual(record[key], block[key]) }
                if offset == .zero { XCTAssertEqual(record["nbt"], block["nbt"]) }
            }
            XCTAssertEqual(after.objects, try before.objects.map { try $0.translated(by: offset, dataVersion: before.dataVersion) })
            XCTAssertEqual(after.entities, before.entities)
        }
    }

    private func native(_ file: URL) throws -> NBT {
        let source = try StructureSource(file: file)
        return StructureFormat.fullRoot(source.root, blocks: source.blocks)
    }

    private func document(_ file: URL, selected: Int) throws -> WorldDocument {
        let source = try StructureSource(file: file, paletteIndex: selected)
        let backing = DocumentPersistence.structure(source)
        let reader = StructureReader(source)
        return WorldDocument(world: file, bounds: source.bounds, persistence: backing, sourcesChanged: { backing, _ in await reader.update(backing) }) {
            try await reader.read($0)
        }
    }

    private func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }
}

private actor StructureReader {
    private var source: StructureSource

    init(_ source: StructureSource) { self.source = source }

    func read(_ address: ColumnAddress) throws -> DocumentSource? {
        source.columns[address] == nil ? nil : try DocumentPersistence.structure(source).source(address)
    }

    func update(_ backing: any DocumentBacking) {
        if case .structure(let source)? = backing as? DocumentPersistence { self.source = source }
    }
}
