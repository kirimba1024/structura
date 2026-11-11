import AppKit
import Assets
import Combine
import Diagnostics
import Formats
import MapsCore
import Meshing
import Observation
import Rendering
import Streaming
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

final class WorldTests: XCTestCase {
    private let air = BlockState(name: "minecraft:air", properties: [:])
    private let stone = BlockState(name: "minecraft:stone", properties: [:])

    func testNegativeWorldCoordinates() {
        XCTAssertEqual(floorDiv(-1, 32), -1)
        XCTAssertEqual(floorDiv(-32, 32), -1)
        XCTAssertEqual(floorDiv(-33, 32), -2)
        let addresses = TerrainCoordinator.addresses(around: SIMD3(-0.5, 80, -0.5), radius: 16)
        XCTAssertEqual(addresses.first, ColumnAddress(x: -1, z: -1))
        XCTAssertTrue(addresses.contains(ColumnAddress(x: 0, z: 0)))
        XCTAssertEqual(addresses.count, Set(addresses).count)
    }

    func testPalettePackingAcrossWordBoundary() throws {
        var dense = [UInt64](repeating: 0, count: 320)
        dense[0] = UInt64(17) << 60
        dense[1] = 1 | (UInt64(7) << 1)
        let packed = try AnvilReader.unpack(dense, bits: 5, paletteCount: 32, dense: true)
        XCTAssertEqual(packed[12], 17)
        XCTAssertEqual(packed[13], 7)
        XCTAssertEqual(packed[14], 0)
        var padded = [UInt64](repeating: 0, count: 342)
        padded[1] = 17 | UInt64(7) << 5
        XCTAssertEqual(try AnvilReader.unpack(padded, bits: 5, paletteCount: 32, dense: false), packed)
        XCTAssertThrowsError(try AnvilReader.unpack([15], bits: 4, paletteCount: 2, dense: false))
        padded[1] = 31
        XCTAssertThrowsError(try AnvilReader.unpack(padded, bits: 5, paletteCount: 20, dense: false))
    }

    func testNBTTypesUnknownFieldsAndModifiedUTF8() throws {
        let data = Data([10, 0, 0, 1, 0, 1, 97, 255, 8, 0, 1, 115, 0, 8, 0xc0, 0x80, 0xed, 0xa0, 0xbd, 0xed, 0xb8, 0x80, 0])
        var reader = NBTReader(data)
        let value = try reader.read()
        XCTAssertEqual(value["a"]?.number, -1)
        XCTAssertEqual(value["s"]?.text, "\0😀")
        var truncated = NBTReader(data.dropLast())
        XCTAssertThrowsError(try truncated.read())
        var duplicate = NBTReader(Data([10, 0, 0, 1, 0, 1, 97, 1, 1, 0, 1, 97, 2, 0]))
        XCTAssertThrowsError(try duplicate.read())
    }

    func testNBTEmptyListRetainsElementTypeAndRejectsInvalidVersion() throws {
        var reader = NBTReader(Data([10, 0, 0, 9, 0, 1, 108, 10, 0, 0, 0, 0, 0]))
        guard case .list(type: 10, let elements) = try reader.read()["l"] else { return XCTFail("Lost empty list element type") }
        XCTAssertTrue(elements.isEmpty)
        let root = NBT.compound(["DataVersion": .double(.infinity)])
        XCTAssertThrowsError(try AnvilReader.column(root, address: ColumnAddress(x: 0, z: 0), sourceBytes: 0, fingerprint: 0))
    }

