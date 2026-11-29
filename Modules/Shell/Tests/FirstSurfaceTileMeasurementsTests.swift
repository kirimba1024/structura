import Assets
import Document
import Formats
import Foundation
import Maps
import MapsCore
import Meshing
import Metal
import Streaming
import TestSupport
import WorldFiles
import WorldModel
import XCTest

@MainActor final class FirstSurfaceTileMeasurementsTests: XCTestCase {
    private struct Sample: Encodable {
        let chunkX: Int
        let blockY: Int
        let cameraToUnknownMapMS: Double
        let sourceReadMS: Double
        let readToPreparedTileMS: Double
        let preparedTileToMapMS: Double
        let mapToMetalReadbackMS: Double
        let readToMetalReadbackMS: Double
        let newKnownCells: Int
        let reads: Int
        let decodes: Int
        let preparedTiles: Int
        let uploads: Int
        let uploadedBytes: Int
    }

    private struct Report: Encodable {
        let processID: Int32
        let frameSide: Int
        let outputSide: Int
        let samples: [Sample]
        let warmReturnMS: Double
        let warmReturnReads: Int
        let warmReturnDecodes: Int
    }

    func testEachNewlyReadSurfaceTileReachesTheMovedMapAndMetal() async throws {
        try ScenarioBenchmark.requireReleaseProfile()
        let output = URL(fileURLWithPath: try XCTUnwrap(ProcessInfo.processInfo.environment["STRUCTURA_PERFORMANCE_OUTPUT"]))
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let points = (0...8).map { BlockPosition(x: $0 * 64 + 8, y: 15 + ($0 % 3) * 16, z: 8) }
        try populate(world, points: Array(points.dropFirst()))
        let source = world.appendingPathComponent("region/r.0.0.mca")
        let nextRegion = world.appendingPathComponent("region/r.1.0.mca")
        let original = try [source, nextRegion].map { try Data(contentsOf: $0) }
        let store = WorldStore(world: world)
        let document = WorldDocument(world: world) { try await store.documentSource($0) }
        let materials = MaterialLibrary(
            textures: [TexturePixels(name: "stone", rgba: Array(repeating: 255, count: 1024))], layers: ["stone": 0])
        let maps = MapSession()
        var issues: [MapIssue] = []
        await maps.connect(store: store, materials: materials, height: .overworld, document: document, bounds: nil) { issues.append($0) }
        maps.radius = 0.5
        maps.shown = true
        let result: Report
        do {
            result = try await measure(points, store: store, maps: maps)
        } catch {
            await maps.retire().value
            throw error
        }
        await maps.retire().value
        XCTAssertTrue(issues.isEmpty)
        XCTAssertEqual(try [source, nextRegion].map { try Data(contentsOf: $0) }, original)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let data = try encoder.encode(result)
        try data.write(to: output.appendingPathComponent("first-surface-tile.json"), options: .atomic)
    }

    private func measure(_ points: [BlockPosition], store: WorldStore, maps: MapSession) async throws -> Report {
        let origin = try XCTUnwrap(points.first)
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MapMetalRenderer(device: device)
        let outputSide = 160
        maps.update(position: camera(origin), sideVisible: false)
        _ = try await store.read(origin.column)
        await maps.waitUntilIdle()
        let initial = try XCTUnwrap(maps.frame)
        XCTAssertEqual(exact(maps, in: initial, at: origin), origin)
        let side = initial.width
        XCTAssertEqual(side, 1024)
        var rows: [Sample] = []
        for point in points.dropFirst() {
            rows.append(try await measure(point, store: store, maps: maps, renderer: renderer, outputSide: outputSide))
        }
        let beforeReturn = await store.statistics()
        let previous = try XCTUnwrap(maps.frame).revision
        let start = now
        maps.update(position: camera(origin), sideVisible: false)
        let returned = try await waitForTile(origin, in: maps, newerThan: previous)
        let duration = milliseconds(start, now)
        let afterReturn = await store.statistics()
        XCTAssertEqual(returned.geometry?.bounds, initial.geometry?.bounds)
        XCTAssertEqual(afterReturn.reads, beforeReturn.reads)
        XCTAssertEqual(afterReturn.decodes, beforeReturn.decodes)
        return Report(
            processID: ProcessInfo.processInfo.processIdentifier, frameSide: side, outputSide: outputSide, samples: rows,
            warmReturnMS: duration, warmReturnReads: afterReturn.reads - beforeReturn.reads, warmReturnDecodes: afterReturn.decodes - beforeReturn.decodes)
    }

