import Assets
import Document
import Editing
import Formats
import Foundation
import TestSupport
import WorldModel
import XCTest

@testable import Shell

@MainActor final class IndividualCatalogWorkflowTests: XCTestCase {
    func testTemplateValidationAndPlacementUseCurrentResourcesWithoutLosingTheInput() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let before = try Data(contentsOf: fixture.file)
        let original = try BlockCatalog.shared.get()
        var blocks = original.blocks
        let lamp = try XCTUnwrap(blocks["minecraft:redstone_lamp"])
        blocks["minecraft:redstone_lamp"] = .init(defaults: ["lit": "true"], properties: lamp.properties)
        let catalog = BlockCatalog(version: original.version, dataVersion: original.dataVersion, blocks: blocks)
        let materials = MaterialLibrary(textures: [], layers: [:], blockCatalog: .success(catalog))
        editing.exportMaterials = materials
        session.openTemplateFields()
        let individual = session.individual
        individual.choose("minecraft:redstone_lamp", kind: .block, in: session)
        await individual.waitUntilIdle()
        let draft = try XCTUnwrap(individual.draft)
        XCTAssertEqual(draft.value.state.properties["lit"], "true")
        XCTAssertTrue(draft.previewIsCurrent)
        let text = draft.value.text
        blocks["minecraft:redstone_lamp"] = .init(defaults: ["lit": "false"], properties: ["lit": ["false"]])
        editing.exportMaterials = MaterialLibrary(
            textures: [], layers: [:], blockCatalog: .success(BlockCatalog(version: "test", dataVersion: 3955, blocks: blocks)))
        individual.refresh(in: session)
        await individual.waitUntilIdle()
        XCTAssertTrue(draft.failure?.contains("Invalid block state property") == true)
        XCTAssertFalse(draft.previewIsCurrent)
        XCTAssertEqual(draft.value.text, text)
        XCTAssertEqual(draft.value.state.properties["lit"], "true")
        editing.exportMaterials = MaterialLibrary(textures: [], layers: [:], blockCatalog: .failure(WorldError.invalid("Placement catalog refused")))
        individual.place(in: session)
        await individual.waitUntilIdle()
        XCTAssertTrue(draft.failure?.contains("Placement catalog refused") == true)
        XCTAssertTrue(session.issues.issues.contains { $0.text.contains("Placement catalog refused") })
        XCTAssertTrue(session.templateFieldsShown)
        XCTAssertNil(editing.preview)
        XCTAssertFalse(editing.isStamping)
        editing.exportMaterials = materials
        individual.refresh(in: session)
        await individual.waitUntilIdle()
        XCTAssertNil(draft.failure)
        XCTAssertTrue(draft.previewIsCurrent)
        individual.place(in: session)
        await individual.waitUntilIdle()
        XCTAssertTrue(editing.isStamping)
        XCTAssertFalse(session.templateFieldsShown)
        XCTAssertEqual(try Data(contentsOf: fixture.file), before)
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        await session.shutdown()
    }

    func testLateCatalogFailureCannotPublishAfterTheMaterialOwnerChanges() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        session.openTemplateFields()
        let individual = session.individual
        individual.choose("minecraft:stone", kind: .block, in: session)
        await individual.waitUntilIdle()
        let draft = try XCTUnwrap(individual.draft)
        for action in 0..<3 {
            let old = MaterialLibrary(textures: [], layers: [:], blockCatalog: .failure(WorldError.invalid("Retired template catalog")))
            editing.exportMaterials = old
            let issueCount = session.issues.issues.count
            let release = DispatchSemaphore(value: 0)
            defer { release.signal() }
            let held = try await holdFiles(editing, release: release)
            switch action {
            case 0: individual.choose("minecraft:oak_log", kind: .block, in: session)
            case 1: individual.refresh(in: session)
            default: individual.place(in: session)
            }
            try await waitForQueuedWork(editing.files, 2)
            let current = MaterialLibrary(textures: [], layers: [:], blockCatalog: .failure(WorldError.invalid("Current template catalog")))
            XCTAssertEqual(current.fingerprint, old.fingerprint)
            editing.exportMaterials = current
            release.signal()
            try await held.value
            await individual.waitUntilIdle()
            XCTAssertTrue(individual.draft === draft)
            XCTAssertFalse(individual.message.contains("Retired template catalog"))
            XCTAssertNil(draft.failure)
            XCTAssertEqual(session.issues.issues.count, issueCount)
            XCTAssertNil(editing.preview)
            XCTAssertFalse(editing.isStamping)
            XCTAssertTrue(session.templateFieldsShown)
        }
        await session.shutdown()
    }

    func testPaintCatalogReportsCurrentFailureAndDropsAChangedOwnersFailure() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let materials = editing.exportMaterials
        let before = editing.materialModel.blockIdentifier
        editing.exportMaterials = MaterialLibrary(textures: [], layers: [:], blockCatalog: .failure(WorldError.invalid("Paint catalog refused")))
        session.choosePalette("minecraft:oak_log", kind: .block)
        await session.palettePlacement.wait()
        XCTAssertEqual(editing.materialModel.blockIdentifier, before)
        XCTAssertTrue(session.issues.issues.contains { $0.text.contains("Paint catalog refused") })
        let count = session.issues.issues.count
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let held = try await holdFiles(editing, release: release)
        session.choosePalette("minecraft:oak_log", kind: .block)
        try await waitForQueuedWork(editing.files, 2)
        editing.exportMaterials = materials
        release.signal()
        try await held.value
        await session.palettePlacement.wait()
        XCTAssertEqual(session.issues.issues.count, count)
        XCTAssertEqual(editing.materialModel.blockIdentifier, before)
        session.choosePalette("minecraft:oak_log", kind: .block)
        await session.palettePlacement.wait()
        XCTAssertEqual(editing.materialModel.blockIdentifier, "minecraft:oak_log")
        await session.shutdown()
    }

    func testRefusedCatalogKeepsThePreviousTemplateAndReportsItsOriginalCause() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let before = try Data(contentsOf: fixture.file)
        session.openTemplateFields()
        let individual = session.individual
        individual.choose("minecraft:stone", kind: .block, in: session)
        await individual.waitUntilIdle()
        let previous = try XCTUnwrap(individual.draft)
        let materials = editing.exportMaterials
        editing.exportMaterials = MaterialLibrary(textures: [], layers: [:], blockCatalog: .failure(WorldError.invalid("Individual catalog refused")))
        individual.choose("minecraft:oak_log", kind: .block, in: session)
        await individual.waitUntilIdle()
        XCTAssertTrue(individual.draft === previous)
        XCTAssertTrue(individual.message.contains("Individual catalog refused"), individual.message)
        XCTAssertTrue(session.issues.issues.contains { $0.text.contains("Individual catalog refused") })
        XCTAssertNil(editing.preview)
        XCTAssertEqual(try Data(contentsOf: fixture.file), before)
        editing.exportMaterials = materials
        individual.choose("minecraft:oak_log", kind: .block, in: session)
        await individual.waitUntilIdle()
        XCTAssertEqual(individual.draft?.value.state.name, "minecraft:oak_log")
        XCTAssertTrue(individual.draft?.previewIsCurrent == true)
        await session.shutdown()
    }

    private func holdFiles(_ editing: EditingSession, release: DispatchSemaphore) async throws -> Task<Void, Error> {
        let started = expectation(description: "Template worker held")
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
}
