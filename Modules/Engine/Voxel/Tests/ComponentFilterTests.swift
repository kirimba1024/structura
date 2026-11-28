import Darwin
import Foundation
import Voxel
import WorldModel
import XCTest

final class ComponentFilterTests: XCTestCase {
    func testLabelsMatchThePreviousCellListFilterForBothConnectivitiesAndLimits() throws {
        let size = SIMD3(8, 3, 8)
        let value = try fixture(size: size, indices: (0..<192).map { $0 % 11 == 0 ? .max : $0 % 4 == 0 ? 0 : 1 })
        for connectivity in [6, 26] {
            for minimum in [1, 2, 4] {
                for maximum in [1, 2, Int.max] {
                    let expected = try previousKeeping(value, minimum: minimum, maximumParts: maximum, connectivity: connectivity)
                    let result = try ComponentFilter.keeping(value, minimum: minimum, maximumParts: maximum, connectivity: connectivity)
                    XCTAssertEqual(result.palette, expected.palette)
                    XCTAssertEqual(result.indices, expected.indices)
                    XCTAssertEqual(result.objects, expected.objects)
                    XCTAssertEqual(result.entities, expected.entities)
                    XCTAssertEqual(result.anchorScope, expected.anchorScope)
                }
            }
        }
    }

    func testEqualPartsKeepTheirFirstCellOrderOmittedCellsAndTypedData() throws {
        let value = try fixture(size: SIMD3(5, 1, 1), indices: [0, .max, 0, 1, 0])
        for connectivity in [6, 26] {
            let result = try ComponentFilter.keeping(value, maximumParts: 2, connectivity: connectivity)
            XCTAssertEqual(result.indices, [0, .max, 0, 1, 1])
            XCTAssertEqual(result.palette, value.palette)
            XCTAssertEqual(result.objects, [value.objects[0]])
            XCTAssertEqual(result.entities, value.entities)
            XCTAssertEqual(result.anchorScope, value.anchorScope)
            let empty = try ComponentFilter.keeping(value, minimum: 2, connectivity: connectivity)
            XCTAssertEqual(empty.indices, [1, .max, 1, 1, 1])
            XCTAssertTrue(empty.objects.isEmpty)
            XCTAssertEqual(empty.entities, value.entities)
        }
    }

