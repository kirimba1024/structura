import WorldModel
import XCTest
import simd

@testable import Meshing

final class SelectionFramingTests: XCTestCase {
    func testVisibilityMatchesIndependentSlabsForShortCrossingsFacesEdgesAndNegativeCoordinates() throws {
        for offset in [SIMD3<Int>.zero, SIMD3(-32, 0, -32)] {
            for origin in [SIMD3<Double>(0.51, 0.5, 0.5), SIMD3(0.5, 0.5, 0.5), SIMD3(1, 0.5, 1)] {
                let position = origin + SIMD3<Double>(offset)
                let target = BlockPosition(x: 10 + offset.x, y: 0, z: 10 + offset.z)
                let bounds = BlockSelection(target, target)
                let obstacle = BlockPosition(x: 1 + offset.x, y: 0, z: offset.z)
                let candidate = SelectionFraming.Candidate(position: position, forward: simd_normalize(target.vector + 0.5 - position))
                let columns = framingColumns(candidate, bounds: bounds, block: obstacle, state: .init(name: "minecraft:stone", properties: [:]))
                let result = try XCTUnwrap(SelectionFraming.best([candidate], bounds: bounds, columns: columns))
                let center = target.vector + 0.5
                let probes =
                    [center]
                    + (0..<8).map { index in center + SIMD3<Double>(index & 1 == 0 ? -0.42 : 0.42, index & 2 == 0 ? -0.42 : 0.42, index & 4 == 0 ? -0.42 : 0.42)
                    }
                let expected = probes.filter { !crosses(position, to: $0, cell: obstacle) }.count
                XCTAssertEqual(result.visibleProbes, expected, "\(position)")
                if origin.x == 0.51 { XCTAssertEqual(expected, 2) }
            }
        }
    }

    func testVisibilityTreatsPureFluidsAsClearButKeepsPlantsAndWaterloggedBlocks() throws {
        let target = BlockPosition(x: 2, y: 0, z: 2)
        let obstacle = BlockPosition(x: 2, y: 2, z: 2)
        let bounds = BlockSelection(target, target)
        let candidate = SelectionFraming.Candidate(position: SIMD3(2.5, 6, 2.5), forward: SIMD3(0, -1, 0))
        let states: [(BlockState, Int)] = [
            (.init(name: "minecraft:water", properties: [:]), 9),
            (.init(name: "minecraft:lava", properties: [:]), 9),
            (.init(name: "minecraft:bubble_column", properties: ["drag": "false"]), 9),
            (.init(name: "minecraft:bubble_column", properties: ["drag": "true"]), 9),
            (.init(name: "minecraft:kelp", properties: [:]), 0),
            (.init(name: "minecraft:seagrass", properties: [:]), 0),
            (.init(name: "minecraft:oak_slab", properties: ["waterlogged": "true"]), 0),
        ]
        for (state, expected) in states {
            let columns = framingColumns(candidate, bounds: bounds, block: obstacle, state: state)
            XCTAssertEqual(try SelectionFraming.best([candidate], bounds: bounds, columns: columns)?.visibleProbes, expected, state.identifier)
            XCTAssertEqual(try SelectionFraming.best([candidate], bounds: bounds, columns: columns, visibility: { $0 != obstacle })?.visibleProbes, 9)
        }
        XCTAssertEqual(try SelectionFraming.best([candidate], bounds: bounds, columns: [:])?.visibleProbes, 0)
        XCTAssertThrowsError(try SelectionFraming.best([candidate], bounds: bounds, columns: [:], check: { throw CancellationError() })) {
            XCTAssertTrue($0 is CancellationError)
        }
    }

    private func framingColumns(
        _ candidate: SelectionFraming.Candidate, bounds: BlockSelection, block: BlockPosition, state: BlockState
    ) -> [ColumnAddress: ChunkColumn] {
        var columns: [ColumnAddress: ChunkColumn] = [:]
        for address in SelectionFraming.columns(for: [candidate], bounds: bounds).union([block.column]) {
            var sections: [Int: SectionPage] = [:]
            if address == block.column {
                var indices = [UInt16](repeating: 0, count: 4096)
                indices[block.index] = 1
                sections[block.section] = SectionPage(y: block.section, palette: [.air, state], indices: indices)
            }
            columns[address] = ChunkColumn(address: address, dataVersion: 3955, sections: sections, sourceBytes: 0, fingerprint: 0)
        }
        return columns
    }

