import Analysis
import Batch
import Concurrency
import Diagnostics
import Formats
import Inspection
import Meshing
import Voxel
import WorldFiles
import WorldModel
import XCTest
import simd

@testable import Concurrency
@testable import Shell
@testable import WorldModel

@MainActor final class ComputationPerformanceTests: XCTestCase {
    func testExecutionBatchCompletesAllWorkAndReleasesQueue() async throws {
        let benchmark = try ScenarioBenchmark(test: self)
        let fixture = try ScenarioFixture(size: SIMD3(16, 16, 16))
        defer { fixture.remove() }
        let scheduler = WorkScheduler(mode: benchmark.mode)
        scheduler.configure(benchmark.mode, profile: DiagnosticLogging.profile)
        let pool = WorkPool(name: "Measured batch", count: 1, scheduler: scheduler)
        try await benchmark.measure(
            "scheduler-batch", fixture: fixture.data, units: 256, budget: 5000,
            operation: {
                var occupied = 0
                for _ in 0..<256 { occupied += try await pool.run { try SpatialAnalysis.report(fixture.value).occupiedCells } }
                while pool.outstanding != 0 { await Task.yield() }
                return occupied
            },
            verify: { occupied in
                XCTAssertEqual(occupied, 256 * 4096)
                XCTAssertEqual(scheduler.statistics.running, 0)
                XCTAssertEqual(scheduler.statistics.waiting, 0)
                if benchmark.mode != .off {
                    let metrics = try XCTUnwrap(scheduler.report().categories.first)
                    XCTAssertEqual(metrics.accepted, metrics.completed)
                    XCTAssertEqual(metrics.failed, 0)
                    XCTAssertEqual(metrics.cancelled, 0)
                }
            },
            counters: {
                let metrics = try XCTUnwrap(scheduler.report().categories.first)
                return ["accepted": metrics.accepted, "completed": metrics.completed, "timed": metrics.execution.count, "profiled": metrics.profileSamples]
            })
    }

    func testAnalysisAndPreviewAcrossScales() async throws {
        let benchmark = try ScenarioBenchmark(test: self)
        for height in [16, 32, 64] {
            let fixture = try ScenarioFixture(size: SIMD3(16, height, 16))
            defer { fixture.remove() }
            let pool = WorkPool(name: "Scenario analysis", count: 1)
            try await benchmark.measure(
                "analysis-preview-\(fixture.value.indices.count)", fixture: fixture.data, units: fixture.value.indices.count, budget: 1000,
                operation: {
                    try await pool.run {
                        (try SpatialAnalysis.report(fixture.value), try SelectionModel.build(fixture.value, materials: ScenarioFixture.materials))
                    }
                },
                verify: { result in
                    let (report, preview) = result
                    XCTAssertEqual(report.knownCells, fixture.value.indices.count)
                    XCTAssertEqual(report.occupiedCells, fixture.value.indices.count)
                    XCTAssertEqual(report.connectedComponents, 1)
                    XCTAssertEqual(report.largestComponent, fixture.value.indices.count)
                    XCTAssertEqual(report.exposedFaces, 2 * (16 * 16 + 16 * height + 16 * height))
                    XCTAssertTrue(report.enclosedAirVolumes.isEmpty)
                    XCTAssertGreaterThan(preview.faces, 0)
                    XCTAssertEqual(preview.opaque.count % 3, 0)
                    XCTAssertEqual(ScenarioFixture.surfaceArea(preview.opaque), Double(report.exposedFaces), accuracy: 0.001)
                    XCTAssertTrue(preview.translucent.isEmpty)
                })
        }
    }