    func testMalformedSectionsNeverBecomeEmptyTerrain() throws {
        let state = NBT.compound(["Name": .string("minecraft:stone")])
        let palette = NBT.list(type: 10, [state])
        let valid = NBT.compound(["Y": .byte(0), "block_states": .compound(["palette": palette])])
        func decode(_ sections: NBT?) throws -> ChunkColumn {
            var fields: [String: NBT] = ["DataVersion": .int(3955), "xPos": .int(0), "zPos": .int(0)]
            fields["sections"] = sections
            return try AnvilReader.column(.compound(fields), address: ColumnAddress(x: 0, z: 0), sourceBytes: 0, fingerprint: 0)
        }
        let invalidSections: [NBT] = [
            .compound(["Y": .byte(0), "block_states": .int(1)]),
            .compound(["Y": .byte(0), "block_states": .compound([:])]),
            .compound(["Y": .byte(0), "block_states": .compound(["palette": .int(1)])]),
            .compound(["Y": .byte(0), "block_states": .compound(["palette": palette, "data": .ints([])])]),
            .compound([
                "Y": .byte(0),
                "block_states": .compound([
                    "palette": .list(
                        type: 10,
                        [
                            .compound(["Name": .string("minecraft:stone"), "Properties": .string("invalid")])
                        ])
                ]),
            ]),
        ]
        XCTAssertThrowsError(try decode(nil))
        XCTAssertThrowsError(try decode(.int(0)))
        XCTAssertThrowsError(try decode(.list(type: 1, [])))
        for section in invalidSections { XCTAssertThrowsError(try decode(.list(type: 10, [section]))) }
        let lightOnly = NBT.compound(["Y": .byte(0), "SkyLight": .bytes(Data())])
        XCTAssertThrowsError(try decode(.list(type: 10, [lightOnly, valid])))
        XCTAssertTrue(try decode(.list(type: 10, [lightOnly])).sections.isEmpty)
        XCTAssertTrue(try decode(.list(type: 0, [])).sections.isEmpty)
        XCTAssertEqual(try decode(.list(type: 10, [valid])).sections[0]?.palette.first?.name, "minecraft:stone")
    }

    func testInvalidPackedLayoutThrowsWithoutArithmeticTrap() {
        for bits in [0, 3, 13, 64] {
            XCTAssertThrowsError(try AnvilReader.unpack(nil, bits: bits, paletteCount: 1, dense: false))
        }
        for count in [0, 17, 4097] {
            XCTAssertThrowsError(try AnvilReader.unpack(nil, bits: 4, paletteCount: count, dense: true))
        }
    }

    func testDecompressionChecksTruncationAndLimit() throws {
        let compressed = Data([0x78, 0x9c, 0xcb, 0x48, 0xcd, 0xc9, 0xc9, 7, 0, 6, 0x2c, 2, 0x15])
        XCTAssertEqual(try Inflater.decode(compressed), Data("hello".utf8))
        XCTAssertThrowsError(try Inflater.decode(compressed.dropLast()))
        XCTAssertThrowsError(try Inflater.decode(compressed, limit: 4))
    }

    func testSharedOpaqueBoundaryHasOneSurfaceOwner() {
        let left = column(at: ColumnAddress(x: -1, z: 0), blocks: [(15, 3, 4)])
        let right = column(at: ColumnAddress(x: 0, z: 0), blocks: [(0, 3, 4)])
        let materials = MaterialLibrary(textures: [], layers: ["stone": 1])
        let a = TerrainMesher.build(left, neighbors: [right.address: right], materials: materials)
        let b = TerrainMesher.build(right, neighbors: [left.address: left], materials: materials)
        XCTAssertEqual(a.opaque.count, 5)
        XCTAssertEqual(b.opaque.count, 5)
        XCTAssertFalse(a.opaque.contains { ($0.surface >> 16) & 7 == 1 })
        XCTAssertFalse(b.opaque.contains { ($0.surface >> 16) & 7 == 0 })
        XCTAssertEqual(TerrainMesher.build(left, neighbors: [:], materials: materials).opaque.count, 6)
    }

    func testSnowBlockUsesSnowTextureOnEveryFace() {
        let materials = MaterialLibrary(textures: [], layers: ["snow": 7])
        let material = materials.material(BlockState(name: "minecraft:snow_block", properties: [:]))
        XCTAssertEqual(material.faces, [7, 7, 7, 7, 7, 7])
        XCTAssertTrue(material.isOpaque)
        XCTAssertEqual(material.tint, 0xffff_ffff)
    }

    func testWaterHasNoInternalChunkWall() {
        let water = BlockState(name: "minecraft:water", properties: ["level": "0"])
        let left = column(at: ColumnAddress(x: 0, z: 0), blocks: [(15, 5, 4)], state: water)
        let right = column(at: ColumnAddress(x: 1, z: 0), blocks: [(0, 5, 4)], state: water)
        let materials = MaterialLibrary(textures: [], layers: ["water_still": 1])
        let packet = TerrainMesher.build(left, neighbors: [right.address: right], materials: materials)
        XCTAssertEqual(packet.translucent.count, 5)
        XCTAssertFalse(packet.translucent.contains { ($0.surface >> 16) & 7 == 1 })
        XCTAssertTrue(
            packet.translucent.allSatisfy { quad in
                (0..<4).allSatisfy { corner in
                    let height = FluidSurface.height(quad.shape, x: Float(corner & 1), z: Float(corner >> 1))
                    return height > 0 && height < 1
                }
            })
    }

