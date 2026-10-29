import Assets
import Concurrency
import Diagnostics
import Document
import Editing
import Formats
import Meshing
import Rendering
import TestSupport
import WorldModel
import XCTest
import Metal
import Synchronization
@testable import Shell

@MainActor final class MemoryLifecycleMeasurementsTests: XCTestCase {
    func testTwentyIsolationMapReturnCyclesMeasureTheWholeProcess() async throws {
        try ScenarioBenchmark.requireReleaseProfile()
        let world = try makeTestWorld(); defer { try? FileManager.default.removeItem(at: world) }
        let level: NBT = .compound(["Data":.compound(["DataVersion":.int(3955),"DayTime":.long(6000),"SpawnX":.int(8),"SpawnY":.int(30),"SpawnZ":.int(8)])])
        try Deflater.encode(NBTWriter.encode(level),gzip: true).write(to: world.appendingPathComponent("level.dat"))
        let file = world.appendingPathComponent("region/r.0.0.mca"),original = try Data(contentsOf: file)
        let session = DocumentSession(options: try LaunchOptions(["--no-cache"]))
        do {
            let materials = try TestResources.materials()
            session.open(world,preparedMaterials: materials); await session.waitForOpening()
            let editing = try XCTUnwrap(session.editing),document = editing.document,texture = try texture(session)
            let point = BlockPosition(x: 2,y: 2,z: 2)
            editing.perform { document,id in try await document.fill(BlockSelection(point,point),with: .init(name: "minecraft:glass",properties: [:]),id: id) }
            await editing.waitForAction()
            editing.select(BlockSelection(.init(x: 1,y: 1,z: 1),.init(x: 14,y: 14,z: 14)))
            let history = editing.statusModel.history,camera = AsyncTestCheckpoint(session.cameraPresentation)
            var rows: [[String:Any]] = []
            for _ in 0..<3 { _ = try await isolationCycle(session,editing: editing,texture: texture,temporaryDirectory: world) }
            let (result,observation) = await ProcessMemory.observing { @MainActor in
                for index in 0..<20 {
                    let returned = try await self.isolationCycle(session,editing: editing,texture: texture,temporaryDirectory: world)
                    guard session.editing === editing,editing.document === document,editing.statusModel.history == history,
                          session.cameraPresentation == camera.value,editing.isolation == nil else { throw WorldError.invalid("Isolation changed its source, history or return camera") }
                    var row = try await self.snapshot(session,index: index,returnMilliseconds: returned.milliseconds)
                    row["isolated_geometry_bytes"] = returned.isolatedBytes
                    row["device_allocated_at_isolation"] = returned.deviceBytes as Any? ?? NSNull()
                    row["capture_ready_ms"] = returned.captureMilliseconds
                    row["temporary_structure_save_ms"] = returned.saveMilliseconds
                    row["previous_copy_released"] = returned.releasedPrevious
                    rows.append(row)
                }
                try await Task.sleep(for: .milliseconds(250))
                try await self.settle(session,texture: texture)
                return true
            }
            try write("isolation-map-return",observation: observation,rows: rows,result: result)
            _ = try result.get()
            XCTAssertEqual(try Data(contentsOf: file),original)
            editing.undo(); await editing.waitForAction()
            let undone = try await document.readSelection(BlockSelection(point,point))
            XCTAssertEqual(undone.state(.zero)?.name,"minecraft:stone")
            editing.redo(); await editing.waitForAction()
            let redone = try await document.readSelection(BlockSelection(point,point))
            XCTAssertEqual(redone.state(.zero)?.name,"minecraft:glass")
            await session.shutdown()
        } catch { await session.shutdown(drainRendering: false); throw error }
    }