    func testTaggedAnalysisAndEnclosedAirAcrossScales() async throws {
        let benchmark = try ScenarioBenchmark(test: self)
        let pool = WorkPool(name: "Scenario tagged analysis", count: 1)
        for modules in [32, 64, 128] {
            let fixture = AnalysisFixture(modules: modules)
            let input =
                try NBTWriter.encode(StructureFormat.root(fixture.value, spongeVersion: nil))
                + Data("mod:rock=minecraft:base_stone_overworld;mod:canopy=minecraft:leaves;mod:timber=minecraft:logs".utf8)
            try await benchmark.measure(
                "tagged-analysis-\(fixture.value.indices.count)", fixture: input, units: fixture.value.indices.count, budget: 1000,
                operation: {
                    try await pool.runCancellable { check in
                        try SelectionAnalysis.report(fixture.value, guide: fixture.guide, check: check)
                    }
                }, verify: { fixture.verify($0) })
        }
    }

    func testSelectionSummaryAcrossScales() async throws {
        let benchmark = try ScenarioBenchmark(test: self)
        let pool = WorkPool(name: "Scenario selection summary", count: 1)
        for modules in [32, 64, 128] {
            let fixture = AnalysisFixture(modules: modules)
            let full = try SelectionAnalysis.report(fixture.value, guide: fixture.guide)
            let input =
                try NBTWriter.encode(StructureFormat.root(fixture.value, spongeVersion: nil))
                + Data("mod:rock=minecraft:base_stone_overworld;mod:canopy=minecraft:leaves;mod:timber=minecraft:logs".utf8)
            try await benchmark.measure(
                "selection-summary-\(fixture.value.indices.count)", fixture: input, units: fixture.value.indices.count, budget: 1000,
                operation: {
                    try await pool.runCancellable { check in try SelectionAnalysis.summary(fixture.value, guide: fixture.guide, check: check) }
                },
                verify: { summary in
                    XCTAssertEqual(summary.structure.summary, full.structure.summary)
                    XCTAssertEqual(summary.structure.warnings, full.structure.warnings)
                    XCTAssertEqual(summary.structure.occupiedCells, full.spatial.occupiedCells)
                    XCTAssertEqual(summary.connectedComponents, full.spatial.connectedComponents)
                    XCTAssertEqual(summary.enclosedAirSpaces, full.spatial.enclosedAirVolumes.count)
                    XCTAssertEqual(summary.placement.enclosedOmittedVolumes, full.spatial.placement.enclosedOmittedVolumes)
                    XCTAssertEqual(summary.placement.omittedDoorApproaches, full.spatial.placement.omittedDoorApproaches)
                })
        }
    }

    func testFoliageAndTypedNestedInventorySearch() async throws {
        let benchmark = try ScenarioBenchmark(test: self)
        for count in [1024, 2048, 4096] {
            let grass = BlockState(name: "minecraft:short_grass", properties: [:])
            let value = BlockClipboard(
                dataVersion: 3955, size: SIMD3(16, count / 256, 16), palette: [grass], indices: [UInt32](repeating: 0, count: count), objects: [], entities: nil
            )
            let items: [NBT] = (0..<count).map { index in
                .compound(["id": .string(index % 2 == 0 ? "minecraft:diamond" : "minecraft:stone"), "count": .int(7), "Custom": .long(99)])
            }
            let inventory = NBT.compound(["mod:storage": .compound(["Items": .list(type: 10, items)]), "Custom": .short(42)])
            let fixture = try NBTWriter.encode(inventory)
            let pool = WorkPool(name: "Scenario cleanup and search", count: 1)
            try await benchmark.measure(
                "cleanup-search-\(count)", fixture: fixture, units: count, budget: 1000,
                operation: {
                    try await pool.run {
                        let cleaned = try FoliageCleanup.build(value, guide: nil)
                        var matches: [InventoryMatch] = []
                        try InventorySearch.visit(inventory, text: "diamond") { matches.append($0) }
                        return (cleaned, matches)
                    }
                },
                verify: { result in
                    let (cleaned, matches) = result
                    XCTAssertEqual(cleaned.removed, count)
                    XCTAssertEqual(cleaned.protected, 0)
                    XCTAssertTrue(cleaned.value.indices.allSatisfy { cleaned.value.palette[Int($0)].isAir })
                    XCTAssertEqual(matches.count, count / 2)
                    XCTAssertTrue(matches.allSatisfy { $0.identity == "minecraft:diamond" && $0.count == 7 })
                    for match in matches {
                        XCTAssertEqual(NBTPath(components: match.path + [.key("Custom")]).value(in: inventory), .long(99))
                        XCTAssertEqual(NBTPath(components: match.path + [.key(match.countKey)]).value(in: inventory), .int(7))
                    }
                    XCTAssertEqual(inventory["Custom"], .short(42))
                })
        }
    }

