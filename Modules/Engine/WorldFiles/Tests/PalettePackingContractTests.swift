import Document
import Formats
import Foundation
import Voxel
import WorldFiles
import WorldModel
import XCTest

final class PalettePackingContractTests: XCTestCase {
    private let typed: NBT = .compound(["long": .long(9_007_199_254_740_993), "short": .short(-317), "empty": .list(type: 4, [])])
    private let changed = BlockPosition(x: 7, y: 8, z: 11)
    private let bounds = BlockSelection(.zero, .init(x: 15, y: 15, z: 15))

    func testNativePalettePermutationKeepsEditedCellsAndTypedDataAfterSaveAndReopen() async throws {
        try await verify(format: "nbt")
    }

    func testPackedPalettePermutationKeepsEditedCellsAndTypedDataAcrossSixteenStates() async throws {
        try await verify(format: "litematic")
    }

    private func verify(format: String) async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let states = try [
            "air", "barrel", "stone", "dirt", "glass", "gold_block", "iron_block", "diamond_block",
            "emerald_block", "coal_block", "redstone_block", "oak_planks", "cobblestone", "granite", "andesite", "diorite",
        ].map(BlockCatalog.resolve)
        let replacement = try BlockCatalog.resolve("obsidian")
        var initial = Array(repeating: states[2], count: 4096)
        for i in states.indices { initial[i] = states[i] }
        var expected = initial
        expected[changed.x + changed.z * 16 + changed.y * 256] = replacement
        XCTAssertEqual(Set(initial).count, 16)
        XCTAssertEqual(Set(expected).count, 17)
        let object: NBT = .compound([
            "id": .string("minecraft:barrel"), "x": .int(1), "y": .int(0), "z": .int(0),
            "Items": .list(type: 10, [.compound(["Slot": .byte(3), "id": .string("minecraft:diamond"), "count": .int(7)])]),
            "test:typed": typed,
        ])
        for unused in [false, true] {
            var control: [BlockState]?
            for reversed in [false, true] {
                let context = "\(format), unused \(unused), reversed \(reversed)"
                var palette = states
                if unused { palette += try ["bricks", "sand"].map(BlockCatalog.resolve) }
                if reversed { palette.reverse() }
                let indices = initial.map { UInt32(palette.firstIndex(of: $0)!) }
                let file = folder.appendingPathComponent("\(unused)-\(reversed).\(format)")
                let root = try fixture(palette: palette, indices: indices, object: object, format: format)
                try StructureFormat.writeRoot(root, to: file)
                XCTAssertEqual(palette.firstIndex(of: .air), reversed ? palette.count - 1 : 0, context)
                let before = try Data(contentsOf: file)
                let source = try StructureSource(file: file)
                let backing = DocumentPersistence.structure(source)
                let document = WorldDocument(world: file, bounds: source.bounds, persistence: backing) { try backing.source($0) }
                assertContent(try await document.readSelection(bounds), expected: initial, object: object, context: context + " initial")
                _ = try await document.fill(BlockSelection(changed, changed), with: replacement, id: UUID())
                assertContent(try await document.readSelection(bounds), expected: expected, object: object, context: context + " edited")
                XCTAssertEqual(try Data(contentsOf: file), before, context)
                let history = await document.history()
                let dirty = await document.status()
                XCTAssertEqual(history.entries.count, 1, context)
                XCTAssertTrue(dirty.isDirty, context)
                _ = try await document.save()
                let restored = try StructureSource(file: file)
                let saved = restored.clipboard
                let cells = try (0..<4096).map { i in try XCTUnwrap(saved.state(position(i)), context) }
                XCTAssertEqual(cells, expected, context + " saved")
                if let control { XCTAssertEqual(cells, control, context + " equivalent packing") } else { control = cells }
                XCTAssertEqual(saved.objects.map(\.data), [object], context)
                XCTAssertEqual(restored.root["test:typed"], typed, context)
                let entries = format == "nbt" ? restored.root["palette"]!.items : restored.root["Regions"]!["Contract"]!["BlockStatePalette"]!.items
                for state in [states[1], states[2]] {
                    let entry = try XCTUnwrap(entries.first { $0["Name"]?.text == state.name }, context)
                    XCTAssertEqual(entry["test:palette"], typed, context + " " + state.identifier)
                }
                if !unused { XCTAssertEqual(entries.count, 17, context + " 16 to 17") }
                let reopenedBacking = DocumentPersistence.structure(restored)
                let reopened = WorldDocument(world: file, bounds: restored.bounds, persistence: reopenedBacking) { try reopenedBacking.source($0) }
                assertContent(try await reopened.readSelection(bounds), expected: expected, object: object, context: context + " reopened")
                let status = await reopened.status()
                XCTAssertFalse(status.isDirty, context)
                XCTAssertFalse(status.canUndo, context)
                XCTAssertFalse(status.canRedo, context)
            }
        }
    }

    private func assertContent(_ value: BlockClipboard, expected: [BlockState], object: NBT, context: String) {
        for i in expected.indices {
            let point = position(i)
            guard value.state(point) == expected[i] else {
                return XCTFail("\(context), \(point): expected \(expected[i].identifier), got \(String(describing: value.state(point)))")
            }
        }
        XCTAssertEqual(value.objects.map(\.data), [object], context)
    }

    private func fixture(palette: [BlockState], indices: [UInt32], object: NBT, format: String) throws -> NBT {
        let entries: [NBT] = palette.map { state in
            guard case .compound(var fields) = state.nbt else { return state.nbt }
            if ["minecraft:barrel", "minecraft:stone"].contains(state.name) { fields["test:palette"] = typed }
            return .compound(fields)
        }
        if format == "nbt" {
            let value = BlockClipboard(
                dataVersion: 3955, size: SIMD3(repeating: 16), palette: palette, indices: indices,
                objects: [BlockEntity(position: .init(x: 1, y: 0, z: 0), data: object)])
            guard case .compound(var fields) = try StructureFormat.root(value, spongeVersion: nil) else { throw WorldError.invalid("Missing native fixture") }
            fields["palette"] = .list(type: 10, entries)
            fields["test:typed"] = typed
            return .compound(fields)
        }
        let bits = palette.count <= 16 ? 4 : 5
        var words = Array(repeating: UInt64(0), count: (indices.count * bits + 63) / 64)
        for (i, value) in indices.enumerated() {
            for bit in 0..<bits where value & (1 << bit) != 0 {
                let offset = i * bits + bit
                words[offset / 64] |= 1 << (offset % 64)
            }
        }
        return .compound([
            "Version": .int(6), "MinecraftDataVersion": .int(3955), "test:typed": typed,
            "Regions": .compound([
                "Contract": .compound([
                    "Position": vector(0), "Size": vector(16), "BlockStatePalette": .list(type: 10, entries),
                    "BlockStates": .longs(words), "TileEntities": .list(type: 10, [object]), "Entities": .list(type: 10, []),
                ])
            ]),
        ])
    }

    private func position(_ i: Int) -> BlockPosition { .init(x: i % 16, y: i / 256, z: i / 16 % 16) }
    private func vector(_ value: Int32) -> NBT { .compound(["x": .int(value), "y": .int(value), "z": .int(value)]) }
}