    func testMeasureLargeComponentFiltering() throws {
        guard let mode = ProcessInfo.processInfo.environment["STRUCTURA_COMPONENT_FILTER_MEASUREMENT"] else {
            throw XCTSkip("Explicit large component filter CPU/RSS comparison")
        }
        #if DEBUG
            throw XCTSkip("Component filter measurements require Release")
        #else
            guard mode == "lists" || mode == "labels" else { throw WorldError.invalid("Choose lists or labels") }
            let size = SIMD3(128, 128, 128)
            let indices: [UInt32] = (0..<(size.x * size.y * size.z)).map { i in
                let x = i % size.x
                let z = i / size.x % size.z
                let y = i / (size.x * size.z)
                let solid = x < 32 || (64..<96).contains(x) || (x >= 98 && x % 2 == 0 && y % 2 == 0 && z % 2 == 0)
                return solid ? 0 : i % 97 == 0 ? .max : 1
            }
            let value = try fixture(size: size, indices: indices)
            var before = rusage()
            XCTAssertEqual(getrusage(RUSAGE_SELF, &before), 0)
            let started = ContinuousClock.now
            let result =
                try mode == "lists"
                ? previousKeeping(value, minimum: 2, maximumParts: 1, connectivity: 26)
                : ComponentFilter.keeping(value, minimum: 2, maximumParts: 1, connectivity: 26)
            let elapsed = started.duration(to: .now)
            var after = rusage()
            XCTAssertEqual(getrusage(RUSAGE_SELF, &after), 0)
            let expected: [UInt32] = indices.indices.map { indices[$0] == .max ? .max : $0 % size.x < 32 ? 0 : 1 }
            XCTAssertEqual(result.indices, expected)
            XCTAssertEqual(result.palette, value.palette)
            XCTAssertEqual(result.objects, [value.objects[0]])
            XCTAssertEqual(result.entities, value.entities)
            XCTAssertEqual(result.anchorScope, value.anchorScope)
            XCTAssertEqual(value.indices, indices)
            let report: [String: Any] = [
                "fixture": "tied-slabs-singletons-and-omitted-v1", "size": [size.x, size.y, size.z], "cells": indices.count,
                "mode": mode, "pid": ProcessInfo.processInfo.processIdentifier,
                "connectivity": 26, "minimum": 2, "maximum_parts": 1, "kept_cells": 32 * size.y * size.z,
                "milliseconds": Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15,
                "cpu_ms": cpuMilliseconds(after) - cpuMilliseconds(before),
                "peak_rss_before_bytes": before.ru_maxrss, "peak_rss_bytes": after.ru_maxrss,
            ]
            withExtendedLifetime((value, result)) {}
            print("A11_COMPONENT_SAMPLE " + String(decoding: try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys]), as: UTF8.self))
        #endif
    }

    private func fixture(size: SIMD3<Int>, indices: [UInt32]) throws -> BlockClipboard {
        let typed: NBT = .compound(["exact": .long(9_007_199_254_740_993), "empty": .list(type: 12, [])])
        let first = try XCTUnwrap(indices.firstIndex(of: 0))
        let last = try XCTUnwrap(indices.lastIndex(of: 0))
        let positions = [first, last].map { PlacementAnalysis.position($0, size: size) }
        let objects = positions.map { position in
            BlockEntity(position: position, data: .compound(["id": .string("minecraft:chest"), "Foreign": typed]))
        }
        let removed = positions[1]
        let entity: NBT = .compound([
            "id": .string("minecraft:armor_stand"),
            "Pos": .list(type: 6, [.double(Double(removed.x) + 0.5), .double(Double(removed.y)), .double(Double(removed.z) + 0.5)]), "Foreign": typed,
        ])
        let chest = BlockState(name: "minecraft:chest", properties: ["facing": "north", "type": "single", "waterlogged": "false"])
        return BlockClipboard(dataVersion: 3955, size: size, palette: [chest, .air], indices: indices, objects: objects, entities: [entity])
    }

    private func cpuMilliseconds(_ usage: rusage) -> Double {
        Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) * 1000 + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1000
    }

    private func previousKeeping(_ value: BlockClipboard, minimum: Int, maximumParts: Int, connectivity: Int) throws -> BlockClipboard {
        let groups = try previousComponents(value, connectivity: connectivity)
        let keep = Set(groups.filter { $0.count >= minimum }.prefix(maximumParts).flatMap { $0 })
        return try PlacementAnalysis.replacing(
            value,
            states: value.indices.indices.map { i in
                let state = value.indices[i] == .max ? nil : value.palette[Int(value.indices[i])]
                return state?.isAir == false && !keep.contains(i) ? .air : nil
            })
    }
    private func previousComponents(_ value: BlockClipboard, connectivity: Int = 26, check: @Sendable () throws -> Void = {}) throws -> [[Int]] {
        try check()
        guard connectivity == 6 || connectivity == 26 else { throw WorldError.invalid("Connectivity must be 6 or 26") }
        try value.validate()
        let grid = try VoxelGrid(value, check: check)
        var seen = [Bool](repeating: false, count: grid.solid.count)
        var result: [[Int]] = []
        for start in seen.indices {
            if start & 4095 == 0 { try check() }
            guard grid.solid[start] && !seen[start] else { continue }
            var queue = [start]
            var cursor = 0
            seen[start] = true
            while cursor < queue.count {
                let i = queue[cursor]
                cursor += 1
                if cursor & 4095 == 0 { try check() }
                let p = PlacementAnalysis.position(i, size: value.size)
                for dy in -1...1 {
                    for dz in -1...1 {
                        for dx in -1...1 {
                            let distance = abs(dx) + abs(dy) + abs(dz)
                            guard distance > 0, connectivity == 26 || distance == 1,
                                let n = BlockVolumeIndex.index(BlockPosition(x: p.x + dx, y: p.y + dy, z: p.z + dz), size: value.size), grid.solid[n], !seen[n]
                            else { continue }
                            seen[n] = true
                            queue.append(n)
                        }
                    }
                }
            }
            result.append(queue)
        }
        return result.sorted { $0.count == $1.count ? $0[0] < $1[0] : $0.count > $1.count }
    }

}
