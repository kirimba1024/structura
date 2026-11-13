import Diagnostics
import Document
import Editing
import Formats
import Foundation
import Meshing
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest
import simd

@testable import Shell

enum FullRouteAction: String, CaseIterable, Codable, Sendable {
    case flight, map, paint, duplicate, move, rotatePig, undoRedo, saveReopen
    var fraction: Double { [0, 0.20, 0.34, 0.44, 0.56, 0.70, 0.79, 0.90][Self.allCases.firstIndex(of: self)!] }
}

struct FullRouteActionRecord: Codable, Sendable {
    let action: FullRouteAction
    let requestedAt: Double
    let returnedAt: Double
    let beforeRevision: UInt64
    let revision: UInt64
    let historyCursor: Int
    let historyEntries: Int
    let dirty: Bool
    let cpuMilliseconds: Double
    let residentBefore: UInt64?
    let residentAfter: UInt64?
    let footprintBefore: UInt64?
    let footprintAfter: UInt64?
}

@MainActor final class FullRouteActionDriver {
    let graphics: FullRouteMeasurementDriver
    private(set) var records: [FullRouteActionRecord] = []
    private(set) var saveMemory: ProcessMemoryObservation?
    private(set) var region: BlockSelection?
    private var pigID: EntityIdentity?
    private var pigPosition = SIMD3<Double>.zero
    private var center = SIMD3<Double>.zero
    private var transferRegions: [BlockSelection] = []
    private var expectations: [FullRouteTransferExpectation] = []
    private let verifyDuringActions: Bool
    private var session: DocumentSession { graphics.session }
    private var editing: EditingSession { graphics.editing }

    init(graphics: FullRouteMeasurementDriver, verifyDuringActions: Bool = true) {
        self.graphics = graphics
        self.verifyDuringActions = verifyDuringActions
    }

    func prepare() async throws {
        let point = BlockPosition(x: Int(floor(session.camera.position.x)), y: 0, z: Int(floor(session.camera.position.z)))
        let loaded = try await editing.document.column(point.column)
        let column = try XCTUnwrap(loaded, "The route center is not generated")
        var surface: Int?
        for section in column.sections.values.sorted(by: { $0.y > $1.y }) {
            for y in stride(from: 15, through: 0, by: -1) where !section.state(point.x & 15, y, point.z & 15).isAir {
                surface = section.y * 16 + y
                break
            }
            if surface != nil { break }
        }
        let top = try XCTUnwrap(surface, "The route center has no terrain surface")
        let lower = BlockPosition(x: point.x - 21, y: min(session.heightRange.upperBound - 21, max(session.heightRange.lowerBound, top - 11)), z: point.z - 14)
        let area = BlockSelection(lower, lower + SIMD3(42, 21, 27))
        _ = try await editing.document.readSelection(area)
        for offset in [SIMD3(76, 0, 0), SIMD3(0, 0, 76)] {
            _ = try await editing.document.readSelection(BlockSelection(area.lower + offset, area.upper + offset))
        }
        region = area
        transferRegions = [area]
        center = SIMD3(Double(point.x) + 0.5, Double(top) + 2, Double(point.z) + 0.5)
        pigPosition = center + SIMD3(4, 0, 4)
        let node = try EntityCreation(identifier: "minecraft:pig", nbt: "{StructuraR512:1b,RouteTyped:9007199254740993L}")
            .build(at: SIMD3(0.5, 0, 0.5), dataVersion: column.dataVersion)
        let value = BlockClipboard(
            dataVersion: column.dataVersion, size: SIMD3(repeating: 1), palette: [.air], indices: [BlockClipboard.omitted],
            objects: [], entities: [node])
        let target = BlockPosition(x: Int(floor(pigPosition.x)), y: Int(floor(pigPosition.y)), z: Int(floor(pigPosition.z)))
        let placement = RegionEdit(selection: BlockSelection(target, target), pasting: value, blocks: false)
        let before = await editing.document.status()
        editing.perform(label: "R512 setup Pig") { document, id in try await document.edit([placement], label: "R512 setup Pig", id: id) }
        await editing.waitForAction()
        let after = await editing.document.status()
        guard after.revision == before.revision + 1 else { throw WorldError.invalid("The route Pig was not accepted: " + editing.statusModel.message) }
        let entities = try await editing.document.column(target.column)?.entities ?? []
        let pigs = entities.filter { $0.id == "minecraft:pig" && $0.data["StructuraR512"] == .byte(1) }
        guard pigs.count == 1, let pig = pigs.first, let identity = EntityIdentity(pig.data) else {
            throw WorldError.invalid("The route Pig identity is ambiguous")
        }
        pigID = identity
        pigPosition = pig.position
        focus(center)
    }

