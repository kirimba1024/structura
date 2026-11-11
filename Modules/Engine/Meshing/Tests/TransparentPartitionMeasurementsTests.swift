import Assets
import Darwin
import Foundation
import Meshing
import XCTest
import simd

final class TransparentPartitionMeasurementsTests: XCTestCase {
    func testCrossingPlanesMatchIndependentRayOrderAndInterpolatedAttributes() throws {
        let input = triangles(slabs(2))
        var checked = 0
        var wrongCenterOrder = 0
        for reversed in [false, true] {
            var tree = PartitionProbe()
            try tree.build(reversed ? Array(input.reversed()) : input)
            for parallel in [false, true] {
                for view in 0..<8 {
                    let angle = Float(view) * .pi / 4 + 0.13
                    let eye = SIMD3<Float>(sin(angle) * 4, 0.6, cos(angle) * 4)
                    let forward = simd_normalize(-eye)
                    let right = simd_normalize(simd_cross(forward, SIMD3<Float>(0, 1, 0)))
                    let up = simd_cross(right, forward)
                    let ordered = tree.ordered(eye: eye, forward: parallel ? forward : nil)
                    for y in 0..<13 {
                        for x in 0..<17 {
                            let offset = right * ((Float(x) + 0.37) / 17 * 1.4 - 0.7) + up * ((Float(y) + 0.61) / 13 * 1.2 - 0.6)
                            let origin = parallel ? eye + offset : eye
                            let direction = parallel ? forward : simd_normalize(-eye + offset)
                            let reference = hits(input, origin: origin, direction: direction).sorted { $0.distance > $1.distance }
                            let actual = hits(ordered, origin: origin, direction: direction)
                            XCTAssertEqual(actual.map(\.source), reference.map(\.source))
                            for (first, second) in zip(actual, reference) {
                                XCTAssertEqual(first.distance, second.distance, accuracy: 0.0001)
                                XCTAssertLessThan(simd_length(first.uv - second.uv), 0.0001)
                                XCTAssertLessThan(simd_length(first.color - second.color), 0.0001)
                            }
                            let centerOrdered = reference.sorted { $0.source < $1.source }
                            if centerOrdered.map(\.source) != reference.map(\.source) { wrongCenterOrder += 1 }
                            checked += 1
                        }
                    }
                }
            }
            for polygon in tree.polygons {
                let source = input.first { $0.source == polygon.source }!
                for vertex in polygon.vertices {
                    XCTAssertEqual(vertex.position.w, source.vertices[0].position.w)
                    XCTAssertEqual(vertex.texture.z, source.vertices[0].texture.z)
                    XCTAssertEqual(vertex.texture.w, source.vertices[0].texture.w)
                }
            }
        }
        XCTAssertEqual(checked, 7072)
        XCTAssertGreaterThan(wrongCenterOrder, 0)
        print("TRANSPARENT_PARTITION_RAYS=\(checked),CENTER_ORDER_ERRORS=\(wrongCenterOrder)")
    }

    func testOverlappingSlabsStopAtTheExplicitGeometryBudget() throws {
        let input = triangles(slabs(64))
        var probe = PartitionProbe()
        XCTAssertThrowsError(try probe.build(input, pieceLimit: input.count * 4)) { error in
            XCTAssertEqual(error as? PartitionProbe.Limit, .pieces)
        }
        XCTAssertLessThanOrEqual(probe.pieces, input.count * 4 + 1)
    }