    @MainActor func testLosingWindowFocusReleasesFlightInput() async throws {
        let fixture = try FocusReleaseFixture()
        let released = expectation(description: "Input released after focus notification")
        fixture.observe(released)
        fixture.release()
        await fulfillment(of: [released], timeout: 1)
        fixture.verify()
    }

    func testCameraRotationDoesNotMovePosition() {
        var camera = FlightCamera()
        camera.position = SIMD3(-12, 120, 32)
        let before = camera.position
        camera.turn(dx: 900, dy: 900, time: 1)
        XCTAssertEqual(camera.position, before)
        XCTAssertEqual(camera.pitch, 89)
        camera.keys = [13]
        XCTAssertTrue(camera.advance(seconds: 0.02, time: 2, fast: false))
        XCTAssertNotEqual(camera.position, before)
    }

    func testDrawCullingKeepsIntersectingColumnAndRejectsBehindCamera() {
        let camera = CameraSnapshot(position: SIMD3(8, 80, 8), forward: SIMD3(0, 0, -1), aspect: 1, inputAt: nil)
        XCTAssertTrue(camera.intersects(ColumnAddress(x: 0, z: -2), minimumY: 64, maximumY: 96))
        XCTAssertTrue(camera.intersects(ColumnAddress(x: 0, z: 0), minimumY: 64, maximumY: 96))
        XCTAssertFalse(camera.intersects(ColumnAddress(x: 0, z: 2), minimumY: 64, maximumY: 96))
        XCTAssertFalse(camera.intersects(ColumnAddress(x: 10, z: -2), minimumY: 64, maximumY: 96))
        XCTAssertTrue(camera.intersects(ColumnAddress(x: 0, z: -2), minimumY: -64, maximumY: 320))
    }

    func testPresentationMetricsAcceptReorderedCallbacks() {
        var metrics = FrameMetrics(openedAt: 1)
        for time in [1.048, 1.016, 1.032] { metrics.presented(at: time, terrain: true, inputAt: nil) }
        let report = metrics.report()
        XCTAssertEqual(report["first_terrain_presented_ms"] as? Double ?? 0, 16, accuracy: 0.001)
        XCTAssertEqual(report["frame_interval_p95_ms"] as? Double ?? 0, 16, accuracy: 0.001)
        XCTAssertTrue(report["frame_interval_p99_ms"] is NSNull)
    }

    private func column(at address: ColumnAddress, blocks: [(Int, Int, Int)], state: BlockState? = nil) -> ChunkColumn {
        var indices = [UInt16](repeating: 0, count: 4096)
        for (x, y, z) in blocks { indices[x + z * 16 + y * 256] = 1 }
        return ChunkColumn(
            address: address, dataVersion: 3955, sections: [0: SectionPage(y: 0, palette: [air, state ?? stone], indices: indices)], sourceBytes: 0,
            fingerprint: 1)
    }

}

@MainActor private final class FocusReleaseFixture {
    let delegate: ApplicationDelegate
    let position: SIMD3<Double>

    init() throws {
        delegate = ApplicationDelegate(session: DocumentSession(options: try LaunchOptions([])))
        position = delegate.session.camera.position
        delegate.session.camera.keys = [ViewportKey.w, ViewportKey.space]
        delegate.session.input.active = true
        delegate.session.camera.inputAt = 1
    }

    func observe(_ expectation: XCTestExpectation) {
        withObservationTracking {
            _ = delegate.session.input.active
        } onChange: {
            expectation.fulfill()
        }
    }

    func release() { delegate.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification)) }

    func verify() {
        let session = delegate.session
        XCTAssertTrue(session.camera.keys.isEmpty)
        XCTAssertTrue(session.input.prefersLook)
        XCTAssertFalse(session.lookMode)
        XCTAssertNil(session.camera.inputAt)
        XCTAssertEqual(session.camera.position, position)
    }
}
