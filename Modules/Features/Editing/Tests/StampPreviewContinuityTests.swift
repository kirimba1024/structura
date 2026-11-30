import Assets
import Document
import Editing
import Foundation
import Meshing
import Voxel
import WorldModel
import XCTest

@MainActor final class StampPreviewContinuityTests: XCTestCase {
    func testReadyHoverStaysPublishedAtMouseDownInBothApplyModes() async throws {
        for immediate in [false, true] {
            let editing = fixture()
            editing.setApplyImmediately(immediate)
            try await prepareHover(editing)
            let shown = try XCTUnwrap(editing.presentedPreview)
            let identifier = try XCTUnwrap(shown.edit?.identifier)
            let resource = try XCTUnwrap(shown.render).identity
            let before = await editing.document.snapshot()
            XCTAssertTrue(editing.beginStructureStroke(surface))
            XCTAssertNil(editing.placement.hint)
            XCTAssertEqual(editing.presentedPreview?.edit?.identifier, identifier)
            XCTAssertEqual(editing.presentedPreview?.render?.identity, resource)
            XCTAssertEqual(editing.presentedPreview?.generation, shown.generation)
            XCTAssertFalse(editing.canApplyPreview)
            XCTAssertFalse(editing.submitStampHint(at: SIMD3(0, 16, 0)))
            await editing.placement.waitForStamping()
            XCTAssertEqual(editing.presentedPreview?.edit?.identifier, identifier)
            XCTAssertEqual(editing.presentedPreview?.render?.identity, resource)
            editing.cancelStroke()
            await editing.placement.waitForStamping()
            await editing.previewWork.wait()
            XCTAssertNil(editing.presentedPreview)
            let after = await editing.document.snapshot()
            XCTAssertEqual(after.stateDigest, before.stateDigest)
            let history = await editing.document.history()
            XCTAssertTrue(history.entries.isEmpty)
            await editing.finish()
        }
    }

    func testConfirmedMissClearsTheHoverAndReturningToTheSameSurfacePreparesItAgain() async throws {
        let editing = fixture()
        try await prepareHover(editing)
        let old = editing.presentedPreview?.edit?.identifier
        let before = await editing.document.snapshot()
        editing.trackPlacement(miss)
        await editing.placement.waitForTracking()
        await editing.previewWork.wait()
        XCTAssertNil(editing.placement.hint)
        XCTAssertNil(editing.presentedPreview)
        XCTAssertFalse(editing.submitStampHint(at: SIMD3(0, 16, 0)))
        try await prepareHover(editing)
        XCTAssertNotEqual(editing.presentedPreview?.edit?.identifier, old)
        let after = await editing.document.snapshot()
        XCTAssertEqual(after.stateDigest, before.stateDigest)
        await editing.finish()
    }

    func testTransformAfterAMissCannotReviveTheOldSurface() async throws {
        let editing = fixture()
        try await prepareHover(editing)
        editing.trackPlacement(miss)
        await editing.placement.waitForTracking()
        await editing.previewWork.wait()
        try editing.placement.transformStamp(clipboard: value("stone"), anchor: .zero)
        await editing.previewWork.wait()
        XCTAssertNil(editing.placement.hint)
        XCTAssertNil(editing.presentedPreview)
        await editing.finish()
    }

    func testOldMissCannotClearTheNewlyTransformedHover() async throws {
        let editing = fixture()
        try await prepareHover(editing)
        editing.trackPlacement(miss)
        try editing.placement.transformStamp(clipboard: value("stone"), anchor: .zero)
        await editing.placement.waitForTracking()
        await editing.previewWork.wait()
        let hint = try XCTUnwrap(editing.placement.hint)
        let edits = try hint.validatedEdits()
        XCTAssertEqual(edits.first?.clipboard?.palette.first?.name, "minecraft:stone")
        XCTAssertNotNil(editing.presentedPreview?.render)
        XCTAssertNotNil(editing.presentedPreview?.edit)
        XCTAssertNil(editing.previewFailure)
        await editing.finish()
    }

    func testTheFirstConfirmedStrokeTargetReplacesThePreservedHoverAndCancelRejectsLateWork() async throws {
        let editing = fixture()
        try await prepareHover(editing)
        let before = await editing.document.snapshot()
        let next = BlockRay(origin: SIMD3(4.5, 32, 0.5), direction: SIMD3(0, -1, 0))
        XCTAssertTrue(editing.beginStructureStroke(next))
        await editing.placement.waitForStamping()
        XCTAssertEqual(editing.presentedPreview?.proposal.extent.lower, .init(x: 4, y: 16, z: 0))
        XCTAssertEqual(editing.structureStrokeBounds.first?.lower, .init(x: 4, y: 16, z: 0))
        editing.cancelStructureStroke()
        await editing.placement.waitForStamping()
        await editing.previewWork.wait()
        XCTAssertNil(editing.presentedPreview)
        XCTAssertNil(editing.preview)
        let after = await editing.document.snapshot()
        XCTAssertEqual(after.stateDigest, before.stateDigest)
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        await editing.finish()
    }