    func perform(_ action: FullRouteAction) async throws {
        let memoryBefore = await Task.detached(priority: .utility) { ProcessMemory.read() }.value
        let requested = ProcessInfo.processInfo.systemUptime
        let cpuBefore = ScenarioBenchmark.cpuTime()
        let before = await editing.document.status()
        switch action {
        case .flight:
            session.startLooking()
            session.camera.pitch = 0
            session.camera.keys = [ViewportKey.w]
        case .map:
            session.startSelecting()
            session.openMap(.top)
            session.maps.chooseMode(.surface)
            session.maps.radius = 31.5
            session.updateMap(force: true)
            await session.maps.waitUntilIdle()
            for i in 0..<8 {
                session.maps.pan(CGSize(width: i.isMultiple(of: 2) ? 32 : -16, height: 12), size: graphics.size)
                session.maps.zoom(i.isMultiple(of: 2) ? 1.2 : 1 / 1.2)
                session.updateMap(force: true)
                await session.maps.waitUntilIdle()
                try await Task.sleep(for: .milliseconds(80))
            }
            guard session.maps.frame != nil else { throw WorldError.invalid("The route map did not publish an image") }
            session.showScene()
            focus(center)
        case .paint:
            session.choosePointerTool(.paint)
            editing.chooseMaterial("minecraft:gold_block")
            editing.brushModel.brushRadius = 1
            editing.brushModel.placeBlocks = true
            editing.brushModel.applyImmediately = true
            func ray(_ x: Double) -> BlockRay {
                BlockRay(origin: SIMD3(center.x + x, Double(session.heightRange.upperBound) + 2, center.z), direction: SIMD3(0, -1, 0))
            }
            editing.beginStroke(ray(-4))
            await editing.waitForStroke()
            for step in 1...8 {
                editing.sampleStroke(ray(Double(step) - 4))
                await editing.waitForStroke()
                try await Task.sleep(for: .milliseconds(16))
            }
            editing.releaseStroke()
            await editing.waitForStroke()
            await editing.waitForAction()
        case .duplicate: try await transfer(.duplicate, offset: SIMD3(76, 0, 0))
        case .move:
            try await transfer(.move, offset: SIMD3(0, 0, 76))
            pigPosition += SIMD3(0, 0, 76)
        case .rotatePig:
            session.choosePointerTool(.select)
            let target = BlockPosition(x: Int(floor(pigPosition.x)), y: Int(floor(pigPosition.y)), z: Int(floor(pigPosition.z)))
            let entities = try await editing.document.column(target.column)?.entities ?? []
            let pig = try XCTUnwrap(entities.first { EntityIdentity($0.data) == pigID }, "The moved route Pig is unavailable")
            focus(pig.position + SIMD3(0, 1, 0))
            editing.select(pig)
            session.entityTransform.activate(.rotate, in: session, entity: pig)
            var pose = EntityPose(pig)
            pose.yaw = 137
            pose.pitch = -19
            session.entityTransform.update(pose, in: session)
            await editing.previewWork.wait()
            editing.apply()
            await editing.waitForAction()
            if verifyDuringActions {
                let changed = try await editing.document.column(target.column)?.entities.first { EntityIdentity($0.data) == pigID }
                XCTAssertEqual(changed?.data["RouteTyped"], .long(9_007_199_254_740_993))
                XCTAssertEqual(changed.map(EntityPose.init)?.yaw, 137)
            }
            session.entityTransform.reset()
        case .undoRedo:
            let expected = verifyDuringActions ? await editing.document.snapshot().stateDigest : nil
            editing.undo()
            await editing.waitForAction()
            editing.redo()
            await editing.waitForAction()
            if let expected {
                let actual = await editing.document.snapshot()
                XCTAssertEqual(actual.stateDigest, expected)
            }
        case .saveReopen: try await saveAndReopen()
        }
        let status = await editing.document.status()
        let history = await editing.document.history()
        let returned = ProcessInfo.processInfo.systemUptime
        let cpuMilliseconds = ScenarioBenchmark.cpuTime() - cpuBefore
        let memoryAfter = await Task.detached(priority: .utility) { ProcessMemory.read() }.value
        if [.paint, .duplicate, .move, .rotatePig].contains(action), status.revision != before.revision + 1 {
            throw WorldError.invalid("The route action was not accepted: " + action.rawValue + " · " + editing.statusModel.message)
        }
        records.append(
            FullRouteActionRecord(
                action: action, requestedAt: requested, returnedAt: returned,
                beforeRevision: before.revision, revision: status.revision, historyCursor: history.cursor, historyEntries: history.entries.count,
                dirty: status.isDirty, cpuMilliseconds: cpuMilliseconds, residentBefore: memoryBefore?.residentBytes,
                residentAfter: memoryAfter?.residentBytes, footprintBefore: memoryBefore?.footprintBytes, footprintAfter: memoryAfter?.footprintBytes))
    }