    func testTwentyOpenAlternateCancelCyclesReleasePreviousOwners() async throws {
        try ScenarioBenchmark.requireReleaseProfile()
        let fixture = try EditorFeedbackFixture(size: SIMD3(43,22,28)); defer { fixture.remove() }
        let second = fixture.root.appendingPathComponent("second.nbt")
        try StructureFormat.write(fixture.value,to: second)
        let original = try Data(contentsOf: fixture.file),other = try Data(contentsOf: second)
        await fixture.open()
        let session = fixture.session,materials = try XCTUnwrap(session.editing?.exportMaterials),texture = try texture(session)
        do {
            var rows: [[String:Any]] = []
            for _ in 0..<3 { try await alternateCycle(session,first: fixture.file,second: second,materials: materials,texture: texture) }
            let (result,observation) = await ProcessMemory.observing { @MainActor in
                for index in 0..<20 {
                    let started = ProcessInfo.processInfo.systemUptime
                    try await self.alternateCycle(session,first: fixture.file,second: second,materials: materials,texture: texture)
                    rows.append(try await self.snapshot(session,index: index,returnMilliseconds: (ProcessInfo.processInfo.systemUptime-started)*1000))
                }
                try await Task.sleep(for: .milliseconds(250))
                try await self.settle(session,texture: texture)
                return true
            }
            try write("open-a-b-cancel",observation: observation,rows: rows,result: result)
            _ = try result.get()
            XCTAssertEqual(try Data(contentsOf: fixture.file),original); XCTAssertEqual(try Data(contentsOf: second),other)
            await session.shutdown()
        } catch { await session.shutdown(drainRendering: false); throw error }
    }

    private func isolationCycle(_ session: DocumentSession,editing: EditingSession,texture: any MTLTexture,temporaryDirectory: URL) async throws ->
        (milliseconds: Double,isolatedBytes: Int,deviceBytes: Int?,captureMilliseconds: Double,saveMilliseconds: Double,releasedPrevious: Bool) {
        weak var previous = session.workshop.editor
        weak var previousEditing = previous?.editing
        weak var previousRenderer = previous?.renderer
        let captureStarted = ProcessInfo.processInfo.systemUptime
        session.isolateSelection(); await session.workshop.waitUntilReady()
        let child = try XCTUnwrap(session.workshop.activeEditor),copy = try XCTUnwrap(child.editing)
        guard child.isIsolatedWorkspace,copy.document !== editing.document,child.renderer !== session.renderer,
              copy.isolatedTerrain != nil,copy.isNewStructure else { throw WorldError.invalid("Isolation did not prepare an independent editor and renderer") }
        let captureMilliseconds = (ProcessInfo.processInfo.systemUptime-captureStarted)*1000
        let releasedDeadline = ProcessInfo.processInfo.systemUptime+5
        while (previous != nil || previousEditing != nil || previousRenderer != nil),ProcessInfo.processInfo.systemUptime < releasedDeadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        guard previous == nil,previousEditing == nil,previousRenderer == nil else { throw WorldError.invalid("Previous isolated editor or renderer remained after replacement") }
        let isolatedBytes = try XCTUnwrap(copy.isolatedTerrain?.byteCount),childTexture = try self.texture(child)
        let deviceBytes = child.device.map { Int($0.currentAllocatedSize) }
        try await settle(session,texture: texture)
        let coordinator = try XCTUnwrap(session.coordinator),paused = await coordinator.statistics()
        try await settle(child,texture: childTexture)
        let saveStarted = ProcessInfo.processInfo.systemUptime
        let destination = temporaryDirectory.appendingPathComponent("memory-isolation-"+UUID().uuidString+".nbt")
        try await copy.saveAccepted(refreshView: false,destination: destination)
        let saveMilliseconds = (ProcessInfo.processInfo.systemUptime-saveStarted)*1000
        guard !copy.hasUnsavedChanges,!copy.isNewStructure,
              try StructureFormat.read(destination).state(.init(x: 1,y: 1,z: 1))?.name == "minecraft:glass" else {
            throw WorldError.invalid("The isolated copy was not saved to its temporary destination")
        }
        let stillPaused = await coordinator.statistics()
        guard stillPaused.active == 0,stillPaused.products.meshBuilds == paused.products.meshBuilds,stillPaused.readCount == paused.readCount else {
            throw WorldError.invalid("The hidden source continued terrain work during independent isolation")
        }
        let started = ProcessInfo.processInfo.systemUptime
        child.showWorld()
        guard session.workshop.activeEditor == nil,session.workshop.editor === child,copy.isolation != nil,
              session.editing === editing,editing.isolatedTerrain == nil else { throw WorldError.invalid("Return lost the isolated copy or changed its source") }
        session.openMap(.north); await session.maps.waitUntilIdle()
        guard session.maps.shown,session.maps.frame != nil else { throw WorldError.invalid("The source map did not become ready after isolation") }
        session.escapeWorkspace()
        try await settle(session,texture: texture)
        guard !session.maps.shown,editing.isolatedTerrain == nil else { throw WorldError.invalid("Return did not restore the source scene") }
        return ((ProcessInfo.processInfo.systemUptime-started)*1000,isolatedBytes,deviceBytes,captureMilliseconds,saveMilliseconds,true)
    }

