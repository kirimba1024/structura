import Document
import Synchronization
import Voxel
import WorldModel
import XCTest

final class PlacementTransformCancellationTests: XCTestCase {
    private enum Stop: Error { case requested }
    private let turn = BlockTransform(axis: .y, mirror: false)

    func testDenseSparseAndEmptyCopiesCanStopDuringTheCellTransform() throws {
        let size = SIMD3(32, 32, 32)
        var counts: [Int] = []
        for mode in 0..<3 {
            let indices: [UInt32] = (0..<32_768).map { mode == 0 || (mode == 1 && $0 % 4096 == 1) ? 0 : BlockClipboard.omitted }
            let clipboard = BlockClipboard(dataVersion: 3955, size: size, palette: [.air], indices: indices, objects: [])
            let validation = try checkpoints { try clipboard.validate(check: $0) }
            let transformed = try checkpoints { _ = try clipboard.transformed(turn, check: $0) }
            let scan = transformed - 2 * validation
            XCTAssertGreaterThanOrEqual(scan, 1 + clipboard.palette.count + indices.count / 4096)
            counts.append(scan)
            let stopAt = validation + clipboard.palette.count + 4
            let calls = Mutex(0)
            XCTAssertThrowsError(
                try clipboard.transformed(
                    turn,
                    check: {
                        if calls.withLock({
                            $0 += 1
                            return $0 == stopAt
                        }) {
                            throw Stop.requested
                        }
                    })
            ) { XCTAssertTrue($0 is Stop) }
            XCTAssertEqual(calls.withLock { $0 }, stopAt)
            XCTAssertEqual(clipboard.indices, indices)
            XCTAssertEqual(clipboard.size, size)
        }
        XCTAssertEqual(Set(counts).count, 1)
    }

    func testPlanForwardsCancellationToItsTailAndKeepsTypedPayloads() throws {
        let foreign = NBT.long(9_007_199_254_740_993)
        let object = BlockEntity(position: .zero, data: .compound(["id": .string("minecraft:chest"), "Foreign": foreign]))
        let entity: NBT = .compound([
            "id": .string("minecraft:pig"), "Pos": .list(type: 6, [.double(0.5), .double(0), .double(0.5)]),
            "Foreign": foreign, "Empty": .list(type: 4, []),
        ])
        let clipboard = BlockClipboard(
            dataVersion: 3955, size: SIMD3(2, 1, 1), palette: [.air], indices: [0, 0], objects: [object], entities: [entity])
        var plan = PlacementPlan(clipboard: clipboard, origin: .init(x: -17, y: 3, z: 16))
        let base = try checkpoints { _ = try plan.transformed(turn, check: $0) }
        plan.tail = .init(clipboard: clipboard, offset: SIMD3(1, 0, 0))
        let total = try checkpoints { _ = try plan.transformed(turn, check: $0) }
        XCTAssertEqual(total - base, base - 1)
        let validation = try checkpoints { try clipboard.validate(check: $0) }
        XCTAssertGreaterThanOrEqual(base - 2 * validation, 1 + clipboard.palette.count + 1 + clipboard.objects.count + 1)
        for threshold in [1, base - validation, base + 1, total] {
            let calls = Mutex(0)
            XCTAssertThrowsError(
                try plan.transformed(
                    turn,
                    check: {
                        if calls.withLock({
                            $0 += 1
                            return $0 == threshold
                        }) {
                            throw Stop.requested
                        }
                    })
            ) { XCTAssertTrue($0 is Stop) }
            XCTAssertEqual(calls.withLock { $0 }, threshold)
        }
        let ready = try plan.transformed(turn)
        XCTAssertEqual(ready.clipboard.objects.first?.data["Foreign"], foreign)
        XCTAssertEqual(ready.tail?.clipboard.entities?.first?["Empty"], .list(type: 4, []))
        XCTAssertEqual(plan.clipboard.objects, [object])
        XCTAssertEqual(plan.clipboard.entities, [entity])
        XCTAssertEqual(plan.tail?.clipboard.indices, [0, 0])
        XCTAssertEqual(plan.tail?.offset, SIMD3(1, 0, 0))
        XCTAssertEqual(plan.origin, .init(x: -17, y: 3, z: 16))
        XCTAssertThrowsError(try plan.transformed(BlockTransform(orientation: .identity), check: { throw Stop.requested })) {
            XCTAssertTrue($0 is Stop)
        }
    }

    private func checkpoints(_ operation: (@Sendable () throws -> Void) throws -> Void) throws -> Int {
        let calls = Mutex(0)
        try operation { calls.withLock { $0 += 1 } }
        return calls.withLock { $0 }
    }
}
