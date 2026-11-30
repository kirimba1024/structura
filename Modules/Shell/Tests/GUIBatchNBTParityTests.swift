import Batch
import Document
import Editing
import Formats
import Streaming
import Voxel
import WorldFiles
import WorldModel
import XCTest

@MainActor final class GUIBatchNBTParityTests: XCTestCase {
    func testSameOldStructureInputKeepsTypedPayloadAndReturnsTheSameRefusals() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = folder.appendingPathComponent("source.nbt")
        let output = folder.appendingPathComponent("batch.nbt")
        let root: NBT = .compound([
            "id": .string("minecraft:chest"), "x": .int(0), "y": .int(0), "z": .int(0),
            "Custom.Empty": .list(type: 4, []), "Custom.Value": .long(42),
            "Items": .list(type: 10, [.compound(["id": .string("minecraft:stone"), "Count": .byte(2), "Slot": .byte(0)])]),
        ])
        let value = BlockClipboard(
            dataVersion: 3700, size: SIMD3(repeating: 1), palette: [try BlockCatalog.resolve("chest")], indices: [0],
            objects: [BlockEntity(position: .zero, data: root)])
        try StructureFormat.write(value, to: input)
        let original = try Data(contentsOf: input)
        let source = try StructureSource(file: input)
        let backing = DocumentPersistence.structure(source)
        let document = DocumentContent(world: input, structure: source, persistence: backing).document
        let editing = EditingSession(document: document, structure: source) { _ in }
        editing.setApplyImmediately(true)
        editing.select(source.bounds)
        await editing.waitForSelection()

        func batch(_ path: String, _ literal: String) async throws {
            _ = try await NativeBatch.run(
                BatchRequest([
                    "set-nbt", "--input", input.path, "--output", output.path, "--nbt-path", path, "--nbt-value", literal,
                ]))
        }
        func edit(_ path: String, _ literal: String) async {
            editing.objectModel.nbtPath = path
            editing.objectModel.nbtValue = literal
            editing.proposeNBTBatch()
            await editing.waitForAction()
        }
        let key = #"["Custom.Value"]"#
        for (path, literal) in [("Missing", "9L"), (key, "9L,Extra:4")] {
            do {
                try await batch(path, literal)
                XCTFail("Batch accepted invalid input")
            } catch {
                await edit(path, literal)
                XCTAssertTrue(editing.statusModel.actionError?.contains(error.localizedDescription) == true)
            }
            let history = await document.history()
            XCTAssertTrue(history.entries.isEmpty)
            XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
            XCTAssertEqual(try Data(contentsOf: input), original)
        }

        try await batch(key, "9007199254740993L")
        XCTAssertEqual(try Data(contentsOf: input), original)
        await edit(key, "9007199254740993L")
        let accepted = await document.history()
        XCTAssertEqual(accepted.recordedActions.count, 1)
        try await editing.saveAccepted(refreshView: false)
        let gui = try StructureFormat.read(input)
        let cli = try StructureFormat.read(output)
        XCTAssertTrue(gui.hasSameBlocks(as: cli))
        XCTAssertEqual(gui.dataVersion, cli.dataVersion)
        XCTAssertEqual(gui.objects, cli.objects)
        XCTAssertEqual(gui.objects.first?.data, try NBTPath(key).replacing(in: root, with: .long(9_007_199_254_740_993)))
        await editing.finish()
    }
}