    private func alternateCycle(_ session: DocumentSession,first: URL,second: URL,materials: MaterialLibrary,texture: any MTLTexture) async throws {
        for file in [second,first] {
            weak var previous = session.editing
            weak var renderer = session.renderer
            session.open(file,preparedMaterials: materials); await session.waitForOpening()
            try await settle(session,texture: texture)
            let deadline = ProcessInfo.processInfo.systemUptime+5
            while (previous != nil || renderer != nil) && ProcessInfo.processInfo.systemUptime < deadline { try await Task.sleep(for: .milliseconds(5)) }
            guard previous == nil,renderer == nil else { throw WorldError.invalid("Previous editor or renderer remained after replacement") }
        }
        let current = try XCTUnwrap(session.editing)
        session.open(second,preparedMaterials: materials); session.cancelOpening(); await session.waitForOpening()
        guard session.editing === current else { throw WorldError.invalid("Cancel replaced the current document") }
        try await settle(session,texture: texture)
    }

    private func settle(_ session: DocumentSession,texture: any MTLTexture) async throws {
        let editing = try XCTUnwrap(session.editing),renderer = try XCTUnwrap(session.renderer)
        await session.terrainDemand.wait()
        await editing.waitForDataChange(); await editing.waitForSelection(); await editing.isolationWork.wait(); await editing.previewWork.wait()
        await editing.projections.waitUntilIdle(); await session.maps.waitUntilIdle()
        let deadline = ProcessInfo.processInfo.systemUptime+5
        while let coordinator = session.coordinator {
            let status = await coordinator.statistics()
            if status.active == 0 {
                guard status.failed == 0,status.errors.isEmpty else { throw WorldError.invalid("Terrain drain failed: "+status.errors.joined(separator: "; ")) }
                let hidden = session.workshop.activeEditor.map { $0 !== session } ?? false
                if hidden || editing.isolation != nil || status.loaded+status.missing == status.requested { break }
            }
            guard ProcessInfo.processInfo.systemUptime < deadline else { throw WorldError.invalid("Terrain drain timed out: \(status.loaded) loaded, \(status.missing) missing, \(status.requested) requested, \(status.active) active") }
            try await Task.sleep(for: .milliseconds(5))
        }
        var frame = DrawableFrame(texture: texture,camera: CameraSnapshot(position: session.camera.position,forward: SIMD3<Float>(session.camera.forward),aspect: 1,inputAt: nil),preview: editing.presentedPreview?.render)
        frame.isolation = editing.isolationMask?.extent ?? editing.isolation; frame.isolatedTerrain = editing.isolatedTerrain
        frame.worldEnvironment = session.sceneEnvironment; frame.dimensionID = session.sceneDimension
        let completion = MemoryFrameCompletion()
        await renderer.draw(frame) { _,error in completion.finish(error) }
        let gpuDeadline = ProcessInfo.processInfo.systemUptime+5
        while true {
            let data = await renderer.report()
            let report = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String:Any])
            if completion.finished,report["gpu_in_flight"] as? Int == 0 {
                if let error = completion.error { throw WorldError.invalid(error) }
                if let error = report["capture_or_gpu_error"] as? String { throw WorldError.invalid(error) }
                break
            }
            guard ProcessInfo.processInfo.systemUptime < gpuDeadline else { throw WorldError.invalid("GPU drain timed out") }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    private func snapshot(_ session: DocumentSession,index: Int,returnMilliseconds: Double) async throws -> [String:Any] {
        let memory = await Task.detached(priority: .utility) { ProcessMemory.read() }.value
        let renderer = try XCTUnwrap(session.renderer)
        let data = await renderer.report()
        let mapData = try await session.maps.diagnostics()
        let report = try JSONSerialization.jsonObject(with: data),maps = try JSONSerialization.jsonObject(with: mapData)
        let execution = WorkScheduler.shared.statistics
        let terrain = await session.coordinator?.statistics()
        return ["cycle":index+1,"ready_ms":returnMilliseconds,"process_memory":memory?.fields as Any? ?? NSNull(),
            "device_allocated_bytes":session.device?.currentAllocatedSize as Any? ?? NSNull(),"renderer":report,"maps":maps,
            "document_sessions":session.application.documentSessions.count,
            "terrain":["active":terrain?.active as Any? ?? NSNull(),"loaded":terrain?.loaded as Any? ?? NSNull(),"missing":terrain?.missing as Any? ?? NSNull(),"requested":terrain?.requested as Any? ?? NSNull()],
            "queues":["running":execution.running,"waiting":execution.waiting,"files":session.editing?.files.outstanding as Any? ?? NSNull()]]
    }

