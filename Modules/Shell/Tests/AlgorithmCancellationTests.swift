import Voxel
import Meshing
import WorldModel
import Concurrency
@testable import Concurrency
@testable import WorldModel
import XCTest
import Synchronization
@testable import Shell

final class AlgorithmCancellationTests: XCTestCase {
    private enum Stop: Error { case requested }

    private func source() -> BlockClipboard {
        let size = SIMD3(32,32,32)
        return BlockClipboard(dataVersion: 3955,size: size,palette: [.air,BlockState(name: "minecraft:stone",properties: [:])],
            indices: (0..<(size.x*size.y*size.z)).map { $0%7 == 0 ? 0 : 1 },objects: [])
    }

    func testCancellationReachesInnerLoopsAndNestedAlgorithms() throws {
        let value = source(),solid = try VoxelGrid(value).solid
        let operations: [(String,(@Sendable () throws -> Void) throws -> Void)] = [
            ("components",{ _ = try ComponentFilter.components(value,check: $0) }),
            ("voxel labels",{ _ = try VoxelComponents.label(solid,size: value.size,connectivity: 26,check: $0) }),
            ("keeping",{ _ = try ComponentFilter.keeping(value,check: $0) }),
            ("spatial report",{ _ = try SpatialAnalysis.report(value,check: $0) }),
            ("morphology",{ _ = try SpatialAnalysis.morphology(value,radius: 3,dilate: true,material: value.palette[1],check: $0) }),
            ("distance",{ _ = try SpatialAnalysis.signedDistance(value,check: $0) }),
            ("placement",{ _ = try PlacementAnalysis.prepare(value,check: $0) }),
            ("cleanup",{ _ = try PlacementCleanup.cleanup(value,check: $0) }),
            ("trim",{ _ = try PlacementCleanup.trim(value,check: $0) }),
            ("aesthetics",{ _ = try AestheticAnalysis.report(value,check: $0) }),
            ("analysis",{ _ = try SelectionAnalysis.report(value,check: $0) }),
            ("envelope",{ _ = try StructureEnvelope.compute(value,check: $0) }),
            ("EDT",{ _ = try VoxelMorphology.squaredDistances(to: solid,size: value.size,check: $0) }),
            ("nearest",{ _ = try VoxelMorphology.nearestFeatures(solid,size: value.size,check: $0) }),
            ("closing",{ _ = try VoxelMorphology.closed(solid,size: value.size,radius: 2,check: $0) }),
            ("holes",{ _ = try VoxelMorphology.filledHoles([Bool](repeating: false,count: solid.count),size: value.size,check: $0) }),
            ("lights",{ _ = try LightCoverage.measure(solid,air: solid.map { !$0 },size: value.size,radius: 7,check: $0) }),
            ("compression",{ _ = try StructureCompression.ratio(value,solid: solid,check: $0) })
        ]
        for (name,operation) in operations {
            for threshold in [1,5,13] {
                let calls = Mutex(0)
                XCTAssertThrowsError(try operation {
                    let stop = calls.withLock { $0 += 1; return $0 == threshold }
                    if stop { throw Stop.requested }
                },name) { error in XCTAssertTrue(error is Stop,name) }
            }
        }
    }

    func testCancellingNumericWorkReleasesTheWorkerForTheNextRequest() async throws {
        let pool = WorkPool(name: "Numeric cancellation",count: 1),value = source()
        let started = expectation(description: "Numeric calculation entered"),stopped = expectation(description: "Worker released")
        let gate = DispatchSemaphore(value: 0),calls = Mutex(0)
        defer { gate.signal() }
        let task = Task {
            try await pool.runCancellable { check in
                defer { stopped.fulfill() }
                return try ComponentFilter.components(value,check: {
                    if calls.withLock({ $0 += 1; return $0 == 5 }) { started.fulfill(); gate.wait() }
                    try check()
                })
            }
        }
        await fulfillment(of: [started],timeout: 3)
        task.cancel(); gate.signal()
        do { _ = try await task.value; XCTFail("Cancelled calculation returned a result") }
        catch is CancellationError {}
        await fulfillment(of: [stopped],timeout: 3)
        let next = try await pool.run { 42 }
        XCTAssertEqual(next,42)
    }
}