    func testBrushDragIncludesFinalPointAndHasExactMask() async throws {
        let benchmark = try ScenarioBenchmark(test: self)
        for length in [64, 128, 256] {
            try await benchmark.measure(
                "brush-\(length)", fixture: Data("box radius1 straightX y32 z0 length\(length)".utf8), units: length, budget: 1000,
                operation: {
                    var stroke = BrushStroke(radius: 1, round: false)
                    try stroke.append(BlockPosition(x: 0, y: 32, z: 0))
                    try stroke.append(BlockPosition(x: length, y: 32, z: 0))
                    return stroke
                },
                verify: { stroke in
                    XCTAssertEqual(stroke.last, BlockPosition(x: length, y: 32, z: 0))
                    XCTAssertEqual(stroke.cells.count, (length + 3) * 9)
                    for x in -1...(length + 1) {
                        for y in 31...33 {
                            for z in -1...1 {
                                XCTAssertTrue(stroke.cells.contains(BlockPosition(x: x, y: y, z: z)))
                            }
                        }
                    }
                })
        }
    }

    func testLargeBrushStrokesKeepExactMasksAndRefuseAtomically() async throws {
        let benchmark = try ScenarioBenchmark(test: self)
        let pool = WorkPool(name: "Measured large brush", count: 1)
        for (radius, length, diagonal, refused) in [(1, 256, false, false), (8, 256, false, false), (16, 256, false, false), (16, 512, true, true)] {
            let start = BlockPosition(x: -17, y: 32, z: -33)
            let end = BlockPosition(x: start.x + length, y: start.y, z: start.z + (diagonal ? length : 0))
            let name = "brush-large-r\(radius)-\(diagonal ? "diagonal" : "straight")-\(length)"
            let input = Data("box r\(radius); start=-17,32,-33; length=\(length); diagonal=\(diagonal); atomic-refusal=\(refused); v1".utf8)
            try await benchmark.measure(
                name, fixture: input, units: length, budget: 5000, viewport: "none-cpu-worker",
                resources: .init(residentBytes: 4 * 1024 * 1024, footprintBytes: 4 * 1024 * 1024),
                operation: { () async throws -> (BrushStroke, BrushStroke, Bool) in
                    try await pool.runCancellable { check in
                        var stroke = BrushStroke(radius: radius, round: false)
                        try stroke.append(start, check: check)
                        let initial = stroke
                        do {
                            try stroke.append(end, check: check)
                            return (stroke, initial, false)
                        } catch WorldError.invalid { return (stroke, initial, true) }
                    }
                },
                verify: { result in
                    XCTAssertEqual(result.2, refused)
                    if refused {
                        XCTAssertEqual(result.0.cells, result.1.cells)
                        XCTAssertEqual(result.0.last, result.1.last)
                        XCTAssertEqual(result.0.bounds, result.1.bounds)
                    } else {
                        let bounds = BlockSelection(
                            start - BlockPosition(x: radius, y: radius, z: radius), end + BlockPosition(x: radius, y: radius, z: radius))
                        XCTAssertEqual(result.0.last, end)
                        XCTAssertEqual(result.0.bounds, bounds)
                        XCTAssertEqual(result.0.cells.count, bounds.volume)
                        XCTAssertTrue(result.0.cells.allSatisfy(bounds.contains))
                    }
                })
        }
    }

