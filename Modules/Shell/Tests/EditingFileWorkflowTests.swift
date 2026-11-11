import Assets
import Document
import Editing
import Formats
import Foundation
import Synchronization
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class EditingFileWorkflowTests: XCTestCase {
    private func clipboard(_ name: String = "minecraft:chest") -> BlockClipboard {
        let fields: NBT = .compound(["id": .string("minecraft:chest"), "custom": .longs([1, UInt64.max]), "items": .list(type: 10, [])])
        return BlockClipboard(
            dataVersion: 3955, size: SIMD3(repeating: 1), palette: [BlockState(name: name, properties: [:])], indices: [0],
            objects: [BlockEntity(position: .zero, data: fields)])
    }

    private func folder() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("structura-file-flow-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    func testExplicitImportAndExportKeepTypedDataWithoutChoosingAFileOrChangingTheSource() async throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let input = root.appendingPathComponent("input.nbt")
        let output = root.appendingPathComponent("output.nbt")
        try StructureFormat.write(clipboard(), to: input)
        let original = try Data(contentsOf: input)
        let expected = try StructureFormat.read(input)
        let document = WorldDocument(world: root) { _ in nil }
        let editing = EditingSession(
            document: document,
            chooseFile: { _ in
                XCTFail("An explicit path must not open a picker")
                return nil
            }
        ) { _ in }
        editing.importStructure(from: input)
        await editing.settleCurrentAction()
        XCTAssertEqual(editing.virtualStructure?.value.objects, expected.objects)
        editing.exportSelection(to: output)
        await editing.settleCurrentAction()
        let actual = try StructureFormat.read(output)
        XCTAssertEqual(actual.objects, expected.objects)
        XCTAssertEqual(actual.palette, expected.palette)
        XCTAssertEqual(actual.indices, expected.indices)
        XCTAssertEqual(try Data(contentsOf: input), original)
        let state = await document.status()
        XCTAssertFalse(state.isDirty)
        editing.exportMaterials = MaterialLibrary(textures: [], layers: [:])
        editing.exportModel(to: root.appendingPathComponent("model.stl"))
        await editing.settleCurrentAction()
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("model.stl").path), editing.statusModel.fileMessage)
        await editing.finish()
    }

    func testCancelledRetiredAndSupersededChoicesCannotImportOrWrite() async throws {
        for operation in ["import", "export"] {
            for change in ["cancel", "retire", "clipboard"] {
                let root = try folder()
                defer { try? FileManager.default.removeItem(at: root) }
                let input = root.appendingPathComponent("input.nbt")
                let output = root.appendingPathComponent("output.nbt")
                try StructureFormat.write(clipboard(), to: input)
                let shown = expectation(description: "File choice held")
                let choice = EditingFileChoice(shown: shown)
                let editing = EditingSession(document: WorldDocument(world: root) { _ in nil }, chooseFile: { _ in await choice.file() }) { _ in }
                let original = clipboard("minecraft:stone")
                let newer = clipboard("minecraft:gold_block")
                editing.retainClipboard(original)
                if operation == "import" { editing.importStructure() } else { editing.exportStructure() }
                await fulfillment(of: [shown], timeout: 5)
                let pending = editing.fileSelection.task
                XCTAssertFalse(editing.hasAcceptedWrites)
                if change == "cancel" { editing.cancel() } else if change == "retire" { editing.retire() } else { editing.retainClipboard(newer) }
                choice.finish(operation == "import" ? input : output)
                await pending?.value
                await editing.settleCurrentAction()
                XCTAssertEqual(editing.clipboard?.palette, (change == "clipboard" ? newer : original).palette)
                XCTAssertNil(editing.virtualStructure)
                XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
                XCTAssertFalse(editing.hasAcceptedWrites)
                await editing.finish()
            }
        }
    }

    func testSelectionChangedWhileChoosingExportKeepsDestinationUntouched() async throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let destination = root.appendingPathComponent("output.nbt")
        let original = Data("existing destination".utf8)
        try original.write(to: destination)
        let shown = expectation(description: "Selection destination held")
        let choice = EditingFileChoice(shown: shown)
        let editing = EditingSession(document: WorldDocument(world: root) { _ in nil }, chooseFile: { _ in await choice.file() }) { _ in }
        editing.select(BlockSelection(.zero, .zero))
        editing.exportSelection()
        await fulfillment(of: [shown], timeout: 5)
        editing.select(BlockSelection(BlockPosition(x: 1, y: 0, z: 0), BlockPosition(x: 1, y: 0, z: 0)))
        choice.finish(destination)
        await editing.fileSelection.wait()
        await editing.settleCurrentAction()
        XCTAssertEqual(try Data(contentsOf: destination), original)
        XCTAssertTrue(editing.statusModel.fileMessage.contains("source changed"))
        await editing.finish()
    }

    func testAnAcceptedExportFinishesAfterRetirement() async throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let destination = root.appendingPathComponent("output.nbt")
        let editing = EditingSession(document: WorldDocument(world: root) { _ in nil }) { _ in }
        let value = clipboard()
        editing.retainClipboard(value)
        let release = DispatchSemaphore(value: 0)
        let started = expectation(description: "File worker held")
        defer { release.signal() }
        let holding = Task {
            try await editing.files.run {
                started.fulfill()
                release.wait()
            }
        }
        await fulfillment(of: [started], timeout: 5)
        editing.exportStructure(to: destination)
        XCTAssertTrue(editing.hasAcceptedWrites)
        editing.retire()
        release.signal()
        try await holding.value
        await editing.waitForAcceptedWrites()
        XCTAssertEqual(try StructureFormat.read(destination).objects.first?.data["custom"], .longs([1, UInt64.max]))
        XCTAssertFalse(editing.hasAcceptedWrites)
        await editing.finish()
    }

    func testFinishingCancelsFileChoicesOnceAndRejectsLateDestinations() async throws {
        for drainRendering in [false, true] {
            for operation in ["import", "export"] {
                let root = try folder()
                defer { try? FileManager.default.removeItem(at: root) }
                let input = root.appendingPathComponent("input.nbt")
                let output = root.appendingPathComponent("output.nbt")
                try StructureFormat.write(clipboard(), to: input)
                let original = try Data(contentsOf: input)
                let shown = expectation(description: "File choice held")
                let choice = EditingFileChoice(shown: shown)
                defer { choice.finish(nil) }
                var cancellations = 0
                let editing = EditingSession(
                    document: WorldDocument(world: root) { _ in nil },
                    chooseFile: { _ in await choice.file() }, cancelFileChoice: { cancellations += 1 }
                ) { _ in }
                let value = clipboard("minecraft:stone")
                editing.retainClipboard(value)
                if operation == "import" { editing.importStructure() } else { editing.exportStructure() }
                await fulfillment(of: [shown], timeout: 5)
                let pending = editing.fileSelection.task
                await editing.finish(drainRendering: drainRendering)
                XCTAssertTrue(editing.retired)
                XCTAssertFalse(editing.fileSelection.running)
                XCTAssertEqual(cancellations, 1)
                choice.finish(operation == "import" ? input : output)
                await pending?.value
                await editing.settleCurrentAction()
                XCTAssertEqual(editing.clipboard?.palette, value.palette)
                XCTAssertNil(editing.virtualStructure)
                XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
                XCTAssertFalse(editing.hasAcceptedWrites)
                XCTAssertEqual(try Data(contentsOf: input), original)
                editing.retire()
                await editing.finish(drainRendering: drainRendering)
                XCTAssertEqual(cancellations, 1)
            }
        }
    }

    func testFinishingWaitsForAcceptedExportsInBothRenderingModes() async throws {
        for drainRendering in [false, true] {
            let root = try folder()
            defer { try? FileManager.default.removeItem(at: root) }
            let output = root.appendingPathComponent("output.nbt")
            let retiring = expectation(description: "Editor stops accepting changes")
            let editing = EditingSession(document: WorldDocument(world: root) { _ in nil }, cancelFileChoice: { retiring.fulfill() }) { _ in }
            let value = clipboard()
            editing.retainClipboard(value)
            let release = DispatchSemaphore(value: 0)
            let started = expectation(description: "File worker held")
            defer { release.signal() }
            let holding = Task {
                try await editing.files.run {
                    started.fulfill()
                    release.wait()
                }
            }
            await fulfillment(of: [started], timeout: 5)
            editing.exportStructure(to: output)
            let held = Mutex(true)
            let premature = expectation(description: "Finishing waits for the accepted export")
            premature.isInverted = true
            let finishing = Task {
                await editing.finish(drainRendering: drainRendering)
                if held.withLock({ $0 }) { premature.fulfill() }
            }
            await fulfillment(of: [retiring], timeout: 5)
            await fulfillment(of: [premature], timeout: 0.05)
            held.withLock { $0 = false }
            release.signal()
            try await holding.value
            await finishing.value
            XCTAssertFalse(editing.hasAcceptedWrites)
            let actual = try StructureFormat.read(output)
            XCTAssertEqual(actual.palette, value.palette)
            XCTAssertEqual(actual.objects, value.objects.map { $0.moved(to: $0.position) })
        }
    }
}

@MainActor private final class EditingFileChoice {
    let shown: XCTestExpectation
    private var continuation: CheckedContinuation<URL?, Never>?
    init(shown: XCTestExpectation) { self.shown = shown }
    func file() async -> URL? {
        await withCheckedContinuation { continuation in
            self.continuation = continuation
            shown.fulfill()
        }
    }
    func finish(_ file: URL?) {
        continuation?.resume(returning: file)
        continuation = nil
    }
}