    func testMeasureStaticPartitionPreparationAndCameraTraversal() throws {
        guard ProcessInfo.processInfo.environment["STRUCTURA_TRANSPARENT_PARTITION"] == "1" else {
            throw XCTSkip("Explicit static transparency partition experiment")
        }
        let cases = [("crossed", slabs(2)), ("separate_cubes", cubes()), ("overlap_64", slabs(64))]
        var results: [[String: Any]] = []
        for (name, faces) in cases {
            let input = triangles(faces)
            var cpu: [Double] = []
            var traversal: [Double] = []
            var result: [String: Any] = [:]
            for pass in 0..<4 {
                var probe = PartitionProbe()
                var status = "complete"
                let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
                do {
                    try probe.build(input, pieceLimit: input.count * 4)
                } catch let limit as PartitionProbe.Limit {
                    status = String(describing: limit)
                }
                let elapsed = Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start) / 1_000_000
                if pass > 0 { cpu.append(elapsed) }
                if status == "complete" {
                    let sortStart = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
                    var count = 0
                    for view in 0..<8 {
                        let angle = Float(view) * .pi / 4
                        count += probe.ordered(eye: .init(sin(angle) * 64, 32, cos(angle) * 64)).count
                    }
                    XCTAssertEqual(count, probe.polygons.count * 8)
                    if pass > 0 { traversal.append(Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - sortStart) / 8_000_000) }
                }
                result = [
                    "case": name, "status": status, "input_quads": faces.count, "input_triangles": input.count,
                    "input_preview_vertex_bytes": faces.count * 6 * MemoryLayout<PreviewVertex>.stride,
                    "piece_limit": input.count * 4, "created_pieces": probe.pieces,
                    "retained_pieces": probe.polygons.count, "classification_count": probe.classifications,
                    "retained_payload_bytes": probe.byteCount, "nodes": probe.nodes.count,
                ]
            }
            result["preparation_thread_cpu_ms"] = cpu
            result["camera_traversal_thread_cpu_ms"] = traversal
            results.append(result)
        }
        let bytes = try JSONSerialization.data(withJSONObject: results, options: [.sortedKeys])
        print("TRANSPARENT_PARTITION_MEASUREMENT=" + String(decoding: bytes, as: UTF8.self))
    }

    private func slabs(_ count: Int) -> [[SIMD3<Float>]] {
        (0..<count).map { index in
            let slope: Float = count == 2 ? (index == 0 ? 0.7 : -0.7) : -1 + Float(index) * 2 / Float(count - 1)
            let offset: Float = count == 2 ? 0 : sin(Float(index) * 1.73) * 0.6
            return [SIMD3(-1, -1, -slope + offset), SIMD3(1, -1, slope + offset), SIMD3(1, 1, slope + offset), SIMD3(-1, 1, -slope + offset)]
        }
    }

    private func cubes() -> [[SIMD3<Float>]] {
        (0..<512).flatMap { index in
            let origin = SIMD3<Float>(Float(index & 15), Float(index >> 7), Float(index >> 4 & 7)) * 2
            return (0..<6).map { ModelGeometry.points($0, lo: origin, hi: origin + SIMD3(repeating: 1)) }
        }
    }

    private func triangles(_ faces: [[SIMD3<Float>]]) -> [PartitionProbe.Polygon] {
        faces.enumerated().flatMap { source, points in
            let uv: [SIMD2<Float>] = [.init(0, 0), .init(1, 0), .init(1, 1), .init(0, 1)]
            let vertices = points.indices.map { index in
                PreviewVertex(
                    position: SIMD4(points[index], 18), texture: SIMD4(uv[index].x, uv[index].y, Float(source), 7),
                    color: .init(0.2 + Float(index) * 0.1, Float(source & 1), 0.8 - Float(index) * 0.1, 0.5))
            }
            return [[0, 1, 2], [0, 2, 3]].map { PartitionProbe.Polygon(source: source, vertices: $0.map { vertices[$0] }) }
        }
    }

    private struct Hit {
        let source: Int
        let distance: Float
        let uv: SIMD2<Float>
        let color: SIMD4<Float>
    }

    private func hits(_ polygons: [PartitionProbe.Polygon], origin: SIMD3<Float>, direction: SIMD3<Float>) -> [Hit] {
        var result: [Hit] = []
        for polygon in polygons {
            let a = polygon.vertices[0]
            for index in 1..<polygon.vertices.count - 1 {
                let b = polygon.vertices[index]
                let c = polygon.vertices[index + 1]
                let first = xyz(b) - xyz(a)
                let second = xyz(c) - xyz(a)
                let p = simd_cross(direction, second)
                let determinant = simd_dot(first, p)
                guard abs(determinant) > 0.000001 else { continue }
                let relative = origin - xyz(a)
                let u = simd_dot(relative, p) / determinant
                let q = simd_cross(relative, first)
                let v = simd_dot(direction, q) / determinant
                let distance = simd_dot(second, q) / determinant
                guard u >= 0, v >= 0, u + v <= 1, distance > 0 else { continue }
                if result.contains(where: { $0.source == polygon.source && abs($0.distance - distance) < 0.00001 }) { continue }
                let texture = a.texture * (1 - u - v) + b.texture * u + c.texture * v
                result.append(
                    Hit(source: polygon.source, distance: distance, uv: .init(texture.x, texture.y), color: a.color * (1 - u - v) + b.color * u + c.color * v))
                break
            }
        }
        return result
    }

    private func xyz(_ value: PreviewVertex) -> SIMD3<Float> {
        .init(value.position.x, value.position.y, value.position.z)
    }
}

private struct PartitionProbe {
    enum Limit: Error, Equatable { case pieces, work, depth }
    struct Polygon {
        let source: Int
        let vertices: [PreviewVertex]
        var center: SIMD3<Float> { vertices.reduce(.zero) { $0 + xyz($1) } / Float(vertices.count) }
        let plane: SIMD4<Float>
        init(source: Int, vertices: [PreviewVertex], plane: SIMD4<Float>? = nil) {
            self.source = source
            self.vertices = vertices
            let normal = simd_normalize(simd_cross(xyz(vertices[1]) - xyz(vertices[0]), xyz(vertices[2]) - xyz(vertices[0])))
            self.plane = plane ?? SIMD4(normal, -simd_dot(normal, xyz(vertices[0])))
        }
    }
    struct Node {
        let plane: SIMD4<Float>
        let range: Range<Int>
        var positive = -1
        var negative = -1
    }
    var nodes: [Node] = []
    var polygons: [Polygon] = []
    var pieces = 0
    var classifications = 0
    var byteCount: Int {
        nodes.capacity * MemoryLayout<Node>.stride + polygons.capacity * MemoryLayout<Polygon>.stride
            + polygons.reduce(0) { $0 + $1.vertices.capacity * MemoryLayout<PreviewVertex>.stride }
    }