    func testAFirstConfirmedMissClearsTheConsumedHoverWithoutCreatingACommand() async throws {
        let editing = fixture()
        try await prepareHover(editing)
        let before = await editing.document.snapshot()
        XCTAssertTrue(editing.beginStructureStroke(miss))
        await editing.placement.waitForStamping()
        await editing.previewWork.wait()
        XCTAssertNil(editing.presentedPreview)
        editing.releaseStructureStroke(miss)
        await editing.placement.waitForStamping()
        await editing.previewWork.wait()
        XCTAssertNil(editing.preview)
        XCTAssertNil(editing.presentedPreview)
        let after = await editing.document.snapshot()
        XCTAssertEqual(after.stateDigest, before.stateDigest)
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        await editing.finish()
    }

    func testPinningTheReadyHoverKeepsItsResourceWhileThePlacementBodyUploadWaits() async throws {
        let began = expectation(description: "Pinned body upload held")
        let gate = StampPreviewUploadGate(began)
        defer { Task { await gate.release() } }
        let editing = fixture(show: { await gate.prepare($0) })
        try await prepareHover(editing)
        let original = try XCTUnwrap(editing.presentedPreview?.render)
        let resource = original.identity
        XCTAssertTrue(editing.beginStructureStroke(surface))
        await editing.placement.waitForStamping()
        editing.releaseStructureStroke(surface)
        await fulfillment(of: [began], timeout: 5)
        XCTAssertTrue(editing.placement.pinnedCopy)
        XCTAssertEqual(editing.presentedPreview?.render?.identity, resource)
        await gate.release()
        await editing.placement.waitForStamping()
        await editing.previewWork.wait()
        XCTAssertNotEqual(editing.presentedPreview?.render?.identity, resource)
        XCTAssertNotNil(editing.presentedPreview?.edit)
        editing.apply()
        await editing.waitForAction()
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 1)
        withExtendedLifetime(original) {}
        await editing.finish()
    }

    private var surface: BlockRay { BlockRay(origin: SIMD3(0.5, 32, 0.5), direction: SIMD3(0, -1, 0)) }
    private var miss: BlockRay { BlockRay(origin: SIMD3(0.5, 32, 0.5), direction: SIMD3(0, 1, 0)) }

    private func fixture(
        show: @escaping @Sendable (PreviewGeometry?) async throws -> PreparedPreview? = { geometry in
            geometry.map { PreparedPreview(origin: $0.origin) }
        }
    ) -> EditingSession {
        let address = ColumnAddress(x: 0, z: 0)
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let column = ChunkColumn(
            address: address, dataVersion: 3955,
            sections: [0: SectionPage(y: 0, palette: [stone], indices: [UInt16](repeating: 0, count: 4096))],
            sourceBytes: 0, fingerprint: 0)
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/stamp-continuity-" + UUID().uuidString)) { requested in
            requested == address ? DocumentSource(column: column, digest: Data([1])) : nil
        }
        let editing = EditingSession(document: document, showPreview: show, changed: { _ in })
        editing.exportMaterials = MaterialLibrary(
            textures: [TexturePixels(name: "stone", rgba: [UInt8](repeating: 255, count: 1024))], layers: ["stone": 0, "dirt": 0])
        editing.retainClipboard(value("dirt"))
        editing.setApplyImmediately(false)
        editing.paste(stamping: true)
        return editing
    }

    private func value(_ name: String) -> BlockClipboard {
        BlockClipboard(
            dataVersion: 3955, size: SIMD3(repeating: 1), palette: [BlockState(name: "minecraft:" + name, properties: [:])],
            indices: [0], objects: [])
    }

    private func prepareHover(_ editing: EditingSession) async throws {
        editing.trackPlacement(surface)
        await editing.placement.waitForTracking()
        await editing.previewWork.wait()
        XCTAssertNotNil(editing.placement.hint)
        XCTAssertNotNil(editing.presentedPreview?.edit, editing.previewDetail)
        XCTAssertNotNil(editing.presentedPreview?.render, editing.previewDetail)
    }
}

private actor StampPreviewUploadGate {
    private let began: XCTestExpectation
    private var count = 0
    private var released = false
    private var waiter: CheckedContinuation<Void, Never>?

    init(_ began: XCTestExpectation) { self.began = began }

    func prepare(_ geometry: PreviewGeometry?) async -> PreparedPreview? {
        guard let geometry else { return nil }
        count += 1
        if count == 2, !released {
            began.fulfill()
            await withCheckedContinuation { waiter = $0 }
        }
        return PreparedPreview(origin: geometry.origin)
    }

    func release() {
        released = true
        waiter?.resume()
        waiter = nil
    }
}
