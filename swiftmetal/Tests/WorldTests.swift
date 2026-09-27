import XCTest
import AppKit
@testable import Structura

final class WorldTests: XCTestCase {
    private let air = BlockState(name: "minecraft:air",properties: [:])
    private let stone = BlockState(name: "minecraft:stone",properties: [:])

    func testNegativeWorldCoordinates() {
        XCTAssertEqual(floorDiv(-1,32),-1)
        XCTAssertEqual(floorDiv(-32,32),-1)
        XCTAssertEqual(floorDiv(-33,32),-2)
        let addresses = TerrainCoordinator.addresses(around: SIMD3(-0.5,80,-0.5),radius: 16)
        XCTAssertEqual(addresses.first,ColumnAddress(x: -1,z: -1))
        XCTAssertTrue(addresses.contains(ColumnAddress(x: 0,z: 0)))
        XCTAssertEqual(addresses.count,Set(addresses).count)
    }

    func testPalettePackingAcrossWordBoundary() throws {
        var dense = [UInt64](repeating: 0,count: 320)
        dense[0] = UInt64(17)<<60; dense[1] = 1 | (UInt64(7)<<1)
        let packed = try AnvilReader.unpack(dense,bits: 5,paletteCount: 32,dense: true)
        XCTAssertEqual(packed[12],17); XCTAssertEqual(packed[13],7); XCTAssertEqual(packed[14],0)
        var padded = [UInt64](repeating: 0,count: 342); padded[1] = 17 | UInt64(7)<<5
        XCTAssertEqual(try AnvilReader.unpack(padded,bits: 5,paletteCount: 32,dense: false),packed)
        XCTAssertThrowsError(try AnvilReader.unpack([15],bits: 4,paletteCount: 2,dense: false))
        padded[1] = 31
        XCTAssertThrowsError(try AnvilReader.unpack(padded,bits: 5,paletteCount: 20,dense: false))
    }

    func testNBTTypesUnknownFieldsAndModifiedUTF8() throws {
        let data = Data([10,0,0, 1,0,1,97,255, 8,0,1,115,0,8,0xc0,0x80,0xed,0xa0,0xbd,0xed,0xb8,0x80, 0])
        var reader = NBTReader(data); let value = try reader.read()
        XCTAssertEqual(value["a"]?.number,-1)
        XCTAssertEqual(value["s"]?.text,"\0😀")
        var truncated = NBTReader(data.dropLast())
        XCTAssertThrowsError(try truncated.read())
        var duplicate = NBTReader(Data([10,0,0,1,0,1,97,1,1,0,1,97,2,0]))
        XCTAssertThrowsError(try duplicate.read())
    }

    func testNBTEmptyListRetainsElementTypeAndRejectsInvalidVersion() throws {
        var reader = NBTReader(Data([10,0,0,9,0,1,108,10,0,0,0,0,0]))
        guard case .list(type: 10, let elements) = try reader.read()["l"] else { return XCTFail("Lost empty list element type") }
        XCTAssertTrue(elements.isEmpty)
        let root = NBT.compound(["DataVersion":.double(.infinity)])
        XCTAssertThrowsError(try AnvilReader.column(root,address: ColumnAddress(x: 0,z: 0),sourceBytes: 0,fingerprint: 0))
    }

