import Concurrency
import CryptoKit
import Document
import Editing
import Formats
import MapsCore
import Meshing
import Metal
import Streaming
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Concurrency
@testable import Shell
@testable import WorldModel

@MainActor final class WorkflowPerformanceTests: XCTestCase {
    func testPlayerSaveAndConflictKeepBothContainersAndBackups() async throws {
        let benchmark = try ScenarioBenchmark(test: self)
        let worker = WorkPool(name: "Player save", count: 1)
        for nested in [true, false] {
            let kind = nested ? "local" : "profile"
            let seed = try PlayerSaveScenario(nested: nested)
            let fixture = seed.original
            let conflict = try NBTWriter.encode(seed.expectedRoot)
            seed.remove()
            var scenario: PlayerSaveScenario?
            try await benchmark.measure(
                "player-save-" + kind, fixture: fixture,
                units: 2, cache: "fresh-files", budget: 1000, prepare: { scenario = try PlayerSaveScenario(nested: nested) },
                operation: {
                    let value = try XCTUnwrap(scenario)
                    try await worker.run { try value.save() }
                }, verify: { _ in try XCTUnwrap(scenario).verify() },
                cleanup: {
                    scenario?.remove()
                    scenario = nil
                },
                counters: { ["saved_files": 1, "original_backups": 1, "inventory_stacks": 1, "ender_stacks": 1] })
            try await benchmark.measure(
                "player-conflict-" + kind, fixture: fixture + conflict,
                units: 2, cache: "fresh-files", budget: 1000,
                prepare: {
                    scenario = try PlayerSaveScenario(nested: nested)
                    let value = try XCTUnwrap(scenario)
                    try Deflater.encode(NBTWriter.encode(value.expectedRoot), gzip: true).write(to: value.file)
                },
                operation: {
                    let value = try XCTUnwrap(scenario)
                    return try await worker.run { () -> Bool in
                        do {
                            try value.save()
                            return false
                        } catch { return true }
                    }
                },
                verify: { rejected in
                    XCTAssertTrue(rejected)
                    let value = try XCTUnwrap(scenario)
                    var reader = NBTReader(try Inflater.decode(Data(contentsOf: value.file)))
                    XCTAssertEqual(try reader.read(), value.expectedRoot)
                    XCTAssertFalse(FileManager.default.fileExists(atPath: value.draft.appendingPathExtension("save.json").path))
                },
                cleanup: {
                    scenario?.remove()
                    scenario = nil
                }, counters: { ["protected_files": 1] })
        }
    }

    func testEntityMoveUndoRedoPreservesTypedInventoryAndPassengerLinks() async throws {
        let benchmark = try ScenarioBenchmark(test: self)
        let scenario = try EntityMoveScenario()
        defer { scenario.fixture.remove() }
        try await scenario.prepare()
        try await benchmark.measure(
            "entity-move", fixture: scenario.fixture.data, units: 128, budget: 1000,
            operation: { try await scenario.execute() }, verify: { try await scenario.verify(revision: $0) },
            cleanup: { try await scenario.undo() })
    }

    func testFillUndoRedoAcrossScales() async throws {
        let benchmark = try ScenarioBenchmark(test: self)
        for height in [16, 32, 64] {
            let fixture = try ScenarioFixture(size: SIMD3(32, height, 32))
            defer { fixture.remove() }
            let document = try await fixture.document()
            let region = BlockSelection(BlockPosition(x: 0, y: 0, z: 0), BlockPosition(x: 31, y: height - 1, z: 31))
            let glass = BlockState(name: "minecraft:glass", properties: [:])
            try await benchmark.measure(
                "edit-\(region.volume)", fixture: fixture.data, units: region.volume, budget: 5000,
                operation: {
                    let fill = try await document.fill(region, with: glass, id: UUID())
                    _ = try await document.undo(id: UUID())
                    let redo = try await document.redo(id: UUID())
                    return (fill, redo)
                },
                verify: { result in
                    let (fill, redo) = result
                    XCTAssertEqual(fill.changedBlocks, region.volume)
                    XCTAssertEqual(redo.changedBlocks, region.volume)
                    let value = try await document.readSelection(region)
                    XCTAssertEqual(value.indices.count, region.volume)
                    XCTAssertTrue(value.indices.allSatisfy { value.palette[Int($0)] == glass })
                },
                cleanup: {
                    _ = try await document.undo(id: UUID())
                    let restored = try await document.readSelection(region)
                    XCTAssertTrue(restored.indices.allSatisfy { restored.palette[Int($0)] == fixture.value.palette[0] })
                })
        }
    }

    func testLargeEditAndHistory() async throws {
        let benchmark = try ScenarioBenchmark(test: self)
        guard benchmark.extended else { throw XCTSkip("The extended performance profile covers 512,000 blocks and long history") }
        let fixture = try ScenarioFixture(size: SIMD3(80, 80, 80))
        defer { fixture.remove() }
        let region = BlockSelection(BlockPosition(x: 0, y: 0, z: 0), BlockPosition(x: 79, y: 79, z: 79))
        var document: WorldDocument?
        try await benchmark.measure(
            "large-history", fixture: fixture.data, units: region.volume, cache: "fresh-document", budget: 30_000,
            prepare: { document = try await fixture.document() },
            operation: {
                let document = try XCTUnwrap(document)
                let change = try await document.fill(region, with: .air, id: UUID())
                for index in 0..<64 {
                    let point = BlockPosition(x: index % 80, y: 0, z: 0)
                    _ = try await document.fill(BlockSelection(point, point), with: fixture.value.palette[0], id: UUID())
                }
                for _ in 0..<65 { _ = try await document.undo(id: UUID()) }
                return change
            },
            verify: { change in
                XCTAssertEqual(change.changedBlocks, 512_000)
                let value = try await XCTUnwrap(document).readSelection(region)
                XCTAssertEqual(value.indices.count, 512_000)
                XCTAssertTrue(value.indices.allSatisfy { value.palette[Int($0)] == fixture.value.palette[0] })
                let history = await document?.presentation().history
                XCTAssertEqual(history?.cursor, 0)
                XCTAssertEqual(history?.entries.count, 65)
            }, cleanup: { document = nil })
    }