    func testGroundLayersAndTerrainBrushAcrossScales() async throws {
        let benchmark = try ScenarioBenchmark(test: self)
        for width in [16, 32, 64] {
            let fixture = try ScenarioFixture(size: SIMD3(width, 16, 16))
            defer { fixture.remove() }
            let dirt = BlockState(name: "minecraft:dirt", properties: [:])
            let grass = BlockState(name: "minecraft:grass_block", properties: ["snowy": "false"])
            let size = fixture.value.size
            let ground = BlockClipboard(
                dataVersion: 3955, size: size, palette: [.air, dirt, grass],
                indices: (0..<fixture.value.indices.count).map { index in
                    let y = index / (width * 16)
                    return y < 3 ? 1 : y == 3 ? 2 : 0
                }, objects: [])
            let footprint = Set((0..<width).flatMap { x in (0..<16).map { SIMD2(x, $0) } })
            let settings = TerrainBrushSettings(operation: .raise, amount: 1, targetY: 0, levelMode: .both, fill: nil)
            let pool = WorkPool(name: "Scenario ground geometry", count: 1)
            try await benchmark.measure(
                "geometry-\(fixture.value.indices.count)",
                fixture: fixture.data + (try NBTWriter.encode(StructureFormat.root(ground, spongeVersion: nil)))
                    + Data("keepY1 removeStone layerY2Air raise1".utf8), units: fixture.value.indices.count, budget: 1000,
                operation: {
                    try await pool.run {
                        let separated = try GroundSeparation.build(fixture.value, guide: nil, keep: "stone & y=1..1", remove: "stone")
                        let layer = try GroundLayer.build(fixture.value, origin: .zero, minimum: 2, maximum: 2, filter: "stone", replacement: .air)
                        let brush = try TerrainBrush.build(ground, region: ground.selection(at: .zero), footprint: footprint, settings: settings, guide: nil)
                        return (separated, layer, brush)
                    }
                },
                verify: { result in
                    let (separated, layer, brush) = result
                    XCTAssertEqual(separated.removed, width * 16 * 15)
                    XCTAssertEqual(layer.changed, width * 16)
                    XCTAssertEqual(brush.columns, width * 16)
                    XCTAssertEqual(brush.added, width * 16)
                    XCTAssertEqual(brush.minimumDelta, 1)
                    XCTAssertEqual(brush.maximumDelta, 1)
                    let value = try XCTUnwrap(brush.value)
                    let origin = try XCTUnwrap(brush.origin)
                    for z in 0..<16 {
                        for x in 0..<width {
                            XCTAssertEqual(separated.value.state(BlockPosition(x: x, y: 1, z: z)), fixture.value.palette[0])
                            XCTAssertNil(separated.value.state(BlockPosition(x: x, y: 0, z: z)))
                            XCTAssertEqual(layer.value.state(BlockPosition(x: x, y: 2, z: z)), .air)
                            XCTAssertEqual(value.state(BlockPosition(x: x, y: 4, z: z) - origin), grass)
                            XCTAssertEqual(ground.state(BlockPosition(x: x, y: 3, z: z)), grass)
                        }
                    }
                })
        }
    }

    func testFormatsRoundTripAndBatchUseTheSamePublicOperations() async throws {
        let benchmark = try ScenarioBenchmark(test: self)
        let fixture = try ScenarioFixture(size: SIMD3(16, 16, 16))
        defer { fixture.remove() }
        for format in ["nbt", "snbt", "schem", "litematic", "mcstructure", "schematic"] {
            let output = fixture.directory.appendingPathComponent("roundtrip." + format)
            let pool = WorkPool(name: "Scenario format roundtrip", count: 1)
            try await benchmark.measure(
                "format-" + format, fixture: fixture.data, units: fixture.value.indices.count, budget: 1000,
                operation: {
                    try await pool.run {
                        try StructureFormat.write(fixture.value, to: output)
                        return try StructureFormat.read(output)
                    }
                },
                verify: { value in
                    XCTAssertEqual(value.size, fixture.value.size)
                    XCTAssertEqual(value.indices.count, fixture.value.indices.count)
                    XCTAssertTrue(value.indices.allSatisfy { value.palette[Int($0)] == fixture.value.palette[0] })
                }, cleanup: { try FileManager.default.removeItem(at: output) })
        }
        let output = fixture.directory.appendingPathComponent("batch.nbt")
        let request = try BatchRequest(["fill", "--input", fixture.file.path, "--output", output.path, "--block", "minecraft:glass"])
        try await benchmark.measure(
            "batch-fill", fixture: fixture.data, units: fixture.value.indices.count, budget: 1000,
            operation: {
                try await NativeBatch.run(request)
            },
            verify: { report in
                XCTAssertNotNil(try JSONSerialization.jsonObject(with: Data(report.utf8)) as? [String: Any])
                let value = try StructureFormat.read(output)
                XCTAssertEqual(value.indices.count, fixture.value.indices.count)
                XCTAssertTrue(value.indices.allSatisfy { value.palette[Int($0)].name == "minecraft:glass" })
            }, cleanup: { try FileManager.default.removeItem(at: output) })
    }

