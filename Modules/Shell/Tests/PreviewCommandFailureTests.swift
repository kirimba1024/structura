import Assets
import Document
import Editing
import Formats
import Voxel
import WorldModel
import XCTest

@MainActor final class PreviewCommandFailureTests: XCTestCase {
    func testDisplayFailureKeepsThePreparedCommandWithoutAllowingAnUnshownApply() async throws {
        let fixture = try ScenarioFixture(size: SIMD3(repeating: 16))
        defer { fixture.remove() }
        let document = try await fixture.document()
        let point = BlockPosition(x: 1, y: 1, z: 1)
        let proposal = EditProposal.edit(RegionEdit(selection: BlockSelection(point, point), state: .init(name: "minecraft:dirt", properties: [:])))
        try await assertFailure(proposal, in: document, message: "GPU upload failed")
    }

    func testEntityGeometryFailureKeepsThePreparedCommandWithoutAllowingAnUnshownApply() async throws {
        let root = try EntityCreation(identifier: "minecraft:cow").build(at: SIMD3(repeating: 1.5), dataVersion: 3955)
        let fixture = try ScenarioFixture(size: SIMD3(repeating: 16), entities: [root])
        defer { fixture.remove() }
        let document = try await fixture.document()
        let column = try await document.column(.init(x: 0, z: 0))
        let before = try XCTUnwrap(column?.entities.first)
        guard case .compound(var fields) = before.data else { return XCTFail("Invalid entity fixture") }
        fields["Health"] = .float(7)
        let after = try XCTUnwrap(WorldEntity.read(.list(type: 10, [.compound(fields)])).first)
        let proposal = EditProposal.entity(EntityTransformPlan(before: before, after: after, label: "Edit cow"))
        try await assertFailure(proposal, in: document, message: "Entity models are still loading")
    }

    private func assertFailure(_ proposal: EditProposal, in document: WorldDocument, message: String) async throws {
        let editing = EditingSession(
            document: document,
            showPreview: { geometry in
                guard geometry != nil else { return nil }
                throw WorldError.invalid("GPU upload failed")
            }
        ) { _ in }
        editing.exportMaterials = MaterialLibrary(textures: [], layers: ["stone": 0, "dirt": 1])
        editing.replacePreview(proposal, accepting: editing.pendingNBTDraft)
        await editing.previewWork.wait()
        let command = try XCTUnwrap(editing.presentedPreview?.edit)
        let current = await document.matches(command)
        XCTAssertTrue(current)
        XCTAssertTrue(command.hasChanges)
        XCTAssertNil(editing.presentedPreview?.render)
        XCTAssertEqual(editing.previewFailure, message)
        XCTAssertFalse(editing.canApplyPreview)
        editing.apply()
        await editing.waitForAction()
        let status = await document.status()
        XCTAssertFalse(status.isDirty)
        XCTAssertFalse(status.canUndo)
        editing.cancel()
        XCTAssertNil(editing.presentedPreview)
        XCTAssertNil(editing.preview)
        XCTAssertNil(editing.previewFailure)
        XCTAssertEqual(editing.previewDetail, "")
        await editing.finish()
    }
}
