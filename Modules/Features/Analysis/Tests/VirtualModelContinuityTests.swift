import Analysis
import Assets
import Concurrency
import Document
import Foundation
import Meshing
import TestSupport
import WorldModel
import XCTest

@MainActor final class VirtualModelContinuityTests: XCTestCase {
    func testOneTwoAndManyCellPoseChangesKeepTheReadyBuffersAndOrbit() async throws {
        let materials = try TestResources.materials()
        for size in [SIMD3(1, 1, 1), SIMD3(2, 1, 1), SIMD3(32, 4, 32)] {
            let session = makeSession(materials)
            let value = blocks(size)
            session.showVirtual(value)
            await session.waitUntilIdle()
            let ready = try XCTUnwrap(session.model, session.failure ?? session.status)
            XCTAssertGreaterThan(ready.faces, 0)
            let revision = session.modelRevision
            session.orbit.drag(dx: 31, dy: -12)
            session.orbit.zoom(25)
            session.rotationPaused = true
            let orbit = session.orbit
            for origin in [BlockPosition.zero, .init(x: 16, y: 1, z: -16), .init(x: -17, y: -32, z: 31), .init(x: 4096, y: 20, z: 4096)] {
                session.showVirtual(value, at: origin)
                XCTAssertNotNil(session.model)
                XCTAssertEqual(session.modelRevision, revision, "A pose change cleared the ready model")
                await session.waitUntilIdle()
                XCTAssertNil(session.failure)
                XCTAssertEqual(session.requestedBounds, value.selection(at: origin))
                XCTAssertEqual(session.modelRevision, revision)
                assertSameBuffers(try XCTUnwrap(session.model), ready)
                XCTAssertEqual(session.orbit, orbit)
                XCTAssertTrue(session.rotationPaused)
            }
            let order = [1, 2, 0]
            let palette = order.map { value.palette[$0] }
            let remap = [UInt32(2), 0, 1]
            let equivalent = BlockClipboard(
                dataVersion: value.dataVersion, size: value.size, palette: palette,
                indices: value.indices.map { $0 == BlockClipboard.omitted ? $0 : remap[Int($0)] }, objects: [])
            session.showVirtual(equivalent, at: .init(x: -32, y: 0, z: -32))
            await session.waitUntilIdle()
            XCTAssertNil(session.failure)
            XCTAssertEqual(session.modelRevision, revision, "Palette numbering changed the local geometry identity")
            assertSameBuffers(try XCTUnwrap(session.model), ready)
        }
    }

    func testChangedGeometryTypedBlockDataAndMixedEntitiesReplaceTheModel() async throws {
        let session = makeSession(try TestResources.java1211Materials())
        let initial = richValue()
        session.showVirtual(initial)
        await session.waitUntilIdle()
        _ = try XCTUnwrap(session.model, session.failure ?? session.status)
        var revision = session.modelRevision
        var geometry = initial.indices
        geometry[2] = BlockClipboard.omitted
        let changed = BlockClipboard(
            dataVersion: initial.dataVersion, size: initial.size, palette: initial.palette, indices: geometry, objects: initial.objects,
            entities: initial.entities)
        for value in [
            changed, initial, richValue(field: .int(1)), richValue(field: .int(1), age: -24000), richValue(field: .int(1), age: -24000, version: 3956),
        ] {
            session.showVirtual(value, at: .init(x: 16, y: 0, z: -16))
            XCTAssertNotNil(session.model)
            await session.waitUntilIdle()
            XCTAssertNil(session.failure)
            _ = try XCTUnwrap(session.model, session.status)
            XCTAssertGreaterThan(session.modelRevision, revision)
            revision = session.modelRevision
        }
        let known = try XCTUnwrap(session.model)
        session.preparePreview(matching: richValue(field: .int(1), age: -24000, version: 3956))
        XCTAssertEqual(session.modelRevision, revision)
        assertSameBuffers(try XCTUnwrap(session.model), known)
        session.showVirtual(richValue(field: .int(1), age: -24000, version: 3956), at: .init(x: -16, y: 1, z: 16))
        await session.waitUntilIdle()
        XCTAssertEqual(session.modelRevision, revision)
        assertSameBuffers(try XCTUnwrap(session.model), known)
    }

    func testMaterialChangeCannotReuseAnOlderModel() async throws {
        let session = makeSession(try TestResources.materials())
        let value = blocks(SIMD3(2, 1, 1))
        session.showVirtual(value)
        await session.waitUntilIdle()
        let revision = session.modelRevision
        let old = try XCTUnwrap(session.model, session.failure ?? session.status)
        let red = TexturePixels(name: "red", rgba: Array(repeating: [UInt8(255), 0, 0, 255], count: 256).flatMap { $0 })
        let replacement = MaterialLibrary(textures: [red], layers: ["stone": 0, "glass": 0])
        XCTAssertNotEqual(session.materials?.fingerprint, replacement.fingerprint)
        session.materials = replacement
        await session.waitUntilIdle()
        XCTAssertNil(session.failure)
        XCTAssertGreaterThan(session.modelRevision, revision)
        XCTAssertNotEqual(try XCTUnwrap(session.model).opaque.withUnsafeBufferPointer { $0.baseAddress }, old.opaque.withUnsafeBufferPointer { $0.baseAddress })
    }