    private func texture(_ session: DocumentSession) throws -> any MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb,width: 128,height: 128,mipmapped: false)
        descriptor.usage = [.renderTarget,.shaderRead]; descriptor.storageMode = .shared
        return try XCTUnwrap(session.device?.makeTexture(descriptor: descriptor))
    }

    private func write(_ name: String,observation: ProcessMemoryObservation,rows: [[String:Any]],result: Result<Bool,Error>) throws {
        let directory = URL(fileURLWithPath: ProcessInfo.processInfo.environment["STRUCTURA_PERFORMANCE_OUTPUT"] ?? "/tmp/structura-memory-lifecycle")
        try FileManager.default.createDirectory(at: directory,withIntermediateDirectories: true)
        var report: [String:Any] = ["scenario":name,"cycles":20,"warmup_cycles":3,"sampling":observation.fields,"cycles_after_ready":rows,
            "scope":"Headless offscreen scene and CPU map; no native map view texture or live presentation; process totals are not owner sums",
            "process_id":ProcessInfo.processInfo.processIdentifier,"os":ProcessInfo.processInfo.operatingSystemVersionString,
            "thermal_state_after":ProcessInfo.processInfo.thermalState.rawValue,"viewport":[128,128],"configuration":"Release"]
        report["working_set"] = name == "isolation-map-return"
            ? "One 16x16x16 section, one source glass edit and 14x14x14 independent capture; each copy explicitly saved to a temporary file before replacement; previous editor and renderer release checked, one saved copy retained; source Undo/Redo and bytes checked"
            : "Two 43x22x28 structures with chest and two entities; 40 successful opens and 20 immediate cancellations after warmup; prior editor/renderer release checked"
        if name == "isolation-map-return" {
            report["ready_scope"] = "Return from the independent copy, prepare the source north map, then restore and drain the source scene"
            report["save_scope"] = "Explicit temporary structure Save is measured separately from capture and return; included in process-memory observation"
        }
        switch result { case .success: report["status"] = "complete"; case .failure(let error): report["status"] = "failed"; report["reason"] = error.localizedDescription }
        try JSONSerialization.data(withJSONObject: report,options: [.prettyPrinted,.sortedKeys]).write(to: directory.appendingPathComponent(name+".json"),options: .atomic)
    }
}

private final class MemoryFrameCompletion: Sendable {
    private struct State { var finished = false; var error: String? }
    private let state = Mutex(State())
    var finished: Bool { state.withLock { $0.finished } }
    var error: String? { state.withLock { $0.error } }
    func finish(_ error: String?) { state.withLock { $0.finished = true; $0.error = error } }
}
