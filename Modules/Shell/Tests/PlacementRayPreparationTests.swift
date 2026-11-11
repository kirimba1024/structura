import Document
import Editing
import Meshing
import Voxel
import WorldModel
import XCTest

@MainActor final class PlacementRayPreparationTests: XCTestCase {
    private func document() -> WorldDocument {
        let address = ColumnAddress(x: 0, z: 0)
        let page = SectionPage(y: 0, palette: [BlockState(name: "minecraft:stone", properties: [:])], indices: [UInt16](repeating: 0, count: 4096))
        let column = ChunkColumn(address: address, dataVersion: 3955, sections: [0: page], sourceBytes: 0, fingerprint: 0)
        let source = DocumentSource(column: column, digest: Data([1]))
        return WorldDocument(world: URL(fileURLWithPath: "/in-memory/placement-ray-preparation")) { $0 == address ? source : nil }
    }

    private var clipboard: BlockClipboard {
        BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [BlockState(name: "minecraft:glass", properties: [:])], indices: [0], objects: [])
    }

    private func ray(_ x: Int) -> BlockRay { BlockRay(origin: SIMD3(Double(x) + 0.5, 30, 2.5), direction: SIMD3(0, -1, 0)) }

    func testSelectAndFixedPreviewDoNotPreparePlacementRays() async throws {
        let editing = EditingSession(document: document()) { _ in }
        var prepared = 0
        func prepare() -> BlockRay {
            prepared += 1
            return ray(8)
        }
        for _ in 0..<1000 { editing.trackPlacement(prepare()) }
        XCTAssertEqual(prepared, 0)
        XCTAssertNil(editing.preview)
        editing.retainClipboard(clipboard)
        editing.paste(followCursor: false)
        let origin = try XCTUnwrap(editing.preview?.placement?.origin)
        prepared = 0
        for _ in 0..<1000 { editing.trackPlacement(prepare()) }
        await editing.placement.waitForTracking()
        XCTAssertEqual(prepared, 0)
        XCTAssertEqual(editing.preview?.placement?.origin, origin)
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        await editing.finish()
    }

    func testActivePasteAndStampPrepareEachTargetOnceAndKeepTheLastTarget() async throws {
        for stamping in [false, true] {
            let editing = EditingSession(document: document()) { _ in }
            editing.retainClipboard(clipboard)
            editing.paste(stamping: stamping)
            var prepared = 0
            func prepare(_ x: Int) -> BlockRay {
                prepared += 1
                return ray(x)
            }
            for x in [2, 5, 8] {
                editing.trackPlacement(prepare(x))
                await editing.placement.waitForTracking()
                let actual = stamping ? editing.placement.hint?.extent.lower : editing.preview?.placement?.origin
                XCTAssertEqual(actual, BlockPosition(x: x, y: 16, z: 2))
            }
            XCTAssertEqual(prepared, 3)
            editing.placement.stop()
            editing.trackPlacement(prepare(10))
            await editing.placement.waitForTracking()
            XCTAssertEqual(prepared, 3)
            let history = await editing.document.history()
            XCTAssertTrue(history.entries.isEmpty)
            await editing.finish()
        }
    }

    func testBusyPlacementRejectsRayPreparationBeforeTheWorkStarts() async {
        let document = document()
        let operations = EditingOperations(document: document)
        let placement = PlacementSession(document: document, operations: operations)
        placement.followsCursor = true
        placement.stamp = StampPlacement(clipboard: clipboard, anchor: .zero, predicate: .any, includeAir: true)
        operations.start(kind: .preparation, work: { _, _ in }) { _ in }
        XCTAssertTrue(operations.busy)
        var prepared = 0
        func prepare() -> BlockRay {
            prepared += 1
            return ray(8)
        }
        for _ in 0..<1000 {
            placement.track(prepare(), anchor: .zero, entityOnly: false) { _ in
                XCTFail("Busy placement moved")
            } failed: {
                XCTFail($0.localizedDescription)
            }
            placement.trackStamp(prepare()) { XCTFail($0.localizedDescription) }
        }
        XCTAssertEqual(prepared, 0)
        await operations.waitForAction()
        await placement.waitForTracking()
        XCTAssertNil(placement.hint)
        placement.stop()
        operations.retire()
    }

    func testUnavailableRayKeepsTheShownPlacementAndDoesNotCreateAStampHint() async throws {
        for stamping in [false, true] {
            let editing = EditingSession(document: document()) { _ in }
            editing.retainClipboard(clipboard)
            editing.paste(stamping: stamping)
            let origin = editing.preview?.placement?.origin
            var prepared = 0
            func prepare() -> BlockRay? {
                prepared += 1
                return nil
            }
            editing.trackPlacement(prepare())
            await editing.placement.waitForTracking()
            XCTAssertEqual(prepared, 1)
            XCTAssertEqual(editing.preview?.placement?.origin, origin)
            XCTAssertNil(editing.placement.hint)
            let history = await editing.document.history()
            XCTAssertTrue(history.entries.isEmpty)
            await editing.finish()
        }
    }

    func testClickConfirmationRejectsMotionPreparationAndThenTrackingResumes() async {
        let document = document()
        let operations = EditingOperations(document: document)
        let placement = PlacementSession(document: document, operations: operations)
        placement.followsCursor = true
        var target: SIMD3<Double>?
        var accepted = false
        var prepared = 0
        placement.confirm(ray(2), anchor: .zero, entityOnly: false) {
            target = $0
            return true
        } accept: {
            accepted = true
        } failed: {
            XCTFail($0.localizedDescription)
        }
        XCTAssertTrue(placement.confirming)
        func prepare() -> BlockRay {
            prepared += 1
            return ray(8)
        }
        for _ in 0..<1000 {
            placement.track(prepare(), anchor: .zero, entityOnly: false) { _ in
                XCTFail("Motion replaced the click")
            } failed: {
                XCTFail($0.localizedDescription)
            }
        }
        XCTAssertEqual(prepared, 0)
        await placement.waitForTracking()
        XCTAssertTrue(accepted)
        XCTAssertEqual(target, SIMD3(2, 16, 2))
        placement.track(prepare(), anchor: .zero, entityOnly: false) {
            target = $0
        } failed: {
            XCTFail($0.localizedDescription)
        }
        await placement.waitForTracking()
        XCTAssertEqual(prepared, 1)
        XCTAssertEqual(target, SIMD3(8, 16, 2))
        placement.stop()
        operations.retire()
    }
}
