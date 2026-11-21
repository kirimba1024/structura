import Assets
import Concurrency
import Document
import Meshing
import Synchronization
import Voxel
import WorldModel
import XCTest

@testable import Concurrency
@testable import Shell
@testable import WorldModel

final class AlgorithmCancellationTests: XCTestCase {
    private enum Stop: Error { case requested }

    private func source() -> BlockClipboard {
        let size = SIMD3(32, 32, 32)
        return BlockClipboard(
            dataVersion: 3955, size: size, palette: [.air, BlockState(name: "minecraft:stone", properties: [:])],
            indices: (0..<(size.x * size.y * size.z)).map { $0 % 7 == 0 ? 0 : 1 }, objects: [])
    }

    func testCancellationReachesInnerLoopsAndNestedAlgorithms() throws {
        let value = source()
        let solid = try VoxelGrid(value).solid
        let operations: [(String, (@Sendable () throws -> Void) throws -> Void)] = [
            ("components", { _ = try ComponentFilter.components(value, check: $0) }),
            ("voxel labels", { _ = try VoxelComponents.label(solid, size: value.size, connectivity: 26, check: $0) }),
            ("keeping", { _ = try ComponentFilter.keeping(value, check: $0) }),
            ("spatial report", { _ = try SpatialAnalysis.report(value, check: $0) }),
            ("morphology", { _ = try SpatialAnalysis.morphology(value, radius: 3, dilate: true, material: value.palette[1], check: $0) }),
            ("distance", { _ = try SpatialAnalysis.signedDistance(value, check: $0) }),
            ("placement", { _ = try PlacementCleanup.prepare(value, check: $0) }),
            ("cleanup", { _ = try PlacementCleanup.cleanup(value, check: $0) }),
            ("trim", { _ = try PlacementCleanup.trim(value, check: $0) }),
            ("aesthetics", { _ = try AestheticAnalysis.report(value, check: $0) }),
            ("analysis", { _ = try SelectionAnalysis.report(value, check: $0) }),
            ("envelope", { _ = try StructureEnvelope.compute(value, check: $0) }),
            ("EDT", { _ = try VoxelMorphology.squaredDistances(to: solid, size: value.size, check: $0) }),
            ("nearest", { _ = try VoxelMorphology.nearestFeatures(solid, size: value.size, check: $0) }),
            ("closing", { _ = try VoxelMorphology.closed(solid, size: value.size, radius: 2, check: $0) }),
            ("holes", { _ = try VoxelMorphology.filledHoles([Bool](repeating: false, count: solid.count), size: value.size, check: $0) }),
            ("lights", { _ = try LightCoverage.measure(solid, air: solid.map { !$0 }, size: value.size, radius: 7, check: $0) }),
            ("compression", { _ = try StructureCompression.ratio(value, solid: solid, check: $0) }),
        ]
        for (name, operation) in operations {
            for threshold in [1, 5, 13] {
                let calls = Mutex(0)
                XCTAssertThrowsError(
                    try operation {
                        let stop = calls.withLock {
                            $0 += 1
                            return $0 == threshold
                        }
                        if stop { throw Stop.requested }
                    }, name
                ) { error in XCTAssertTrue(error is Stop, name) }
            }
        }
    }

    func testCancellingNumericWorkReleasesTheWorkerForTheNextRequest() async throws {
        let pool = WorkPool(name: "Numeric cancellation", count: 1)
        let value = source()
        let started = expectation(description: "Numeric calculation entered")
        let stopped = expectation(description: "Worker released")
        let gate = DispatchSemaphore(value: 0)
        let calls = Mutex(0)
        defer { gate.signal() }
        let task = Task {
            try await pool.runCancellable { check in
                defer { stopped.fulfill() }
                return try ComponentFilter.components(
                    value,
                    check: {
                        if calls.withLock({
                            $0 += 1
                            return $0 == 5
                        }) {
                            started.fulfill()
                            gate.wait()
                        }
                        try check()
                    })
            }
        }
        await fulfillment(of: [started], timeout: 3)
        task.cancel()
        gate.signal()
        do {
            _ = try await task.value
            XCTFail("Cancelled calculation returned a result")
        } catch is CancellationError {}
        await fulfillment(of: [stopped], timeout: 3)
        let next = try await pool.run { 42 }
        XCTAssertEqual(next, 42)
    }