    private func crosses(_ origin: SIMD3<Double>, to target: SIMD3<Double>, cell: BlockPosition) -> Bool {
        let direction = target - origin
        var near = 0.0
        var far = 1.0
        for axis in 0..<3 {
            let lower = cell.vector[axis]
            if direction[axis] == 0 {
                if origin[axis] < lower || origin[axis] >= lower + 1 { return false }
            } else {
                let first = (lower - origin[axis]) / direction[axis]
                let second = (lower + 1 - origin[axis]) / direction[axis]
                near = max(near, min(first, second))
                far = min(far, max(first, second))
            }
        }
        return far > near
    }

    func testStandaloneFitUsesTheAvailableViewportForWideAndTallBounds() throws {
        let horizontal = -0.92...0.92
        let bounds = [
            BlockSelection(.zero, .init(x: 300, y: 4, z: 7)),
            BlockSelection(.init(x: -20, y: 3, z: 7), .init(x: -14, y: 122, z: 13)),
            BlockSelection(.zero, .init(x: 13, y: 4, z: 27)),
        ]
        let directions = [SIMD3<Double>(0, -1, 0.000001), simd_normalize(SIMD3<Double>(1, -0.7, 1))]
        for (width, height) in [(1040.0, 480.0), (1440, 900)] {
            let vertical = (-1 + 96 / height)...(1 - 160 / height)
            for bounds in bounds {
                for direction in directions {
                    let fit = try XCTUnwrap(
                        SelectionFraming.fit(
                            for: bounds, forward: direction, aspect: width / height, tangent: Double(CameraSnapshot.tangent),
                            horizontal: horizontal, vertical: vertical))
                    let camera = CameraSnapshot(position: fit.position, forward: SIMD3(fit.forward), aspect: Float(width / height), inputAt: nil)
                    let corners = try projectedCorners(bounds, camera: camera)
                    for point in corners {
                        XCTAssertGreaterThanOrEqual(Double(point.x), horizontal.lowerBound - 0.00001)
                        XCTAssertLessThanOrEqual(Double(point.x), horizontal.upperBound + 0.00001)
                        XCTAssertGreaterThanOrEqual(Double(point.y), vertical.lowerBound - 0.00001)
                        XCTAssertLessThanOrEqual(Double(point.y), vertical.upperBound + 0.00001)
                    }
                    let nearestEdge = corners.map { point in
                        min(
                            abs(Double(point.x) - horizontal.lowerBound), abs(Double(point.x) - horizontal.upperBound),
                            abs(Double(point.y) - vertical.lowerBound), abs(Double(point.y) - vertical.upperBound))
                    }.min()
                    XCTAssertLessThan(try XCTUnwrap(nearestEdge), 0.0001)
                }
            }
        }
    }

    func testLongTopViewFillsTheWidthInsteadOfFittingABoundingSphere() throws {
        let bounds = BlockSelection(.zero, .init(x: 300, y: 4, z: 7))
        let fit = try XCTUnwrap(
            SelectionFraming.fit(
                for: bounds, forward: .init(0, -1, 0.000001), aspect: 1040.0 / 480, tangent: Double(CameraSnapshot.tangent),
                horizontal: -0.92...0.92, vertical: -0.8...0.66))
        let camera = CameraSnapshot(position: fit.position, forward: SIMD3(fit.forward), aspect: 1040.0 / 480, inputAt: nil)
        let points = try projectedCorners(bounds, camera: camera)
        let width = try XCTUnwrap(points.map(\.x).max()) - XCTUnwrap(points.map(\.x).min())
        XCTAssertGreaterThan(width, 1.75)
    }

    func testAsymmetricOverlaysCenterAndFitAllCornersWithoutChangingProjection() throws {
        let tangent = tan(35 * Double.pi / 180)
        let rightPanel = 320.0
        let bounds = BlockSelection(.zero, .init(x: 63, y: 0, z: 0))
        let center = (bounds.lower.vector + bounds.upper.vector + 1) / 2
        for (width, height) in [(1040.0, 480.0), (1040, 650), (1040, 900), (1440, 900)] {
            let candidates = SelectionFraming.candidates(
                for: bounds, forward: .init(0, 0, 1), visibleAspect: (width - rightPanel) / height, tangent: tangent,
                viewportAspect: width / height, horizontalOffset: -rightPanel / width)
            for candidate in candidates {
                let side = simd_normalize(simd_cross(candidate.forward, SIMD3<Double>(0, 1, 0)))
                let up = simd_cross(side, candidate.forward)
                func project(_ point: SIMD3<Double>) -> SIMD2<Double> {
                    let delta = point - candidate.position
                    let depth = simd_dot(delta, candidate.forward)
                    return .init(
                        (simd_dot(delta, side) / (depth * tangent * width / height) + 1) * width / 2,
                        (1 - simd_dot(delta, up) / (depth * tangent)) * height / 2)
                }
                XCTAssertEqual(project(center).x, (width - rightPanel) / 2, accuracy: 0.001)
                for mask in 0..<8 {
                    let p = bounds.lower.vector + SIMD3<Double>(mask & 1 == 0 ? 0 : 64, mask & 2 == 0 ? 0 : 1, mask & 4 == 0 ? 0 : 1)
                    let point = project(p)
                    XCTAssertGreaterThanOrEqual(point.x, 0)
                    XCTAssertLessThanOrEqual(point.x, width - rightPanel)
                    XCTAssertGreaterThanOrEqual(point.y, 0)
                    XCTAssertLessThanOrEqual(point.y, height)
                }
            }
        }
    }