    func advanceFlight(delta: Double, time: Double) {
        session.queueCameraTurn(dx: delta * 12 / 0.16, dy: 0, time: time)
    }

    private func transfer(_ intent: CopyIntent, offset: SIMD3<Int>) async throws {
        let area = try XCTUnwrap(region)
        session.choosePointerTool(.select)
        editing.select(area)
        editing.copy(intent)
        await editing.waitForAction()
        if intent == .duplicate { editing.setPlacementCoordinate(.x, to: Double(area.lower.x)) }
        await editing.previewWork.wait()
        guard editing.preview?.placement?.clipboard.size == SIMD3(43, 22, 28) else { throw WorldError.invalid("The route transfer has no 43×22×28 preview") }
        let target = BlockSelection(area.lower + offset, area.upper + offset)
        let expected = FullRouteTransferExpectation(region: target, value: try XCTUnwrap(editing.preview?.placement?.clipboard))
        for step in 0...12 {
            let remaining = 12 - step
            let shift = SIMD3<Int>(offset.x == 0 ? 0 : remaining, 0, offset.z == 0 ? 0 : remaining)
            let target = area.lower + offset
            let point = BlockPosition(x: target.x - shift.x, y: target.y - shift.y, z: target.z - shift.z)
            guard editing.movePreview(to: point) else { throw WorldError.invalid("The route follow-cursor destination was rejected") }
            try await Task.sleep(for: .milliseconds(16))
        }
        await editing.previewWork.wait()
        editing.apply()
        await editing.waitForAction()
        if verifyDuringActions {
            let captured = try await editing.document.readSelection(target)
            assertBlocks(captured, expected: expected.value)
            if intent == .move {
                let cleared = try await editing.document.readSelection(area)
                XCTAssertTrue(cleared.indices.allSatisfy { cleared.palette[Int($0)].isAir })
            }
        }
        expectations.append(expected)
        transferRegions.append(target)
        focus((target.lower.vector + target.upper.vector) / 2)
    }