    func testCancellingPlacementTransformReleasesTheWorkerForTheNextRequest() async throws {
        let pool = WorkPool(name: "Transform cancellation", count: 1)
        let clipboard = source()
        let validation = Mutex(0)
        try clipboard.validate { validation.withLock { $0 += 1 } }
        let stopAt = validation.withLock { $0 } + clipboard.palette.count + 4
        let original = PlacementPlan(clipboard: clipboard, origin: .zero)
        let started = expectation(description: "Transform entered cell scan")
        let stopped = expectation(description: "Transform worker released")
        let gate = DispatchSemaphore(value: 0)
        let calls = Mutex(0)
        defer { gate.signal() }
        let task = Task {
            try await pool.runCancellable { check in
                defer { stopped.fulfill() }
                return try original.transformed(
                    BlockTransform(axis: .y, mirror: false),
                    check: {
                        if calls.withLock({
                            $0 += 1
                            return $0 == stopAt
                        }) {
                            started.fulfill()
                            gate.wait()
                        }
                        try check()
                    })
            }
        }
        await fulfillment(of: [started], timeout: 3)
        task.cancel()
        gate.signal()
        do {
            _ = try await task.value
            XCTFail("Cancelled transform returned a result")
        } catch is CancellationError {}
        await fulfillment(of: [stopped], timeout: 3)
        let next = try await pool.run { 42 }
        XCTAssertEqual(next, 42)
        XCTAssertEqual(calls.withLock { $0 }, stopAt)
        XCTAssertEqual(original.clipboard.indices, clipboard.indices)
        XCTAssertEqual(original.clipboard.objects, clipboard.objects)
    }

    func testCancellingPreviewMaskReleasesTheWorkerForTheNextPreparation() async throws {
        let pool = WorkPool(name: "Preview mask cancellation", count: 1)
        let points = (0..<32_768).map { BlockPosition(x: $0 & 31, y: $0 >> 10, z: $0 >> 5 & 31) }
        let started = expectation(description: "Preview mask entered")
        let stopped = expectation(description: "Preview mask worker released")
        let gate = DispatchSemaphore(value: 0)
        let calls = Mutex(0)
        defer { gate.signal() }
        let task = Task {
            try await pool.runCancellable { check in
                defer { stopped.fulfill() }
                return try PreviewCellMask(points, origin: .zero) {
                    if calls.withLock({
                        $0 += 1
                        return $0 == 13
                    }) {
                        started.fulfill()
                        gate.wait()
                    }
                    try check()
                }
            }
        }
        await fulfillment(of: [started], timeout: 3)
        task.cancel()
        gate.signal()
        do {
            _ = try await task.value
            XCTFail("Cancelled preview mask returned a result")
        } catch is CancellationError {}
        await fulfillment(of: [stopped], timeout: 3)
        let next = try await pool.run { 42 }
        XCTAssertEqual(next, 42)
    }

    func testCancellingTerrainInsideTheCellLoopStopsBeforePublishingAndReleasesTheWorker() async throws {
        let pool = WorkPool(name: "Terrain cancellation", count: 1)
        let material = BlockState(name: "minecraft:stone", properties: [:])
        let materials = MaterialLibrary(textures: [], layers: [:])
        let page = SectionPage(y: 0, palette: [.air, material], indices: (0..<4096).map { UInt16($0 & 1) })
        let column = ChunkColumn(address: .init(x: 0, z: 0), dataVersion: 3955, sections: [0: page], sourceBytes: 0, fingerprint: 0)
        let started = expectation(description: "Terrain reached the cell loop")
        let stopped = expectation(description: "Terrain worker released")
        let gate = DispatchSemaphore(value: 0)
        let calls = Mutex(0)
        let completed = Mutex(false)
        defer { gate.signal() }
        let task = Task {
            try await pool.runCancellable { check in
                defer { stopped.fulfill() }
                let result = try TerrainMesher.build(
                    column, neighbors: [:], materials: materials,
                    check: {
                        if calls.withLock({
                            $0 += 1
                            return $0 == 14
                        }) {
                            started.fulfill()
                            gate.wait()
                        }
                        try check()
                    })
                completed.withLock { $0 = true }
                return result
            }
        }
        await fulfillment(of: [started], timeout: 3)
        task.cancel()
        gate.signal()
        do {
            _ = try await task.value
            XCTFail("Cancelled terrain returned geometry")
        } catch is CancellationError {}
        let next = try await pool.run { 42 }
        await fulfillment(of: [stopped], timeout: 3)
        XCTAssertEqual(next, 42)
        XCTAssertFalse(completed.withLock { $0 })
    }
}