    mutating func build(_ input: [Polygon], pieceLimit: Int = 4096) throws {
        struct Pending {
            let polygons: [Polygon]
            let parent: Int
            let positive: Bool
            let depth: Int
        }
        var pending = [Pending(polygons: input, parent: -1, positive: false, depth: 0)]
        pieces = input.count
        while let next = pending.popLast() {
            guard next.depth < 64 else { throw Limit.depth }
            let lower = next.polygons.reduce(SIMD3<Float>(repeating: .infinity)) { min($0, $1.center) }
            let upper = next.polygons.reduce(SIMD3<Float>(repeating: -.infinity)) { max($0, $1.center) }
            let axis = (0..<3).max { upper[$0] - lower[$0] < upper[$1] - lower[$1] }!
            let sorted = next.polygons.sorted { $0.center[axis] < $1.center[axis] }
            let plane = sorted[sorted.count / 2].plane
            let start = polygons.count
            var positive: [Polygon] = []
            var negative: [Polygon] = []
            for polygon in next.polygons {
                classifications += 1
                guard classifications <= max(1000, input.count * 64) else { throw Limit.work }
                let distances = polygon.vertices.map { simd_dot(plane, SIMD4(xyz($0), 1)) }
                let above = distances.contains { $0 > 0.00001 }
                let below = distances.contains { $0 < -0.00001 }
                if above && below {
                    pieces += 1
                    guard pieces <= pieceLimit else { throw Limit.pieces }
                    positive.append(
                        Polygon(source: polygon.source, vertices: clip(polygon.vertices, distances: distances, positive: true), plane: polygon.plane))
                    negative.append(
                        Polygon(source: polygon.source, vertices: clip(polygon.vertices, distances: distances, positive: false), plane: polygon.plane))
                } else if above {
                    positive.append(polygon)
                } else if below {
                    negative.append(polygon)
                } else {
                    polygons.append(polygon)
                }
            }
            let index = nodes.count
            nodes.append(Node(plane: plane, range: start..<polygons.count))
            if next.parent >= 0 {
                if next.positive { nodes[next.parent].positive = index } else { nodes[next.parent].negative = index }
            }
            if !positive.isEmpty { pending.append(Pending(polygons: positive, parent: index, positive: true, depth: next.depth + 1)) }
            if !negative.isEmpty { pending.append(Pending(polygons: negative, parent: index, positive: false, depth: next.depth + 1)) }
        }
    }

    func ordered(eye: SIMD3<Float>, forward: SIMD3<Float>? = nil) -> [Polygon] {
        var result: [Polygon] = []
        var pending: [(Int, Bool)] = [(0, false)]
        while let (index, emit) = pending.popLast() {
            guard index >= 0 else { continue }
            let node = nodes[index]
            if emit {
                result.append(contentsOf: polygons[node.range])
                continue
            }
            let normal = SIMD3(node.plane.x, node.plane.y, node.plane.z)
            let positive = forward.map { simd_dot(normal, $0) < 0 } ?? (simd_dot(normal, eye) + node.plane.w >= 0)
            pending.append((positive ? node.positive : node.negative, false))
            pending.append((index, true))
            pending.append((positive ? node.negative : node.positive, false))
        }
        return result
    }

    private func clip(_ input: [PreviewVertex], distances: [Float], positive: Bool) -> [PreviewVertex] {
        var result: [PreviewVertex] = []
        for index in input.indices {
            let next = (index + 1) % input.count
            let a = distances[index]
            let b = distances[next]
            if positive ? a >= 0 : a <= 0 { result.append(input[index]) }
            if a < 0 && b > 0 || a > 0 && b < 0 {
                let t = a / (a - b)
                let first = input[index]
                let second = input[next]
                let position = first.position + (second.position - first.position) * t
                let texture = first.texture + (second.texture - first.texture) * t
                result.append(
                    PreviewVertex(
                        position: .init(position.x, position.y, position.z, first.position.w),
                        texture: .init(texture.x, texture.y, first.texture.z, first.texture.w), color: first.color + (second.color - first.color) * t))
            }
        }
        return result
    }
}

private func xyz(_ value: PreviewVertex) -> SIMD3<Float> {
    .init(value.position.x, value.position.y, value.position.z)
}
