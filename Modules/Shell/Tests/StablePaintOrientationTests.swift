import Editing
import Formats
import Meshing
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Document
@testable import Shell

@MainActor final class StablePaintOrientationTests: XCTestCase {
    func testPreviewKeepsOakWoodOrientationAcrossHoverFacesStrokeHistoryAndSave() async throws {
        try await exercise(immediate: false)
    }

    func testImmediateKeepsOakWoodOrientationAcrossHoverFacesStrokeHistoryAndSave() async throws {
        try await exercise(immediate: true)
    }

    private func exercise(immediate: Bool) async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(32, 16, 16))
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let support = BlockPosition(x: 15, y: 8, z: 8)
        _ = try await editing.document.fill(BlockSelection(support, support), with: BlockCatalog.resolve("stone"), id: UUID())
        await editing.refreshStatus()
        session.choosePointerTool(.paint)
        editing.brushModel.placeBlocks = true
        editing.brushModel.brushShape = .sphere
        editing.setApplyImmediately(immediate)
        session.choosePalette("minecraft:oak_wood", kind: .block)
        await session.palettePlacement.wait()
        XCTAssertEqual(editing.materialModel.blockIdentifier, "minecraft:oak_wood")
        let directions: [BlockDirection] = [.east, .up, .north]
        let points = directions.map { support + $0.vector }
        for identifier in ["minecraft:oak_wood", "minecraft:oak_wood[axis=x]"] {
            let bytes = try Data(contentsOf: fixture.file)
            let expected = try BlockCatalog.resolve(identifier)
            editing.chooseMaterial(identifier)
            editing.brushModel.brushWidth = 9
            let before = await editing.document.history()
            for normal in BlockDirection.allCases {
                let ray = ray(support: support, normal: normal)
                session.inspection.update(ray, entities: false, placing: true)
                await session.inspection.waitUntilIdle()
                await editing.brushHoverWork.wait()
                await editing.previewWork.wait()
                let ghost = try XCTUnwrap(editing.placement.hint?.validatedEdits().first, editing.previewDetail)
                let cells = try XCTUnwrap(ghost.cells)
                XCTAssertEqual(ghost.state, expected)
                XCTAssertTrue(cells.contains(support + normal.vector))
                for point in cells { XCTAssertEqual(ghost.pattern?.state(at: point) ?? ghost.state, expected) }
            }
            let hovered = await editing.document.history()
            XCTAssertEqual(hovered.cursor, before.cursor)
            XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
            editing.brushModel.brushWidth = 1
            editing.beginStroke(ray(support: support, normal: directions[0]))
            await editing.waitForStroke()
            for normal in directions.dropFirst() {
                editing.sampleStroke(ray(support: support, normal: normal))
                await editing.waitForStroke()
            }
            editing.releaseStroke()
            await editing.waitForStroke()
            await editing.waitForAction()
            await editing.previewWork.wait()
            if !immediate {
                let preview = try XCTUnwrap(editing.preview?.validatedEdits().first, editing.previewDetail)
                for point in try XCTUnwrap(preview.cells) { XCTAssertEqual(preview.pattern?.state(at: point) ?? preview.state, expected) }
                try await assertStates(.air, at: points, editing: editing)
                editing.apply()
                await editing.waitForAction()
            }
            try await assertStates(expected, at: points, editing: editing)
            let accepted = await editing.document.history()
            XCTAssertEqual(accepted.cursor, before.cursor + 1)
            editing.undo()
            await editing.waitForAction()
            try await assertStates(.air, at: points, editing: editing)
            editing.redo()
            await editing.waitForAction()
            try await assertStates(expected, at: points, editing: editing)
            XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
            _ = try await editing.document.save()
            let saved = try StructureSource(file: fixture.file).clipboard
            for point in points { XCTAssertEqual(saved.state(point), expected) }
            editing.undo()
            await editing.waitForAction()
        }
        await session.shutdown()
    }

    private func ray(support: BlockPosition, normal: BlockDirection) -> BlockRay {
        let direction = SIMD3<Double>(normal.vector)
        var ray = BlockRay(origin: support.vector + SIMD3(repeating: 0.5) + direction * 3, direction: -direction)
        ray.placementLook = SIMD3(0.6, -0.2, -0.7)
        return ray
    }

    private func assertStates(_ state: BlockState, at points: [BlockPosition], editing: EditingSession) async throws {
        for point in points {
            let value = try await editing.document.readSelection(SelectionRequest(selection: BlockSelection(point, point)))
            XCTAssertEqual(value.value.state(.zero), state)
        }
    }
}