    func testMalformedSectionsNeverBecomeEmptyTerrain() throws {
        let state = NBT.compound(["Name":.string("minecraft:stone")])
        let palette = NBT.list(type: 10,[state])
        let valid = NBT.compound(["Y":.byte(0),"block_states":.compound(["palette":palette])])
        func decode(_ sections: NBT?) throws -> ChunkColumn {
            var fields: [String:NBT] = ["DataVersion":.int(3955),"xPos":.int(0),"zPos":.int(0)]
            fields["sections"] = sections
            return try AnvilReader.column(.compound(fields),address: ColumnAddress(x: 0,z: 0),sourceBytes: 0,fingerprint: 0)
        }
        let invalidSections: [NBT] = [
            .compound(["Y":.byte(0),"block_states":.int(1)]),
            .compound(["Y":.byte(0),"block_states":.compound([:])]),
            .compound(["Y":.byte(0),"block_states":.compound(["palette":.int(1)])]),
            .compound(["Y":.byte(0),"block_states":.compound(["palette":palette,"data":.ints([])])]),
            .compound(["Y":.byte(0),"block_states":.compound(["palette":.list(type: 10,[
                .compound(["Name":.string("minecraft:stone"),"Properties":.string("invalid")])
            ])])])
        ]
        XCTAssertThrowsError(try decode(nil))
        XCTAssertThrowsError(try decode(.int(0)))
        XCTAssertThrowsError(try decode(.list(type: 1,[])))
        for section in invalidSections { XCTAssertThrowsError(try decode(.list(type: 10,[section]))) }
        let lightOnly = NBT.compound(["Y":.byte(0),"SkyLight":.bytes(Data())])
        XCTAssertThrowsError(try decode(.list(type: 10,[lightOnly,valid])))
        XCTAssertTrue(try decode(.list(type: 10,[lightOnly])).sections.isEmpty)
        XCTAssertTrue(try decode(.list(type: 0,[])).sections.isEmpty)
        XCTAssertEqual(try decode(.list(type: 10,[valid])).sections[0]?.palette.first?.name,"minecraft:stone")
    }

    func testInvalidPackedLayoutThrowsWithoutArithmeticTrap() {
        for bits in [0,3,13,64] {
            XCTAssertThrowsError(try AnvilReader.unpack(nil,bits: bits,paletteCount: 1,dense: false))
        }
        for count in [0,17,4097] {
            XCTAssertThrowsError(try AnvilReader.unpack(nil,bits: 4,paletteCount: count,dense: true))
        }
    }

    func testDecompressionChecksTruncationAndLimit() throws {
        let compressed = Data([0x78,0x9c,0xcb,0x48,0xcd,0xc9,0xc9,7,0,6,0x2c,2,0x15])
        XCTAssertEqual(try Inflater.decode(compressed),Data("hello".utf8))
        XCTAssertThrowsError(try Inflater.decode(compressed.dropLast()))
        XCTAssertThrowsError(try Inflater.decode(compressed,limit: 4))
    }

    func testSharedOpaqueBoundaryHasOneSurfaceOwner() {
        let left = column(at: ColumnAddress(x: -1,z: 0),blocks: [(15,3,4)])
        let right = column(at: ColumnAddress(x: 0,z: 0),blocks: [(0,3,4)])
        let materials = MaterialLibrary(textures: [],layers: ["stone":1])
        let a = TerrainMesher.build(left,neighbors: [right.address:right],materials: materials)
        let b = TerrainMesher.build(right,neighbors: [left.address:left],materials: materials)
        XCTAssertEqual(a.opaque.count,5); XCTAssertEqual(b.opaque.count,5)
        XCTAssertFalse(a.opaque.contains { ($0.surface>>16)&7 == 1 })
        XCTAssertFalse(b.opaque.contains { ($0.surface>>16)&7 == 0 })
        XCTAssertEqual(TerrainMesher.build(left,neighbors: [:],materials: materials).opaque.count,6)
    }

    func testWaterHasNoInternalChunkWall() {
        let water = BlockState(name: "minecraft:water",properties: ["level":"0"])
        let left = column(at: ColumnAddress(x: 0,z: 0),blocks: [(15,5,4)],state: water)
        let right = column(at: ColumnAddress(x: 1,z: 0),blocks: [(0,5,4)],state: water)
        let materials = MaterialLibrary(textures: [],layers: ["water_still":1])
        let packet = TerrainMesher.build(left,neighbors: [right.address:right],materials: materials)
        XCTAssertEqual(packet.translucent.count,5)
        XCTAssertFalse(packet.translucent.contains { ($0.surface>>16)&7 == 1 })
        XCTAssertTrue(packet.translucent.allSatisfy { $0.shape == 1 })
    }