    func testLargeSelectionsKeepUsefulCameraCandidatesWithinTheReadBudget() {
        let bounds = BlockSelection(.zero, .init(x: 511, y: 255, z: 511))
        let candidates = SelectionFraming.candidates(for: bounds, forward: SIMD3(0, 0, 1), visibleAspect: 0.4, tangent: 0.7)
        XCTAssertGreaterThan(SelectionFraming.columns(for: candidates, bounds: bounds).count, 1024)
        let search = SelectionFraming.search(candidates, bounds: bounds)
        XCTAssertGreaterThan(search.candidates.count, 1)
        XCTAssertLessThanOrEqual(search.columns.count, 1024)
        XCTAssertEqual(search.candidates.first?.position, candidates.first?.position)
        XCTAssertTrue(SelectionFraming.columns(for: search.candidates, bounds: bounds).isSubset(of: search.columns))
    }

    func testProbesChooseAClearViewInsteadOfLookingThroughTheWall() throws {
        let point = BlockPosition(x: 8, y: 8, z: 8)
        let bounds = BlockSelection(point, point)
        var indices = [UInt16](repeating: 0, count: 4096)
        for y in 0..<16 { for x in 0..<16 { indices[x + 6 * 16 + y * 256] = 1 } }
        indices[point.index] = 1
        let address = ColumnAddress(x: 0, z: 0)
        let column = ChunkColumn(
            address: address, dataVersion: 3955,
            sections: [0: SectionPage(y: 0, palette: [.air, BlockState(name: "minecraft:stone", properties: [:])], indices: indices)], sourceBytes: 0,
            fingerprint: 0)
        let candidates = SelectionFraming.candidates(for: bounds, forward: SIMD3(0, 0, 1), visibleAspect: 1, tangent: tan(35 * Double.pi / 180))
        let result = try XCTUnwrap(SelectionFraming.best(candidates, bounds: bounds, columns: [address: column]))
        XCTAssertTrue(result.cameraClear)
        XCTAssertEqual(result.visibleProbes, 9)
        XCTAssertGreaterThan(result.camera.position.z, 6.5)
        XCTAssertNotEqual(result.camera.position, candidates.first?.position)
    }

    func testCameraDistanceAccountsForTheUncoveredViewportAndCoordinatesStayFinite() {
        let bounds = BlockSelection(.zero, .init(x: 15, y: 7, z: 15))
        let center = (bounds.lower.vector + bounds.upper.vector + 1) / 2
        let wide = SelectionFraming.candidates(for: bounds, forward: simd_normalize(SIMD3(1.0, -1, 1)), visibleAspect: 1.8, tangent: 0.7)
        let narrow = SelectionFraming.candidates(for: bounds, forward: simd_normalize(SIMD3(1.0, -1, 1)), visibleAspect: 0.4, tangent: 0.7)
        XCTAssertEqual(wide.count, 33)
        XCTAssertEqual(narrow.count, 33)
        XCTAssertGreaterThan(simd_length(narrow[0].position - center), simd_length(wide[0].position - center))
        XCTAssertTrue(narrow.allSatisfy { CoordinateLimits.contains($0.position) })
        XCTAssertLessThanOrEqual(SelectionFraming.columns(for: narrow, bounds: bounds).count, 1024)
    }

    private func projectedCorners(_ bounds: BlockSelection, camera: CameraSnapshot) throws -> [SIMD2<Float>] {
        try (0..<8).map { mask in
            try XCTUnwrap(
                camera.project(
                    SIMD3(
                        mask & 1 == 0 ? Double(bounds.lower.x) : Double(bounds.upper.x + 1),
                        mask & 2 == 0 ? Double(bounds.lower.y) : Double(bounds.upper.y + 1),
                        mask & 4 == 0 ? Double(bounds.lower.z) : Double(bounds.upper.z + 1))))
        }
    }
}