    func testDurableSaveAndRecovery() async throws {
        let benchmark = try ScenarioBenchmark(test: self)
        let point = BlockPosition(x: 1, y: 1, z: 1)
        let glass = BlockState(name: "minecraft:glass", properties: [:])
        var world: URL?
        var document: WorldDocument?
        var store: WorldStore?
        try await benchmark.measure(
            "save-recover", fixture: Data("Anvil3955 stone section; edit 1,1,1 to glass".utf8), units: 4096,
            cache: "fresh-document", budget: 1000,
            prepare: {
                let source = try makeTestWorld()
                let reader = WorldStore(world: source)
                world = source
                store = reader
                let value = WorldDocument(
                    world: source,
                    persistence: DocumentPersistence.world(source), sourcesChanged: { await reader.refresh($0, affected: $1) }
                ) { try await reader.documentSource($0) }
                document = value
                _ = try await value.fill(BlockSelection(point, point), with: glass, id: UUID())
            }, operation: { try await XCTUnwrap(document).save() },
            verify: { change in
                XCTAssertTrue(change.affected.contains(point.column))
                let source = try XCTUnwrap(world)
                XCTAssertEqual(try AnvilReader(world: source).read(point.column)?.sections[0]?.state(1, 1, 1), glass)
                let saved = await document!.status()
                XCTAssertFalse(saved.isDirty)
                let reader = try XCTUnwrap(store)
                let recovered = WorldDocument(world: source, persistence: DocumentPersistence.world(source)) { try await reader.documentSource($0) }
                let status = await recovered.status()
                XCTAssertFalse(status.isDirty)
                let restored = try await recovered.column(point.column)
                XCTAssertEqual(restored?.sections[0]?.state(1, 1, 1), glass)
            },
            cleanup: {
                document = nil
                store = nil
                if let world { try FileManager.default.removeItem(at: world) }
                world = nil
            })
    }

    func testOpenReopenAndCancelWithoutWindow() async throws {
        let benchmark = try ScenarioBenchmark(test: self)
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("Metal device is unavailable") }
        let assets: URL
        do { assets = try LaunchOptions([]).assetURL() } catch { throw XCTSkip("Minecraft client resources are unavailable: \(error.localizedDescription)") }
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let metadata: NBT = .compound(["Data": .compound(["DataVersion": .int(3955), "SpawnX": .int(8), "SpawnY": .int(30), "SpawnZ": .int(8)])])
        try Deflater.encode(NBTWriter.encode(metadata), gzip: true).write(to: world.appendingPathComponent("level.dat"))
        var session: DocumentSession?
        let assetData = Data(SHA256.hash(data: try Data(contentsOf: assets)))
        for name in ["open-first", "open-reopen", "open-warm"] {
            var previous: EditingSession?
            try await benchmark.measure(
                name, fixture: assetData + Data("Anvil3955 spawn8,30,8 stone".utf8), units: 4096,
                cache: name == "open-warm" ? "prepared-session-same-resources" : "fresh-session-os-cache-uncontrolled", budget: 15_000,
                prepare: {
                    let options = try LaunchOptions([
                        "--no-cache", "--logs", world.appendingPathComponent(UUID().uuidString).path, "--assets", assets.path, "--diagnostics",
                        benchmark.mode.rawValue,
                    ])
                    session = DocumentSession(options: options, issues: IssueLog(directory: nil, mode: benchmark.mode))
                    session?.resourcePacks = []
                    if name == "open-warm" {
                        session?.open(world)
                        await session?.waitForOpening()
                        previous = try XCTUnwrap(session?.editing, session?.details ?? "No session")
                    }
                },
                operation: {
                    let session = try XCTUnwrap(session)
                    session.open(world)
                    await session.waitForOpening()
                    let editing = try XCTUnwrap(session.editing, session.details)
                    if name == "open-reopen" {
                        previous = editing
                        session.open(world)
                        await session.waitForOpening()
                    }
                    return previous
                },
                verify: { previous in
                    let editing = try XCTUnwrap(session?.editing)
                    if let previous { XCTAssertFalse(editing === previous) }
                    let column = try await editing.document.column(ColumnAddress(x: 0, z: 0))
                    XCTAssertEqual(column?.sections[0]?.state(1, 1, 1), BlockState(name: "minecraft:stone", properties: [:]))
                    let retainedRenderer = session?.renderer
                    session?.open(world)
                    session?.cancelOpening()
                    await session?.waitForOpening()
                    XCTAssertTrue(session?.editing === editing)
                    XCTAssertTrue(session?.renderer === retainedRenderer)
                },
                cleanup: {
                    await session?.shutdown()
                    session = nil
                    previous = nil
                })
        }
    }
}