    func testReadRegionAndCoalesceConcurrentRequests() async throws {
        let world = try fixture()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let columns = try await withThrowingTaskGroup(of: ChunkColumn?.self) { group in
            for _ in 0..<12 { group.addTask { try await store.read(ColumnAddress(x: 0,z: 0)) } }
            var result: [ChunkColumn] = []
            for try await column in group { if let column { result.append(column) } }
            return result
        }
        XCTAssertEqual(columns.count,12)
        XCTAssertEqual(columns.first?.sections[0]?.palette.first?.name,"minecraft:stone")
        let stats = await store.statistics()
        XCTAssertEqual(stats.reads,1); XCTAssertEqual(stats.hits,11)
        let absent = try await store.read(ColumnAddress(x: -1,z: 0))
        XCTAssertNil(absent)
    }

    func testCompletedMeshSurvivesDelayedRetainReply() async throws {
        let world = try fixture()
        defer { try? FileManager.default.removeItem(at: world) }
        let installed = expectation(description: "First installation reached destination")
        let retaining = expectation(description: "Second retention captured its snapshot")
        let scene = DelayedTerrainDestination(installed: installed,retaining: retaining)
        let coordinator = TerrainCoordinator(world: world,materials: MaterialLibrary(textures: [],layers: ["stone":1]),renderer: scene,radius: 16) { _ in }
        defer { Task { await coordinator.stop(); await scene.releaseAll() } }
        await coordinator.update(position: SIMD3(8,80,8))
        await fulfillment(of: [installed],timeout: 5)
        let moved = Task { await coordinator.update(position: SIMD3(24,80,8)) }
        await fulfillment(of: [retaining],timeout: 5)
        await scene.firstInstall.open()
        for _ in 0..<400 {
            if await coordinator.statistics().loaded == 1 { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        let before = await coordinator.statistics()
        XCTAssertEqual(before.loaded,1)
        await scene.retainReply.open()
        await moved.value
        let after = await coordinator.statistics()
        XCTAssertEqual(after.loaded,1)
        XCTAssertTrue(after.errors.isEmpty)
    }

    @MainActor func testLosingWindowFocusReleasesFlightInput() throws {
        let delegate = ApplicationDelegate(options: try LaunchOptions([]))
        let session = delegate.session, position = session.camera.position
        session.camera.keys = [13,49]; session.camera.looking = true
        session.camera.inputAt = 1; session.lookMode = true
        delegate.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification))
        XCTAssertTrue(session.camera.keys.isEmpty)
        XCTAssertFalse(session.camera.looking)
        XCTAssertFalse(session.lookMode)
        XCTAssertNil(session.camera.inputAt)
        XCTAssertEqual(session.camera.position,position)
    }

    func testCameraRotationDoesNotMovePosition() {
        var camera = FlightCamera(); camera.position = SIMD3(-12,120,32)
        let before = camera.position
        camera.turn(dx: 900,dy: 900,time: 1)
        XCTAssertEqual(camera.position,before)
        XCTAssertEqual(camera.pitch,89)
        camera.keys = [13]; XCTAssertTrue(camera.advance(seconds: 0.02,time: 2,fast: false))
        XCTAssertNotEqual(camera.position,before)
    }

    func testDrawCullingKeepsIntersectingColumnAndRejectsBehindCamera() {
        let camera = CameraSnapshot(position: SIMD3(8,80,8),forward: SIMD3(0,0,-1),aspect: 1,inputAt: nil)
        XCTAssertTrue(camera.intersects(ColumnAddress(x: 0,z: -2),minimumY: 64,maximumY: 96))
        XCTAssertTrue(camera.intersects(ColumnAddress(x: 0,z: 0),minimumY: 64,maximumY: 96))
        XCTAssertFalse(camera.intersects(ColumnAddress(x: 0,z: 2),minimumY: 64,maximumY: 96))
        XCTAssertFalse(camera.intersects(ColumnAddress(x: 10,z: -2),minimumY: 64,maximumY: 96))
        XCTAssertTrue(camera.intersects(ColumnAddress(x: 0,z: -2),minimumY: -64,maximumY: 320))
    }

