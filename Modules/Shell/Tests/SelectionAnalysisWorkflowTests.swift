import Assets
import Document
import Editing
import Formats
import WorldModel
import XCTest

@testable import Shell

@MainActor final class SelectionAnalysisWorkflowTests: XCTestCase {
    func testAutomaticInfoAnalysisKeepsItsFailureLocalAndRetriesOnlyForANewInput() async throws {
        let scenario = try SelectionAnalysisScenario()
        defer { scenario.fixture.remove() }
        await scenario.fixture.open()
        let editing = try XCTUnwrap(scenario.fixture.session.editing)
        editing.select(scenario.a)
        editing.statusModel.fileMessage = "Current document status"
        editing.exportMaterials = MaterialLibrary(textures: [], layers: [:], blockCatalog: .failure(WorldError.invalid("Info analysis refused")))
        editing.analyzeSelection(reportStatus: false, automatically: true)
        await editing.waitForDataChange()
        XCTAssertTrue(editing.currentAnalysisFailure?.contains("Info analysis refused") == true)
        XCTAssertEqual(editing.currentSelectionComposition?.value.blocks, 8)
        XCTAssertEqual(editing.statusModel.fileMessage, "Current document status")
        editing.analyzeSelection(reportStatus: false, automatically: true)
        XCTAssertFalse(editing.fileBusy)
        editing.exportMaterials = MaterialLibrary(textures: [], layers: [:])
        editing.analyzeSelection(reportStatus: false, automatically: true)
        await editing.waitForDataChange()
        XCTAssertNotNil(editing.currentAnalysis)
        XCTAssertNil(editing.currentAnalysisFailure)
        XCTAssertEqual(editing.statusModel.fileMessage, "Current document status")
        await scenario.fixture.session.shutdown()
    }

    func testLateCatalogFailureCannotReportIntoAnotherTargetOrMaterialOwner() async throws {
        for change in 0..<4 {
            let scenario = try SelectionAnalysisScenario()
            defer { scenario.fixture.remove() }
            await scenario.fixture.open()
            let editing = try XCTUnwrap(scenario.fixture.session.editing)
            let issues = IssueLog(directory: nil)
            editing.issues = issues
            editing.exportMaterials = MaterialLibrary(textures: [], layers: [:], blockCatalog: .failure(WorldError.invalid("Retired selection catalog")))
            editing.select(scenario.a)
            let release = DispatchSemaphore(value: 0)
            defer { release.signal() }
            let held = try await holdFiles(editing, release: release)
            editing.analyzeSelection()
            try await waitForQueuedAnalysis(editing)
            if change < 2 {
                editing.select(scenario.b)
                if change == 1 { editing.select(scenario.a) }
            } else if change == 2 {
                editing.exportMaterials = MaterialLibrary(textures: [], layers: [:])
            } else {
                let replacement = MaterialLibrary(textures: [], layers: [:], blockCatalog: .failure(WorldError.invalid("Current selection catalog")))
                XCTAssertEqual(replacement.fingerprint, editing.exportMaterials?.fingerprint)
                editing.exportMaterials = replacement
            }
            release.signal()
            try await held.value
            await editing.waitForDataChange()
            XCTAssertNil(editing.currentAnalysis)
            XCTAssertTrue(issues.issues.isEmpty)
            XCTAssertFalse(editing.statusModel.fileMessage.contains("Retired selection catalog"))
            await scenario.fixture.session.shutdown()
        }
    }

    func testRefusedCatalogReportsItsCauseWithoutAcceptingAnAnalysisAndCanRetry() async throws {
        let scenario = try SelectionAnalysisScenario()
        defer { scenario.fixture.remove() }
        await scenario.fixture.open()
        let editing = try XCTUnwrap(scenario.fixture.session.editing)
        let before = try Data(contentsOf: scenario.fixture.file)
        let issues = IssueLog(directory: nil)
        editing.issues = issues
        editing.exportMaterials = MaterialLibrary(textures: [], layers: [:], blockCatalog: .failure(WorldError.invalid("Selection catalog refused")))
        editing.select(scenario.a)
        editing.analyzeSelection()
        await editing.waitForDataChange()
        XCTAssertNil(editing.currentAnalysis)
        XCTAssertTrue(editing.statusModel.fileMessage.contains("Selection catalog refused"))
        XCTAssertTrue(issues.issues.contains { $0.text.contains("Selection catalog refused") })
        editing.exportMaterials = MaterialLibrary(textures: [], layers: [:])
        editing.analyzeSelection()
        await editing.waitForDataChange()
        XCTAssertEqual(editing.currentAnalysis?.analysis.structure.occupiedCells, 8)
        XCTAssertEqual(try Data(contentsOf: scenario.fixture.file), before)
        await scenario.fixture.session.shutdown()
    }

