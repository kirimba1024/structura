import Concurrency
import Document
import Formats
import Foundation
import Streaming
import TestSupport
import WorldFiles
import WorldModel
import XCTest

final class DocumentContentTests: XCTestCase {
    private func folder() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("structura-document-data-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func writeStructure(in root: URL) throws -> URL {
        let file = root.appendingPathComponent("source.nbt")
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(repeating: 1), palette: [BlockState(name: "minecraft:stone", properties: [:])], indices: [0], objects: [])
        try StructureFormat.write(value, to: file)
        return file
    }

    func testDataOpensEditsSavesAndUndoesWithoutResourcesOrPresentation() async throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = try writeStructure(in: root)
        let original = try Data(contentsOf: file)
        let opened = try await DocumentContent.open(file, using: WorkPool(name: "Data-only opening", count: 1))
        let document = opened.content.document
        XCTAssertEqual(opened.source.world, file)
        let before = try await document.readSelection(SelectionRequest(selection: BlockSelection(.zero, .zero)))
        XCTAssertEqual(before.value.palette.first?.name, "minecraft:stone")
        XCTAssertEqual(try Data(contentsOf: file), original)
        let region = BlockSelection(.zero, .zero)
        let dirt = BlockState(name: "minecraft:dirt", properties: [:])
        _ = try await document.fill(region, with: dirt, id: UUID())
        _ = try await document.save()
        XCTAssertEqual(try StructureFormat.read(file).state(.zero), dirt)
        _ = try await document.undo(id: UUID())
        let restored = try await document.readSelection(SelectionRequest(selection: region))
        XCTAssertEqual(restored.value.state(.zero)?.name, "minecraft:stone")
        _ = try await document.save()
        XCTAssertEqual(try StructureFormat.read(file).state(.zero)?.name, "minecraft:stone")
        let status = await document.status()
        XCTAssertFalse(status.isDirty)
        XCTAssertTrue(status.canRedo)
    }

    func testPreparedUnsavedStructureCanChooseItsFirstBackingAndRefreshItsSource() async throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("Untitled.nbt")
        let destination = root.appendingPathComponent("Chosen.nbt")
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.air], indices: [0], objects: [])
        let source = try StructureSource(value: value, file: file)
        let opened = try await DocumentContent.open(file, structure: source, using: WorkPool(name: "Untitled data", count: 1))
        let document = opened.content.document
        let region = BlockSelection(.zero, .zero)
        _ = try await document.fill(region, with: BlockState(name: "minecraft:stone", properties: [:]), id: UUID())
        _ = try await document.save(destination: DocumentPersistence.newStructure(source, destination))
        let column = try await opened.content.store.documentSource(.init(x: 0, z: 0))
        XCTAssertEqual(column?.column.sections[0]?.state(0, 0, 0).name, "minecraft:stone")
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(try StructureFormat.read(destination).state(.zero)?.name, "minecraft:stone")
        let location = await document.persistence?.url
        XCTAssertEqual(location, destination)
    }

    func testCancellingQueuedDataOpeningDoesNotDeliverAContentOrTouchTheInput() async throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = try writeStructure(in: root)
        let original = try Data(contentsOf: file)
        let pool = WorkPool(name: "Held data opening", count: 1)
        let release = DispatchSemaphore(value: 0)
        let started = expectation(description: "Opening worker held")
        defer { release.signal() }
        let holding = Task {
            try await pool.run {
                started.fulfill()
                release.wait()
            }
        }
        await fulfillment(of: [started], timeout: 5)
        let opening = Task { try await DocumentContent.open(file, using: pool) }
        try await waitForQueuedWork(pool, 2)
        opening.cancel()
        do {
            _ = try await opening.value
            XCTFail("A cancelled opening must not deliver content")
        } catch { XCTAssertTrue(error is CancellationError) }
        release.signal()
        try await holding.value
        XCTAssertEqual(try Data(contentsOf: file), original)
    }
}