    func testPresentationMetricsAcceptReorderedCallbacks() {
        var metrics = FrameMetrics(openedAt: 1)
        for time in [1.048,1.016,1.032] { metrics.presented(at: time,terrain: true,inputAt: nil) }
        let report = metrics.report()
        XCTAssertEqual(report["first_terrain_presented_ms"] as? Double ?? 0,16,accuracy: 0.001)
        XCTAssertEqual(report["frame_interval_p99_ms"] as? Double ?? 0,16,accuracy: 0.001)
    }

    private func column(at address: ColumnAddress,blocks: [(Int,Int,Int)],state: BlockState? = nil) -> ChunkColumn {
        var indices = [UInt16](repeating: 0,count: 4096)
        for (x,y,z) in blocks { indices[x+z*16+y*256] = 1 }
        return ChunkColumn(address: address,dataVersion: 3955,sections: [0:SectionPage(y: 0,palette: [air,state ?? stone],indices: indices)],sourceBytes: 0,fingerprint: 1)
    }

    private func fixture() throws -> URL {
        let world = FileManager.default.temporaryDirectory.appendingPathComponent("structura-native-\(UUID().uuidString)")
        let regions = world.appendingPathComponent("region")
        try FileManager.default.createDirectory(at: regions,withIntermediateDirectories: true)
        func text(_ s: String) -> [UInt8] { [UInt8(s.utf8.count>>8),UInt8(s.utf8.count&255)]+s.utf8 }
        func int(_ n: UInt32) -> [UInt8] { [UInt8(n>>24),UInt8((n>>16)&255),UInt8((n>>8)&255),UInt8(n&255)] }
        var nbt: [UInt8] = [10,0,0]
        nbt += [3]+text("DataVersion")+int(3955)
        nbt += [3]+text("xPos")+int(0)+[3]+text("zPos")+int(0)
        nbt += [9]+text("sections")+[10]+int(1)+[1]+text("Y")+[0]
        nbt += [10]+text("block_states")+[9]+text("palette")+[10]+int(1)
        nbt += [8]+text("Name")+text("minecraft:stone")+[0,0,0,0]
        var region = Data(repeating: 0,count: 12288)
        region.replaceSubrange(0..<4,with: [0,0,2,1])
        let payload = int(UInt32(nbt.count+1))+[3]+nbt
        region.replaceSubrange(8192..<(8192+payload.count),with: payload)
        try region.write(to: regions.appendingPathComponent("r.0.0.mca"))
        return world
    }
}

private actor TestGate {
    private var opened = false
    private var waiters: [CheckedContinuation<Void,Never>] = []
    func wait() async {
        guard !opened else { return }
        await withCheckedContinuation { waiters.append($0) }
    }
    func open() {
        opened = true
        for waiter in waiters { waiter.resume() }
        waiters.removeAll()
    }
}

private actor DelayedTerrainDestination: TerrainDestination {
    let firstInstall = TestGate(), retainReply = TestGate()
    private let retryInstall = TestGate()
    private let installed: XCTestExpectation, retaining: XCTestExpectation
    private var revision: UInt64 = 0
    private var retained = Set<ColumnAddress>(), resident = Set<ColumnAddress>()
    private var installations = 0

    init(installed: XCTestExpectation,retaining: XCTestExpectation) {
        self.installed = installed; self.retaining = retaining
    }
    func install(_ packet: TerrainPacket) async throws -> UInt64? {
        installations += 1
        if installations == 1 { installed.fulfill(); await firstInstall.wait() }
        else { await retryInstall.wait() }
        guard retained.contains(packet.address) else { return nil }
        resident.insert(packet.address)
        return revision
    }
    func retain(_ addresses: Set<ColumnAddress>,revision: UInt64) async -> Set<ColumnAddress> {
        self.revision = revision; retained = addresses
        resident.formIntersection(addresses)
        let snapshot = resident
        if revision == 2 { retaining.fulfill(); await retainReply.wait() }
        return snapshot
    }
    func releaseAll() async {
        await firstInstall.open(); await retainReply.open(); await retryInstall.open()
    }
}