    func testCancelledOlderContentCannotReplaceTheLatestCompatibleModel() async throws {
        let pool = WorkPool(name: "Virtual model continuity", count: 1)
        let session = makeSession(try TestResources.materials(), pool: pool)
        let value = blocks(SIMD3(2, 1, 1))
        session.showVirtual(value)
        await session.waitUntilIdle()
        let ready = try XCTUnwrap(session.model, session.failure ?? session.status)
        let revision = session.modelRevision
        let began = expectation(description: "Projection worker is held")
        let gate = VirtualModelGate(began)
        defer { gate.open() }
        let held = Task { try await pool.run { gate.wait() } }
        await fulfillment(of: [began], timeout: 2)
        session.showVirtual(value, at: .init(x: 16, y: 0, z: 0))
        session.showVirtual(blocks(SIMD3(3, 1, 1)), at: .init(x: 32, y: 0, z: 0))
        let latest = BlockPosition(x: -16, y: 5, z: -16)
        session.showVirtual(value, at: latest)
        XCTAssertEqual(session.modelRevision, revision)
        assertSameBuffers(try XCTUnwrap(session.model), ready)
        gate.open()
        _ = await held.result
        await session.waitUntilIdle()
        XCTAssertNil(session.failure)
        XCTAssertEqual(session.modelRevision, revision)
        XCTAssertEqual(session.requestedBounds, value.selection(at: latest))
        assertSameBuffers(try XCTUnwrap(session.model), ready)
    }

    private func makeSession(_ materials: MaterialLibrary, pool: WorkPool? = nil) -> ProjectionSession {
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/virtual-model-continuity")) { _ in
            throw WorldError.invalid("A virtual model must not read the world")
        }
        let session = ProjectionSession(document: document, pool: pool)
        session.materials = materials
        return session
    }

    private func blocks(_ size: SIMD3<Int>) -> BlockClipboard {
        BlockClipboard(
            dataVersion: 3955, size: size,
            palette: [.init(name: "minecraft:stone", properties: [:]), .init(name: "minecraft:glass", properties: [:]), .air],
            indices: (0..<(size.x * size.y * size.z)).map { $0 > 0 && $0.isMultiple(of: 7) ? BlockClipboard.omitted : UInt32($0 % 2) }, objects: [])
    }

    private func richValue(field: NBT = .byte(1), age: Int32 = 0, version: Int = 3955) -> BlockClipboard {
        BlockClipboard(
            dataVersion: version, size: SIMD3(2, 2, 2),
            palette: [
                .init(name: "minecraft:stone", properties: [:]),
                .init(name: "minecraft:chest", properties: ["facing": "north", "type": "single", "waterlogged": "false"]),
            ],
            indices: [0, 1, 0, 0, 0, 0, 0, 0],
            objects: [
                BlockEntity(
                    position: .init(x: 1, y: 0, z: 0),
                    data: .compound(["id": .string("minecraft:chest"), "x": .int(1), "y": .int(0), "z": .int(0), "Foreign": field]))
            ],
            entities: [
                .compound([
                    "id": .string("minecraft:cow"), "UUID": .ints([1, 2, 3, 4]), "Age": .int(age),
                    "Pos": .list(type: 6, [.double(0.5), .double(1), .double(1.5)]), "Foreign": .long(9),
                ])
            ])
    }

    private func assertSameBuffers(_ actual: SelectionModel, _ expected: SelectionModel, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(
            actual.opaque.withUnsafeBufferPointer { $0.baseAddress }, expected.opaque.withUnsafeBufferPointer { $0.baseAddress }, file: file, line: line)
        XCTAssertEqual(
            actual.translucent.withUnsafeBufferPointer { $0.baseAddress }, expected.translucent.withUnsafeBufferPointer { $0.baseAddress }, file: file,
            line: line)
        XCTAssertEqual(
            actual.overlays.withUnsafeBufferPointer { $0.baseAddress }, expected.overlays.withUnsafeBufferPointer { $0.baseAddress }, file: file, line: line)
    }
}

private final class VirtualModelGate: @unchecked Sendable {
    private let condition = NSCondition()
    private var released = false
    private let began: XCTestExpectation

    init(_ began: XCTestExpectation) { self.began = began }

    func wait() {
        condition.lock()
        began.fulfill()
        while !released { condition.wait() }
        condition.unlock()
    }

    func open() {
        condition.lock()
        released = true
        condition.broadcast()
        condition.unlock()
    }
}