    func testFinishedAnalysisCannotDescribeAnotherSelection() async throws {
        let scenario = try SelectionAnalysisScenario()
        defer { scenario.fixture.remove() }
        await scenario.fixture.open()
        let editing = try XCTUnwrap(scenario.fixture.session.editing)
        let before = try Data(contentsOf: scenario.fixture.file)
        editing.select(scenario.a)
        editing.analyzeSelection()
        await editing.waitForDataChange()
        let result = try XCTUnwrap(editing.currentAnalysis)
        XCTAssertTrue(result.summary.contains("stone 8"), result.summary)
        XCTAssertEqual(result.usedMaterials, ["minecraft:stone"])
        editing.select(scenario.b)
        XCTAssertNil(editing.currentAnalysis)
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let held = try await holdFiles(editing, release: release)
        editing.select(scenario.a)
        XCTAssertEqual(editing.currentAnalysis?.summary, result.summary)
        editing.analyzeSelection()
        XCTAssertFalse(editing.fileBusy)
        XCTAssertEqual(editing.files.outstanding, 1)
        release.signal()
        try await held.value
        editing.select(scenario.b)
        editing.analyzeSelection()
        await editing.waitForDataChange()
        let other = try XCTUnwrap(editing.currentAnalysis)
        XCTAssertTrue(other.summary.contains("gold_block 27"), other.summary)
        XCTAssertFalse(other.summary.contains("stone 8"))
        XCTAssertEqual(other.usedMaterials, ["minecraft:gold_block"])
        XCTAssertEqual(try Data(contentsOf: scenario.fixture.file), before)
        await scenario.fixture.session.shutdown()
    }

    func testQueuedAnalysisRejectsSelectionChangesIncludingReturnToTheSameBounds() async throws {
        let scenario = try SelectionAnalysisScenario()
        defer { scenario.fixture.remove() }
        await scenario.fixture.open()
        let editing = try XCTUnwrap(scenario.fixture.session.editing)
        for returnToA in [false, true] {
            editing.select(scenario.a)
            let release = DispatchSemaphore(value: 0)
            defer { release.signal() }
            let held = try await holdFiles(editing, release: release)
            editing.analyzeSelection()
            try await waitForQueuedAnalysis(editing)
            editing.select(scenario.b)
            XCTAssertEqual(editing.selection, scenario.b)
            if returnToA { editing.select(scenario.a) }
            release.signal()
            try await held.value
            await editing.waitForDataChange()
            XCTAssertNil(editing.currentAnalysis)
        }
        await scenario.fixture.session.shutdown()
    }

    func testQueuedAnalysisCannotReturnAfterItsContentsChange() async throws {
        let scenario = try SelectionAnalysisScenario()
        defer { scenario.fixture.remove() }
        await scenario.fixture.open()
        let editing = try XCTUnwrap(scenario.fixture.session.editing)
        let area = scenario.a
        editing.select(area)
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let held = try await holdFiles(editing, release: release)
        editing.analyzeSelection()
        try await waitForQueuedAnalysis(editing)
        editing.select(scenario.b)
        editing.perform { document, id in
            try await document.fill(area, with: BlockState(name: "minecraft:glass", properties: [:]), id: id)
        }
        await editing.waitForAction()
        editing.select(area)
        release.signal()
        try await held.value
        await editing.waitForDataChange()
        XCTAssertNil(editing.currentAnalysis)
        editing.analyzeSelection()
        await editing.waitForDataChange()
        XCTAssertTrue(try XCTUnwrap(editing.currentAnalysis).summary.contains("glass 8"))
        await scenario.fixture.session.shutdown()
    }

