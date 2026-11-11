import Assets
import Document
import MapsCore
import Meshing
import Streaming
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

final class MapContinuityTests: XCTestCase {
    func testDetailedMapPublishesCachedColumnsBeforeReadingTheRest() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let frames = MapFrames()
        _ = try await store.read(ColumnAddress(x: 0, z: 0))
        let map = WorldMap(store: store, materials: MaterialLibrary(textures: [], layers: [:])) { frames.values.append($0) }
        await map.update(center: ColumnAddress(x: 0, z: 0), radius: 1, slice: nil, view: DocumentView(), revision: 1, detailed: true)
        await map.waitUntilIdle()
        let received = await frames.values
        let first = try XCTUnwrap(received.first)
        let last = try XCTUnwrap(received.last)
        XCTAssertFalse(first.isComplete)
        XCTAssertGreaterThan(first.loaded, 0)
        XCTAssertLessThan(first.loaded, first.total)
        XCTAssertTrue(first.known?.contains(255) == true)
        XCTAssertTrue(first.pixels.contains { $0 != 0 })
        XCTAssertTrue(last.isComplete)
        XCTAssertEqual(last.loaded, last.total)
        XCTAssertEqual(first.pixels, last.pixels)
        await map.finish()
    }

    func testMovingMinimapKeepsTheEntireCachedOverlapInItsFirstFrame() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let first = expectation(description: "Initial map")
        let second = expectation(description: "Moved map")
        let frames = MapFrames()
        let materials = MaterialLibrary(textures: [], layers: [:])
        let map = WorldMap(store: WorldStore(world: world), materials: materials) { frame in
            frames.values.append(frame)
            if frame.loaded == frame.total {
                if frame.revision == 1 { first.fulfill() }
                if frame.revision == 2 { second.fulfill() }
            }
        }
        await map.update(center: ColumnAddress(x: 0, z: 0), radius: 1, slice: nil, view: DocumentView(), revision: 1)
        await fulfillment(of: [first], timeout: 5)
        await map.update(center: ColumnAddress(x: 1, z: 0), radius: 1, slice: nil, view: DocumentView(), revision: 2)
        await fulfillment(of: [second], timeout: 5)
        let received = await frames.values
        let before = try XCTUnwrap(received.last { $0.revision == 1 })
        let after = try XCTUnwrap(received.first { $0.revision == 2 })
        XCTAssertGreaterThan(after.loaded, 0)
        for z in 0..<16 {
            for x in 0..<16 {
                func pixel(_ frame: MapFrame) -> Data {
                    let offset = ((z - frame.origin.z * 16) * frame.width + x - frame.origin.x * 16) * 4
                    return frame.pixels.subdata(in: offset..<offset + 4)
                }
                XCTAssertEqual(pixel(before), pixel(after))
            }
        }
        await map.finish()
    }

    func testMapRequestsPublishOnlyTheChosenDirectionAndSlice() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let complete = expectation(description: "Six map directions")
        complete.expectedFulfillmentCount = 6
        let frames = MapFrames()
        let map = WorldMap(store: WorldStore(world: world), materials: MaterialLibrary(textures: [], layers: [:])) {
            frame in
            frames.values.append(frame)
            if frame.isComplete { complete.fulfill() }
        }
        let bounds = BlockSelection(BlockPosition(x: 0, y: 0, z: 0), BlockPosition(x: 15, y: 15, z: 15))
        for (index, direction) in OrthographicProjection.allCases.enumerated() {
            await map.update(
                center: ColumnAddress(x: 0, z: 0), radius: 1, slice: 7, view: DocumentView(),
                revision: UInt64(index + 1), projection: direction, mode: .slice, verticalCenter: 8,
                documentBounds: bounds)
            await map.waitUntilIdle()
        }
        await fulfillment(of: [complete], timeout: 10)
        let received = await frames.values.filter(\.isComplete)
        XCTAssertEqual(received.compactMap { $0.geometry?.projection }, OrthographicProjection.allCases)
        XCTAssertEqual(received.map(\.revision), [1, 2, 3, 4, 5, 6])
        XCTAssertTrue(received.allSatisfy { $0.geometry?.plane == 7 && $0.geometry?.depth == 16 })
        XCTAssertTrue(
            received.allSatisfy { $0.pixels.count == $0.imageWidth * $0.imageHeight * 4 && $0.loaded == $0.total })
        await map.finish()
    }

    func testReopeningEachDirectionReusesItsReadyFrameWithoutWorldReads() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let frames = MapFrames()
        let store = WorldStore(world: world, byteLimit: 0)
        let map = WorldMap(store: store, materials: MaterialLibrary(textures: [], layers: [:])) { frame in
            frames.values.append(frame)
        }
        for (index, direction) in OrthographicProjection.allCases.enumerated() {
            await map.update(
                center: ColumnAddress(x: 0, z: 0), radius: 0, slice: nil, view: DocumentView(),
                revision: UInt64(index + 1), projection: direction, detailed: true)
            await map.waitUntilIdle()
        }
        let before = await store.statistics()
        for (index, direction) in OrthographicProjection.allCases.enumerated() {
            await map.update(
                center: ColumnAddress(x: 0, z: 0), radius: 0, slice: nil, view: DocumentView(),
                revision: UInt64(index + 7), projection: direction, detailed: true)
            await map.waitUntilIdle()
        }
        let after = await store.statistics()
        XCTAssertGreaterThan(before.reads, 0)
        XCTAssertEqual(before.reads, after.reads)
        XCTAssertEqual(before.decodes, after.decodes)
        let received = await frames.values.filter(\.isComplete)
        XCTAssertEqual(received.count, 12)
        for (first, repeated) in zip(received.prefix(6), received.suffix(6)) {
            XCTAssertEqual(first.geometry, repeated.geometry)
            XCTAssertEqual(first.pixels, repeated.pixels)
            XCTAssertEqual(repeated.revision, first.revision + 6)
        }
        await map.finish()
    }
}

@MainActor private final class MapFrames {
    var values: [MapFrame] = []
}
