import Document
import Formats
import Foundation
import Synchronization
import Voxel
import WorldModel
import XCTest

final class ExternalEntityPlacementLimitsTests: XCTestCase {
    func testOutsideDestinationStillRequiresAnAvailableMatchingEntityColumn() async throws {
        for mismatch in [false, true] {
            let reads = Mutex(Set<ColumnAddress>())
            let context = ExternalPlacementContext()
            let document = WorldDocument(world: context.url, context: context) { address in
                reads.withLock { _ = $0.insert(address) }
                if address.x == 0 { return DocumentSource.vacant(address, version: 3955) }
                guard mismatch else { return nil }
                let column = ChunkColumn(
                    address: address, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entityVersion: .known(3700))
                return DocumentSource(column: column, digest: Data([1]))
            }
            let before = await document.snapshot()
            let plan = PlacementPlan(clipboard: value(points: [SIMD3(-0.25, 1, 0.5)]), origin: .zero)
            do {
                _ = try await document.prepareEdit(plan.edits(), label: "Paste")
                XCTFail("Unavailable or incompatible outside destination was accepted")
            } catch {
                XCTAssertTrue(error.localizedDescription.contains(mismatch ? "DataVersion" : "unavailable"), error.localizedDescription)
            }
            XCTAssertTrue(reads.withLock { $0.contains(.init(x: -1, z: 0)) })
            let after = await document.snapshot()
            XCTAssertEqual(after.stateDigest, before.stateDigest)
            let history = await document.history()
            XCTAssertTrue(history.entries.isEmpty)
        }
    }

    func testOutsideHeightAndCoordinatesAreRejectedBeforeColumnReads() async throws {
        for (point, blocks) in [(SIMD3<Double>(0.5, 400, 0.5), true), (SIMD3(0.5, 400, 0.5), false), (SIMD3(30_000_001, 1, 0.5), false)] {
            let reads = Mutex(0)
            let context = ExternalPlacementContext()
            let document = WorldDocument(world: context.url, context: context) { address in
                reads.withLock { $0 += 1 }
                return DocumentSource.vacant(address, version: 3955)
            }
            let plan = PlacementPlan(clipboard: value(points: [point]), origin: .zero, blocks: blocks)
            do {
                _ = try await document.prepareEdit(plan.edits(), label: "Paste")
                XCTFail("Invalid outside entity destination was accepted")
            } catch {}
            XCTAssertEqual(reads.withLock { $0 }, 0)
            let history = await document.history()
            XCTAssertTrue(history.entries.isEmpty)
        }
    }

    func testActualEntityColumnsCountAgainstTheCommandBudgetBeforeReads() async throws {
        let reads = Mutex(0)
        let context = ExternalPlacementContext()
        let document = WorldDocument(world: context.url, context: context) { address in
            reads.withLock { $0 += 1 }
            return DocumentSource.vacant(address, version: 3955)
        }
        let roots = (1...EditLimits.commandColumns).map { SIMD3(Double($0 * 16), 1, 0.5) }
        let plan = PlacementPlan(clipboard: value(points: roots), origin: .zero)
        do {
            _ = try await document.prepareEdit(plan.edits(), label: "Paste")
            XCTFail("Outside roots exceeded the actual column budget")
        } catch { XCTAssertTrue(error.localizedDescription.contains("chunk columns"), error.localizedDescription) }
        XCTAssertEqual(reads.withLock { $0 }, 0)
        let history = await document.history()
        XCTAssertTrue(history.entries.isEmpty)
    }

    func testOutsideRootCannotEscapeAFixedStructureWithoutAnExpansionRequest() async throws {
        let reads = Mutex(0)
        let context = ExternalPlacementContext(isWorld: false)
        let bounds = BlockSelection(.zero, .init(x: 1, y: 1, z: 1))
        let document = WorldDocument(world: context.url, bounds: bounds, context: context) { address in
            reads.withLock { $0 += 1 }
            return DocumentSource.vacant(address, version: 3955)
        }
        let plan = PlacementPlan(clipboard: value(points: [SIMD3(-0.25, 1, 0.5)]), origin: .zero)
        do {
            _ = try await document.prepareEdit(plan.edits(), label: "Paste")
            XCTFail("Outside root escaped the fixed document")
        } catch { XCTAssertTrue(error.localizedDescription.contains("beyond this structure"), error.localizedDescription) }
        XCTAssertEqual(reads.withLock { $0 }, 0)
        let extent = await document.bounds
        XCTAssertEqual(extent, bounds)
        let history = await document.history()
        XCTAssertTrue(history.entries.isEmpty)
    }

    private func value(points: [SIMD3<Double>]) -> BlockClipboard {
        BlockClipboard(
            dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.air], indices: [0], objects: [],
            entities: points.enumerated().map { index, point in
                .compound([
                    "id": .string("minecraft:cow"), "UUID": .ints([0, 0, 0, Int32(index + 1)]),
                    "Pos": .list(type: 6, [.double(point.x), .double(point.y), .double(point.z)]),
                ])
            })
    }
}

private struct ExternalPlacementContext: DocumentContext {
    let url = URL(fileURLWithPath: "/in-memory/external-placement/" + UUID().uuidString)
    var isWorld = true
    var structureVersion: Int? { isWorld ? nil : 3955 }
    func growthInfo() throws -> DocumentGrowthInfo { DocumentGrowthInfo(version: 3955, height: .overworld) }
    func editingHeight() throws -> WorldHeight? { isWorld ? .overworld : nil }
}