    func testUndoAndRedoInvalidateTheFinishedReport() async throws {
        let scenario = try SelectionAnalysisScenario()
        defer { scenario.fixture.remove() }
        await scenario.fixture.open()
        let editing = try XCTUnwrap(scenario.fixture.session.editing)
        let area = scenario.a
        editing.select(area)
        editing.perform { document, id in
            try await document.fill(area, with: BlockState(name: "minecraft:gold_block", properties: [:]), id: id)
        }
        await editing.waitForAction()
        editing.analyzeSelection()
        await editing.waitForDataChange()
        XCTAssertTrue(try XCTUnwrap(editing.currentAnalysis).summary.contains("gold_block 8"))
        editing.undo()
        await editing.waitForAction()
        XCTAssertNil(editing.currentAnalysis)
        editing.analyzeSelection()
        await editing.waitForDataChange()
        XCTAssertTrue(try XCTUnwrap(editing.currentAnalysis).summary.contains("stone 8"))
        editing.redo()
        await editing.waitForAction()
        XCTAssertNil(editing.currentAnalysis)
        editing.analyzeSelection()
        await editing.waitForDataChange()
        XCTAssertTrue(try XCTUnwrap(editing.currentAnalysis).summary.contains("gold_block 8"))
        await scenario.fixture.session.shutdown()
    }

    func testLateCompletionAndCancellationKeepTheCurrentActionError() async throws {
        let scenario = try SelectionAnalysisScenario()
        defer { scenario.fixture.remove() }
        await scenario.fixture.open()
        let editing = try XCTUnwrap(scenario.fixture.session.editing)
        for cancel in [false, true] {
            editing.select(scenario.a)
            let release = DispatchSemaphore(value: 0)
            defer { release.signal() }
            let held = try await holdFiles(editing, release: release)
            editing.analyzeSelection()
            try await waitForQueuedAnalysis(editing)
            editing.select(scenario.b)
            if cancel { editing.cancel() }
            editing.fail(WorldError.invalid("The current edit cannot be applied"))
            let error = editing.statusModel.actionError
            release.signal()
            try await held.value
            await editing.waitForDataChange()
            XCTAssertNil(editing.currentAnalysis)
            XCTAssertEqual(editing.statusModel.actionError, error)
        }
        await scenario.fixture.session.shutdown()
    }

    private func holdFiles(_ editing: EditingSession, release: DispatchSemaphore) async throws -> Task<Void, Error> {
        let started = expectation(description: "File worker held")
        let files = editing.files
        let task = Task {
            try await files.run {
                started.fulfill()
                release.wait()
            }
        }
        await fulfillment(of: [started], timeout: 5)
        return task
    }

    private func waitForQueuedAnalysis(_ editing: EditingSession) async throws {
        let deadline = ProcessInfo.processInfo.systemUptime + 5
        while editing.files.outstanding < 2 && ProcessInfo.processInfo.systemUptime < deadline { await Task.yield() }
        XCTAssertEqual(editing.files.outstanding, 2, "Analyze must capture its selection before the target changes")
    }
}

@MainActor struct SelectionAnalysisScenario {
    let fixture: EditorFeedbackFixture
    let a = BlockSelection(.zero, .init(x: 1, y: 1, z: 1))
    let b = BlockSelection(.init(x: 4, y: 0, z: 0), .init(x: 6, y: 2, z: 2))

    init() throws {
        fixture = try EditorFeedbackFixture()
        let size = SIMD3(7, 3, 3)
        var indices = [UInt32](repeating: 0, count: size.x * size.y * size.z)
        for y in 0..<size.y {
            for z in 0..<size.z {
                for x in 0..<size.x {
                    if a.contains(.init(x: x, y: y, z: z)) { indices[x + z * size.x + y * size.x * size.z] = 1 }
                    if b.contains(.init(x: x, y: y, z: z)) { indices[x + z * size.x + y * size.x * size.z] = 2 }
                }
            }
        }
        try StructureFormat.write(
            BlockClipboard(
                dataVersion: 3955, size: size,
                palette: [
                    .air,
                    BlockState(name: "minecraft:stone", properties: [:]), BlockState(name: "minecraft:gold_block", properties: [:]),
                ],
                indices: indices, objects: []), to: fixture.file)
    }
}
