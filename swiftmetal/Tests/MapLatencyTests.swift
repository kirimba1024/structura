import XCTest
@testable import Structura

@MainActor private final class MapLatencyFrames {
    var frame: MapFrame?
}

final class MapLatencyTests: XCTestCase {
    func testWarmCavesAndRepeatedModeSwitchUseDecodedColumnsAndReadyFrames() async throws {
        let path = ProcessInfo.processInfo.environment["STRUCTURA_MAP_LATENCY_WORLD"]
        let world = try path.map { URL(fileURLWithPath: $0) } ?? makeTestWorld()
        defer { if path == nil { try? FileManager.default.removeItem(at: world) } }
        let materials = try path == nil ? MaterialLibrary(textures: [],layers: [:]) : MaterialLibrary.load(from: LaunchOptions([]).assetURL())
        let position = path == nil ? SIMD3<Double>(8,18,8) : SIMD3<Double>(-371,128,-371)
        let center = ColumnAddress(x: Int(floor(position.x/16)),z: Int(floor(position.z/16)))
        let store = WorldStore(world: world),frames = MapLatencyFrames()
        let map = WorldMap(store: store,materials: materials) { frames.frame = $0 }
        let bounds = BlockSelection(BlockPosition(x: Int(position.x)-136,y: -64,z: Int(position.z)-136),BlockPosition(x: Int(position.x)+135,y: 319,z: Int(position.z)+135))
        for point in bounds.columns { _ = try await store.read(point) }
        let before = await store.statistics(),started = Date()
        await map.update(center: center,radius: 8,slice: Int(position.y),view: DocumentView(),revision: 1,mode: .cave,position: position,detailed: true)
        await map.waitUntilIdle()
        let first = Date().timeIntervalSince(started),received = await frames.frame
        let caveFrame = try XCTUnwrap(received)
        XCTAssertEqual(caveFrame.geometry?.mode,.cave)
        let repeatStart = Date()
        await map.update(center: center,radius: 8,slice: Int(position.y),view: DocumentView(),revision: 2,mode: .cave,position: position,detailed: true)
        await map.waitUntilIdle()
        let repeated = Date().timeIntervalSince(repeatStart),after = await store.statistics()
        XCTAssertEqual(after.reads,before.reads)
        let repeatFrame = await frames.frame
        XCTAssertEqual(caveFrame.pixels,repeatFrame?.pixels)
        if path != nil {
            try "Warm caves \(first) s, reuse \(repeated) s, new reads \(after.reads-before.reads)".write(toFile: "/tmp/structura-caves-latency.txt",atomically: true,encoding: .utf8)
        }
        await map.finish()
    }

    func testMiniAndMovingSliceReuseAlreadyDecodedTerrain() async throws {
        let path = ProcessInfo.processInfo.environment["STRUCTURA_MAP_LATENCY_WORLD"]
        let world = try path.map { URL(fileURLWithPath: $0) } ?? makeTestWorld()
        defer { if path == nil { try? FileManager.default.removeItem(at: world) } }
        let materials: MaterialLibrary
        if path == nil { materials = MaterialLibrary(textures: [TexturePixels(name: "stone",rgba: Array(repeating: [UInt8(128),128,128,255],count: 256).flatMap { $0 })],layers: ["stone":0]) }
        else { materials = try MaterialLibrary.load(from: LaunchOptions([]).assetURL()) }
        let position = path == nil ? SIMD3<Double>(8,8,8) : SIMD3<Double>(-371,207,-371)
        let center = ColumnAddress(x: Int(floor(position.x/16)),z: Int(floor(position.z/16)))
        let store = WorldStore(world: world)
        let points = (-6...6).flatMap { z in (-6...6).map { center.offset($0,z) } }
        for point in points { _ = try await store.read(point) }
        let frames = MapLatencyFrames()
        let map = WorldMap(store: store,materials: materials) { frames.frame = $0 }
        let before = await store.statistics()
        var times: [Double] = []
        let start = Date()
        await map.update(center: center,radius: 6,slice: nil,view: DocumentView(),revision: 1)
        await map.waitUntilIdle()
        let top = Date().timeIntervalSince(start)*1000
        for step in 0..<12 {
            let start = Date(),position = position+SIMD3(0,0,Double(step))
            await map.update(center: center,radius: 5.5,slice: Int(position.z),view: DocumentView(),revision: UInt64(step+2),projection: .north,mode: .slice,verticalCenter: Int(position.y),position: position)
            await map.waitUntilIdle()
            times.append(Date().timeIntervalSince(start)*1000)
            let frame = await frames.frame
            XCTAssertEqual(frame?.geometry?.plane,Int(position.z))
        }
        let newReads = await additionalReads(store,since: before.reads)
        XCTAssertEqual(newReads,0)
        let sorted = times.sorted()
        let report = "MAP_LATENCY warm decoded terrain: top \(top) ms, moving slice median \(sorted[6]) ms, max \(sorted.last!) ms, new reads \(newReads)"
        print(report)
        if path != nil { try report.write(toFile: "/tmp/structura-map-latency.txt",atomically: true,encoding: .utf8) }
        await map.finish()
    }

    private func additionalReads(_ store: WorldStore,since reads: Int) async -> Int {
        let current = await store.statistics()
        return current.reads-reads
    }
}
