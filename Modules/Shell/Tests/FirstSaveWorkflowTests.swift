import DataEditing
import Document
import Editing
import Formats
import Foundation
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Shell

@MainActor final class FirstSaveWorkflowTests: XCTestCase {
    private let dirt = BlockState(name: "minecraft:dirt", properties: [:])

    func testSaveAllChoosesTheFirstFileOnceAndKeepsTheSameDocumentAndHistory() async throws {
        let fixture = try FirstSaveFixture()
        defer { fixture.remove() }
        var choices = 0
        let editing = fixture.editor {
            choices += 1
            return fixture.destination
        }
        _ = try await editing.document.fill(BlockSelection(.zero, .zero), with: dirt, id: UUID())
        let before = await editing.document.history()
        let players = PlayerSession()
        try await WorkspaceSave.run([.init(editing: editing, players: players)]) {}
        let history = await editing.document.history()
        let location = await editing.document.persistence?.url
        XCTAssertTrue(editing.document === fixture.document)
        XCTAssertEqual(history.entries.count, 1)
        XCTAssertEqual(history.entries.first?.commandID, before.entries.first?.commandID)
        XCTAssertEqual(location, fixture.destination)
        XCTAssertEqual(editing.structure?.file, fixture.destination)
        XCTAssertFalse(editing.isNewStructure)
        XCTAssertFalse(editing.hasUnsavedChanges)
        XCTAssertEqual(try StructureFormat.read(fixture.destination).state(.zero), dirt)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.source.file.path))
        editing.undo()
        await editing.waitForAction()
        try await WorkspaceSave.run([.init(editing: editing, players: players)]) {}
        XCTAssertEqual(choices, 1)
        XCTAssertEqual(try StructureFormat.read(fixture.destination).state(.zero), .air)
        XCTAssertTrue(editing.statusModel.canRedo)
        await editing.finish()
    }

    func testCancelAndInvalidDestinationsKeepTheUntitledSourceAndAcceptedEdit() async throws {
        for choice in ["cancel", "same source", "existing", "extension"] {
            let fixture = try FirstSaveFixture()
            defer { fixture.remove() }
            let existing = fixture.root.appendingPathComponent("existing.nbt")
            let bytes = Data([1, 2, 3])
            try bytes.write(to: existing)
            let file: URL? =
                switch choice {
                case "cancel": nil
                case "same source": fixture.source.file
                case "existing": existing
                default: fixture.root.appendingPathComponent("structure.txt")
                }
            let editing = fixture.editor { file }
            _ = try await editing.document.fill(BlockSelection(.zero, .zero), with: dirt, id: UUID())
            do {
                try await editing.saveAccepted(refreshView: false)
                XCTFail("Accepted \(choice)")
            } catch {
                if file == nil {
                    XCTAssertTrue(error is CancellationError)
                } else {
                    XCTAssertTrue(error.localizedDescription.contains("Choose a new"), error.localizedDescription)
                }
            }
            let history = await editing.document.history()
            let location = await editing.document.persistence?.url
            let needsSaving = await editing.needsSaving()
            XCTAssertEqual(history.entries.count, 1, choice)
            XCTAssertEqual(location, fixture.source.file, choice)
            XCTAssertTrue(editing.isNewStructure, choice)
            XCTAssertTrue(needsSaving, choice)
            XCTAssertFalse(editing.hasAcceptedWrites, choice)
            XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.destination.path), choice)
            XCTAssertEqual(try Data(contentsOf: existing), bytes, choice)
            await editing.finish()
        }
    }

    func testAPathReturnedAfterRetirementCancellationOrFinishingCannotStartAWrite() async throws {
        for action in ["cancel", "retire", "finish"] {
            let fixture = try FirstSaveFixture()
            defer { fixture.remove() }
            let shown = expectation(description: "Waiting for destination")
            let choice = FirstSaveChoice(shown: shown)
            let editing = fixture.editor { await choice.file() }
            let saving = Task { try await editing.saveAccepted(refreshView: false) }
            defer { choice.finish(fixture.destination) }
            await fulfillment(of: [shown], timeout: 5)
            XCTAssertFalse(editing.hasAcceptedWrites)
            switch action {
            case "cancel": saving.cancel()
            case "retire": editing.retire()
            default: await editing.finish()
            }
            choice.finish(fixture.destination)
            do {
                try await saving.value
                XCTFail("Accepted a late destination")
            } catch { XCTAssertTrue(error is CancellationError) }
            XCTAssertTrue(editing.isNewStructure)
            XCTAssertEqual(editing.structure?.file, fixture.source.file)
            XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.destination.path))
            await editing.finish()
        }
    }

    func testNewPreviewOrNBTInputWhileChoosingAFileMustBeReviewedBeforeSave() async throws {
        for preview in [false, true] {
            let fixture = try FirstSaveFixture()
            defer { fixture.remove() }
            let shown = expectation(description: "Waiting for destination")
            let choice = FirstSaveChoice(shown: shown)
            let editing = fixture.editor { await choice.file() }
            let saving = Task { try await editing.saveAccepted(refreshView: false) }
            defer { choice.finish(fixture.destination) }
            await fulfillment(of: [shown], timeout: 5)
            if preview {
                editing.replacePreview(.edit(RegionEdit(selection: BlockSelection(.zero, .zero), state: dirt)), accepting: editing.pendingNBTDraft)
            } else {
                _ = editing.objectModel.drafts.install(.block(.zero), revision: 0, text: "{}", reload: false)
                editing.objectModel.drafts.blockText = "{Custom:9L}"
            }
            choice.finish(fixture.destination)
            do {
                try await saving.value
                XCTFail("Saved unreviewed input")
            } catch { XCTAssertTrue(error.localizedDescription.contains(preview ? "preview" : "NBT drafts"), error.localizedDescription) }
            XCTAssertTrue(editing.isNewStructure)
            XCTAssertTrue(editing.hasUnsavedChanges)
            XCTAssertFalse(editing.hasAcceptedWrites)
            XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.destination.path))
            if preview { XCTAssertNotNil(editing.preview) } else { XCTAssertEqual(editing.objectModel.drafts.blockText, "{Custom:9L}") }
            await editing.finish()
        }
    }
}

private struct FirstSaveFixture {
    let root: URL
    let source: StructureSource
    let destination: URL
    let document: WorldDocument

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        destination = root.appendingPathComponent("Chosen.nbt")
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.air], indices: [0], objects: [])
        source = try StructureSource(value: value, file: root.appendingPathComponent("Untitled.nbt"))
        let backing = DocumentPersistence.structure(source)
        document = WorldDocument(world: source.file, bounds: source.bounds, persistence: backing) { try backing.source($0) }
    }

    @MainActor func editor(choose: @escaping @MainActor () async -> URL?) -> EditingSession {
        let editing = EditingSession(document: document, structure: source, chooseFirstSaveFile: choose) { _ in }
        editing.isNewStructure = true
        return editing
    }

    func remove() { try? FileManager.default.removeItem(at: root) }
}

@MainActor private final class FirstSaveChoice {
    let shown: XCTestExpectation
    private var pending: CheckedContinuation<URL?, Never>?
    init(shown: XCTestExpectation) { self.shown = shown }
    func file() async -> URL? {
        await withCheckedContinuation {
            pending = $0
            shown.fulfill()
        }
    }
    func finish(_ file: URL?) {
        pending?.resume(returning: file)
        pending = nil
    }
}