    private func measure(_ point: BlockPosition, store: WorldStore, maps: MapSession, renderer: MapMetalRenderer, outputSide: Int) async throws -> Sample {
        let startedMove = now
        maps.update(position: camera(point), sideVisible: false)
        await maps.waitUntilIdle()
        let moved = now
        let pending = try XCTUnwrap(maps.frame)
        let area = maps.region(.top)
        XCTAssertEqual(area.center.x, camera(point).x, accuracy: 1e-9)
        XCTAssertTrue(pending.geometry?.bounds.contains(point) == true)
        XCTAssertNil(exact(maps, in: pending, at: point))
        let unknown = try renderer.snapshot(frame: pending, region: area, width: outputSide, height: outputSide)
        let before = await store.statistics()
        let originalHistory = try await history(maps)
        let uploads = renderer.uploads
        let bytes = renderer.uploadedBytes

        let start = now
        let column = try await store.read(point.column)
        let read = now
        XCTAssertEqual(column?.sections[point.section]?.state(8, 15, 8).name, "minecraft:stone")
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        var prepared = try await history(maps)
        while prepared.source.prepared == originalHistory.source.prepared {
            guard ContinuousClock.now < deadline else { throw WorldError.invalid("The Surface tile was never prepared") }
            try await Task.sleep(for: .milliseconds(1))
            prepared = try await history(maps)
        }
        let tile = now
        let ready = try await waitForTile(point, in: maps, newerThan: pending.revision)
        let published = now
        let rendered = try renderer.snapshot(frame: ready, region: area, width: outputSide, height: outputSide)
        let completed = now

        let after = await store.statistics()
        let newKnown = ready.coveredCellCount - pending.coveredCellCount
        let newTiles = prepared.source.prepared - originalHistory.source.prepared
        XCTAssertEqual(newKnown, 256)
        XCTAssertEqual(newTiles, 1)
        XCTAssertEqual(ready.geometry, pending.geometry)
        XCTAssertEqual(after.reads - before.reads, 1)
        XCTAssertEqual(after.decodes - before.decodes, 1)
        XCTAssertGreaterThan(renderer.uploads - uploads, 0)
        XCTAssertGreaterThan(renderer.uploadedBytes - bytes, 0)
        XCTAssertLessThan(milliseconds(tile, published), 100)
        let pixel = (outputSide / 2 + outputSide / 2 * outputSide) * 4
        XCTAssertNotEqual(rendered.pixels[pixel..<(pixel + 4)], unknown.pixels[pixel..<(pixel + 4)])
        return Sample(
            chunkX: point.column.x, blockY: point.y, cameraToUnknownMapMS: milliseconds(startedMove, moved), sourceReadMS: milliseconds(start, read),
            readToPreparedTileMS: milliseconds(read, tile), preparedTileToMapMS: milliseconds(tile, published),
            mapToMetalReadbackMS: milliseconds(published, completed), readToMetalReadbackMS: milliseconds(start, completed), newKnownCells: newKnown,
            reads: after.reads - before.reads, decodes: after.decodes - before.decodes, preparedTiles: newTiles,
            uploads: renderer.uploads - uploads, uploadedBytes: renderer.uploadedBytes - bytes)
    }

    private func waitForTile(_ point: BlockPosition, in maps: MapSession, newerThan revision: UInt64) async throws -> MapFrame {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while ContinuousClock.now < deadline {
            if let frame = maps.frame, frame.isComplete, frame.revision > revision, exact(maps, in: frame, at: point) == point { return frame }
            try await Task.sleep(for: .milliseconds(1))
        }
        throw WorldError.invalid("The requested Surface tile did not reach the displayed map")
    }

    private func exact(_ maps: MapSession, in frame: MapFrame, at point: BlockPosition) -> BlockPosition? {
        guard frame.geometry?.bounds.contains(point) == true else { return nil }
        let position = frame.coordinates(point)
        return maps.exactPosition(in: frame, x: position.x, z: position.y)
    }

    private func history(_ maps: MapSession) async throws -> MapHistoryMetrics {
        let diagnostics = try JSONDecoder().decode(MapDiagnostics.self, from: await maps.diagnostics())
        return try XCTUnwrap(diagnostics.history)
    }

    private func populate(_ world: URL, points: [BlockPosition]) throws {
        let state = BlockState(name: "minecraft:stone", properties: [:])
        let columns = try points.map { point in
            let page: NBT = .compound([
                "Y": .byte(Int8(point.section)), "block_states": .compound(["palette": .list(type: 10, [state.nbt])]),
                "biomes": .compound(["palette": .list(type: 8, [.string("minecraft:plains")])]),
            ])
            let address = point.column
            let root: NBT = .compound([
                "DataVersion": .int(3955), "xPos": .int(Int32(address.x)), "zPos": .int(Int32(address.z)), "Status": .string("minecraft:full"),
                "sections": .list(type: 10, [page]),
            ])
            return (address, try NBTWriter.encode(root))
        }
        try AnvilWriter.write(Dictionary(uniqueKeysWithValues: columns), to: world.appendingPathComponent("region"))
    }

    private func camera(_ point: BlockPosition) -> SIMD3<Double> { SIMD3(Double(point.x) + 0.5, 92, Double(point.z) + 0.5) }
    private var now: Double { ProcessInfo.processInfo.systemUptime }
    private func milliseconds(_ start: Double, _ end: Double) -> Double { (end - start) * 1000 }
}