    private func saveAndReopen() async throws {
        let world = graphics.world
        var expected: [BlockClipboard] = []
        if verifyDuringActions { for area in transferRegions { expected.append(try await editing.document.readSelection(area)) } }
        let (result, observation) = await ProcessMemory.observing(every: .milliseconds(20)) { @MainActor in try await self.editing.saveAccepted() }
        saveMemory = observation
        try result.get()
        let status = await editing.document.status()
        guard !status.isDirty else { throw WorldError.invalid("The route save left unrecorded changes") }
        guard verifyDuringActions else { return }
        let backing = DocumentPersistence.world(world)
        let reopened = WorldDocument(world: world, persistence: backing) { try backing.source($0) }
        for (area, value) in zip(transferRegions, expected) {
            let actual = try await reopened.readSelection(area)
            assertBlocks(actual, expected: value)
            XCTAssertEqual(
                Dictionary(uniqueKeysWithValues: actual.objects.map { ($0.position, $0.data) }),
                Dictionary(uniqueKeysWithValues: value.objects.map { ($0.position, $0.data) }))
            XCTAssertEqual(Set(actual.entities ?? []), Set(value.entities ?? []))
        }
    }

    func verifySavedOutcome() async throws {
        let area = try XCTUnwrap(region)
        let backing = DocumentPersistence.world(graphics.world)
        let reopened = WorldDocument(world: graphics.world, persistence: backing) { try backing.source($0) }
        for expected in expectations {
            let value = AsyncTestCheckpoint(try await reopened.readSelection(expected.region))
            assertSavedTransfer(value.value, expected: expected.value)
        }
        let source = AsyncTestCheckpoint(try await reopened.readSelection(area))
        assertClearedSource(source.value)
        let point = BlockPosition(x: Int(floor(pigPosition.x)), y: Int(floor(pigPosition.y)), z: Int(floor(pigPosition.z)))
        let values = AsyncTestCheckpoint(try await reopened.column(point.column)?.entities ?? [])
        try assertSavedPig(values.value)
    }

    private func assertSavedTransfer(_ value: BlockClipboard, expected: BlockClipboard) {
        assertBlocks(value, expected: expected)
        XCTAssertEqual(
            Dictionary(uniqueKeysWithValues: value.objects.map { ($0.position, $0.data) }),
            Dictionary(uniqueKeysWithValues: expected.objects.map { ($0.position, $0.data) }))
    }

    private func assertClearedSource(_ value: BlockClipboard) {
        XCTAssertTrue(value.indices.allSatisfy { value.palette[Int($0)].isAir })
        XCTAssertTrue(value.objects.isEmpty)
    }

    private func assertSavedPig(_ values: [WorldEntity]) throws {
        let pig = try XCTUnwrap(values.first { EntityIdentity($0.data) == pigID })
        XCTAssertEqual(EntityPose(pig).yaw, 137)
        XCTAssertEqual(pig.data["RouteTyped"], .long(9_007_199_254_740_993))
    }

    private func assertBlocks(_ actual: BlockClipboard, expected: BlockClipboard) {
        XCTAssertEqual(actual.size, expected.size)
        guard actual.size == expected.size else { return }
        for i in actual.indices.indices {
            let point = BlockPosition(x: i % actual.size.x, y: i / (actual.size.x * actual.size.z), z: i / actual.size.x % actual.size.z)
            guard actual.state(point) == expected.state(point) else { return XCTFail("The route transfer differs at \(point)") }
        }
    }

    private func focus(_ target: SIMD3<Double>) {
        session.startSelecting()
        let eye = target + SIMD3(48, 36, -48)
        let forward = simd_normalize(target - eye)
        session.camera.yaw = atan2(-forward.x, forward.z) * 180 / .pi
        session.camera.pitch = asin(-forward.y) * 180 / .pi
        session.moveCamera(to: eye)
    }
}

private final class FullRouteTransferExpectation: Sendable {
    let region: BlockSelection
    let value: BlockClipboard
    init(region: BlockSelection, value: BlockClipboard) {
        self.region = region
        self.value = value
    }
}