    func testModelExportsPreserveTheSolidBoundary() async throws {
        let benchmark = try ScenarioBenchmark(test: self)
        let fixture = try ScenarioFixture(size: SIMD3(8, 8, 8))
        defer { fixture.remove() }
        let pool = WorkPool(name: "Scenario model export", count: 1)
        for format in ["glb", "stl", "vox"] {
            let output = fixture.directory.appendingPathComponent("mesh." + format)
            try await benchmark.measure(
                "model-" + format, fixture: fixture.data, units: 512, budget: 1000,
                operation: {
                    try await pool.run {
                        try ModelExport.write(fixture.value, materials: ScenarioFixture.materials, to: output, strict: false, replacing: false)
                    }
                },
                verify: { result in
                    XCTAssertTrue(result.files.contains(output))
                    let bytes = try Data(contentsOf: output)
                    if format == "stl" {
                        let count = (0..<4).reduce(0) { $0 | Int(bytes[80 + $1]) << ($1 * 8) }
                        XCTAssertGreaterThan(count, 0)
                        XCTAssertEqual(bytes.count, 84 + count * 50)
                        let area = bytes.withUnsafeBytes { buffer in
                            (0..<count).reduce(0.0) { sum, index in
                                let points = (0..<3).map { vertex in
                                    let values = (0..<3).map { axis in
                                        Float(
                                            bitPattern: UInt32(
                                                littleEndian: buffer.loadUnaligned(
                                                    fromByteOffset: 84 + index * 50 + 12 + vertex * 12 + axis * 4, as: UInt32.self)))
                                    }
                                    return SIMD3(values[0], values[1], values[2])
                                }
                                return sum + Double(simd_length(simd_cross(points[1] - points[0], points[2] - points[0]))) / 2
                            }
                        }
                        XCTAssertEqual(area, 6 * 8 * 8, accuracy: 0.001)
                    } else if format == "glb" {
                        XCTAssertTrue(bytes.starts(with: Data("glTF".utf8)))
                        let length = (0..<4).reduce(0) { $0 | Int(bytes[12 + $1]) << ($1 * 8) }
                        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes.subdata(in: 20..<(20 + length))) as? [String: Any])
                        XCTAssertEqual((json["meshes"] as? [[String: Any]])?.count, 1)
                        XCTAssertFalse((json["accessors"] as? [[String: Any]])?.isEmpty ?? true)
                    } else {
                        XCTAssertTrue(bytes.starts(with: Data("VOX ".utf8)))
                        let marker = try XCTUnwrap(bytes.range(of: Data("XYZI".utf8)))
                        let offset = marker.lowerBound + 12
                        let count = (0..<4).reduce(0) { $0 | Int(bytes[offset + $1]) << ($1 * 8) }
                        XCTAssertEqual(count, 512)
                        let cells = (0..<count).map { index in Array(bytes[(offset + 4 + index * 4)..<(offset + 8 + index * 4)]) }
                        XCTAssertEqual(Set(cells).count, 512)
                        XCTAssertTrue(cells.allSatisfy { $0[0] < 8 && $0[1] < 8 && $0[2] < 8 && $0[3] != 0 })
                    }
                }, cleanup: { try FileManager.default.removeItem(at: output) })
        }
    }
}
