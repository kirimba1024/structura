import Assets
import Concurrency
import Darwin
import Diagnostics
import Document
import Editing
import Formats
import Foundation
import Metal
import Rendering
import Streaming
import Synchronization
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Shell

@MainActor final class FullRouteMeasurementsTests: XCTestCase {
    func testOwnedCopyLeaseAndFinalizationKeepSourceAndRejectConcurrentCleanup() async throws {
        let fixture = try await Task.detached { try FullRouteSmokeWorld() }.value
        defer { fixture.remove() }
        let original = try Data(contentsOf: fixture.world.appendingPathComponent("level.dat"))
        try await Task.detached {
            _ = try FullRouteWorldInput.tool(["prepare", "--source", fixture.world.path, "--output", fixture.output.path])
        }.value
        let file = fixture.output.appendingPathComponent("world-copy.json")
        let input = try FullRouteWorldInput.load(file)
        var descriptor: Int32? = try input.claim(file)
        defer { if let descriptor { Darwin.close(descriptor) } }
        XCTAssertThrowsError(try input.claim(file))
        do {
            try await Task.detached { _ = try FullRouteWorldInput.tool(["cleanup", "--manifest", file.path]) }.value
            XCTFail("Cleanup accepted an active route copy")
        } catch { XCTAssertTrue(error.localizedDescription.contains("in use")) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: input.world))
        Darwin.close(try XCTUnwrap(descriptor))
        descriptor = nil
        try await input.finish(file, outcome: "failed", output: fixture.output)
        XCTAssertFalse(FileManager.default.fileExists(atPath: input.temporaryRoot))
        XCTAssertEqual(try Data(contentsOf: fixture.world.appendingPathComponent("level.dat")), original)
        XCTAssertThrowsError(try FullRouteWorldInput.load(file))
        let cleanup =
            try JSONSerialization.jsonObject(with: Data(contentsOf: fixture.output.appendingPathComponent("world-copy-cleanup.json"))) as? [String: Any]
        XCTAssertEqual(cleanup?["status"] as? String, "cleaned")
        XCTAssertEqual(cleanup?["outcome"] as? String, "failed")
        XCTAssertEqual(cleanup?["source_unchanged"] as? Bool, true)
        try await Task.detached { _ = try FullRouteWorldInput.tool(["verify", "--manifest", file.path]) }.value
    }

    func testTemporaryWorldOwnerUsesCanonicalPathsAndKeepsItsIdentityGuard() throws {
        let temporary = FileManager.default.temporaryDirectory
        let root = temporary.appendingPathComponent("structura-r512-guard-" + UUID().uuidString)
        let source = temporary.appendingPathComponent("structura-r512-input-" + UUID().uuidString)
        let world = root.appendingPathComponent("world")
        try FileManager.default.createDirectory(at: world, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: source)
        }
        let canonical = world.resolvingSymlinksInPath().path
        let alias = canonical.hasPrefix("/var/") ? "/private" + canonical : canonical
        let nonce = UUID().uuidString
        let purpose = "Structura R512 route temporary world"
        let manifest = root.appendingPathComponent("input.json")
        let marker = root.appendingPathComponent("r512-owner.json")
        let value: [String: Any] = [
            "schema": 1, "status": "prepared", "purpose": purpose, "nonce": nonce,
            "source": source.path, "temporary_root": root.path, "world": alias,
            "input_sha256": "fixture", "input_bytes": 0,
        ]
        var owner = ["purpose": purpose, "nonce": nonce, "source": source.path, "world": alias]
        try JSONSerialization.data(withJSONObject: value).write(to: manifest)
        try JSONSerialization.data(withJSONObject: owner).write(to: marker)
        XCTAssertEqual(try FullRouteWorldInput.load(manifest).world, alias)
        owner["nonce"] = UUID().uuidString
        try JSONSerialization.data(withJSONObject: owner).write(to: marker)
        XCTAssertThrowsError(try FullRouteWorldInput.load(manifest))
        owner["nonce"] = nonce
        owner["world"] = source.path
        try JSONSerialization.data(withJSONObject: owner).write(to: marker)
        XCTAssertThrowsError(try FullRouteWorldInput.load(manifest))
        owner["world"] = alias
        owner["unexpected"] = "field"
        try JSONSerialization.data(withJSONObject: owner).write(to: marker)
        XCTAssertThrowsError(try FullRouteWorldInput.load(manifest))
    }

    func testScheduledRouteBoundsGPUFramesAndJoinsAcceptedChangesToReceipts() async throws {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("Metal device is unavailable") }
        let fixture = try await Task.detached { try FullRouteSmokeWorld() }.value
        defer { fixture.remove() }
        let materials = try await Task.detached { try TestResources.java1211Materials() }.value
        let graphics = try await FullRouteMeasurementDriver(world: fixture.world, materials: materials, output: fixture.output, width: 320, height: 180)
        do {
            try await graphics.waitForInitialTerrain()
            let actions = FullRouteActionDriver(graphics: graphics, verifyDuringActions: false)
            try await actions.prepare()
            try await graphics.waitForInitialTerrain()
            var admission: [Task<FullRouteFrameRecord, Error>] = []
            for _ in 0..<RenderingResources.frameSlots { admission.append(Task { try await graphics.draw(action: "admission-smoke") }) }
            var first: [FullRouteFrameRecord] = []
            for task in admission { first.append(try await task.value) }
            XCTAssertEqual(Set(first.map(\.index)).count, RenderingResources.frameSlots)
            XCTAssertEqual(Set(first.map(\.slot)).count, RenderingResources.frameSlots)
            let timeline = try await FullRouteTimeline.run(graphics: graphics, actions: actions, duration: 8)
            XCTAssertEqual(actions.records.map(\.action), FullRouteAction.allCases)
            XCTAssertEqual(timeline.receipts.count, FullRouteAction.allCases.count)
            XCTAssertTrue(timeline.receipts.allSatisfy { $0.feedbackFrame != nil && $0.settledFrame != nil })
            XCTAssertLessThanOrEqual(timeline.maximumPendingFrames, RenderingResources.frameSlots)
            XCTAssertEqual(Set(graphics.frames.map(\.index)).count, graphics.frames.count)
            XCTAssertTrue(graphics.frames.contains { $0.view == "map" && $0.mapDocumentRevision != nil })
            try await actions.verifySavedOutcome()
            XCTAssertFalse(graphics.hasWindow)
            await graphics.close()
        } catch {
            await graphics.close()
            throw error
        }
    }

    func testTenMinuteR512RouteOnVerifiedTemporaryWorldCopy() async throws {
        try ScenarioBenchmark.requireReleaseProfile()
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["STRUCTURA_PERFORMANCE_ROUTE_MANIFEST"], let destination = environment["STRUCTURA_PERFORMANCE_OUTPUT"] else {
            throw XCTSkip("Prepare an owned world copy and supply the R512 route manifest and output directory")
        }
        for key in ["MTL_DEBUG_LAYER", "MTL_SHADER_VALIDATION", "MTL_CAPTURE_ENABLED"] {
            guard environment[key] == "0" else { throw WorldError.invalid("The full route requires " + key + "=0") }
        }
        guard !MTLCaptureManager.shared().isCapturing else { throw WorldError.invalid("The full route cannot run during a Metal capture") }
        let manifestFile = URL(fileURLWithPath: path)
        let input = try await Task.detached { try FullRouteWorldInput.load(manifestFile) }.value
        var copyLease: Int32? = try input.claim(manifestFile)
        func releaseCopy() {
            if let descriptor = copyLease {
                Darwin.close(descriptor)
                copyLease = nil
            }
        }
        defer { releaseCopy() }
        var activeGraphics: FullRouteMeasurementDriver?
        var acceptedOutput: URL?
        do {
            let output = URL(fileURLWithPath: destination).standardizedFileURL.resolvingSymlinksInPath()
            guard !FullRouteWorldInput.contains(URL(fileURLWithPath: input.source), output),
                !FullRouteWorldInput.contains(URL(fileURLWithPath: input.world), output)
            else { throw WorldError.invalid("Route output must be outside world data") }
            acceptedOutput = output
            let materials = try await Task.detached { try TestResources.java1211Materials() }.value
            let graphics = try await FullRouteMeasurementDriver(world: URL(fileURLWithPath: input.world), materials: materials, output: output)
            activeGraphics = graphics
            try await graphics.waitForInitialTerrain()
            let actions = FullRouteActionDriver(graphics: graphics, verifyDuringActions: false)
            try await actions.prepare()
            try await graphics.waitForInitialTerrain()
            let before = ScenarioBenchmark.cpuTime()
            let thermalBefore = ProcessInfo.processInfo.thermalState.rawValue
            let failureCount = testRun?.failureCount ?? 0
            let (result, memory) = await ProcessMemory.observing(every: .milliseconds(20)) { @MainActor in
                try await FullRouteTimeline.run(graphics: graphics, actions: actions, duration: 600)
            }
            let cpuMilliseconds = ScenarioBenchmark.cpuTime() - before
            let thermalAfter = ProcessInfo.processInfo.thermalState.rawValue
            let frames = graphics.frames
            let actionRecords = actions.records
            let render = await graphics.renderer.report()
            let map = await graphics.mapReport()
            let cartography = try await graphics.session.maps.diagnostics()
            let saveMemory = actions.saveMemory
            let changedFiles = await graphics.editing.document.savedFiles
            let terrain = await graphics.session.coordinator?.statistics()
            var failure: String?
            let timeline: FullRouteTimelineResult?
            switch result {
            case .success(let value):
                timeline = value
                failure = nil
            case .failure(let error):
                timeline = nil
                failure = error.localizedDescription
            }
            if let completed = timeline {
                do {
                    XCTAssertEqual(actionRecords.map(\.action), FullRouteAction.allCases)
                    XCTAssertTrue(actionRecords.allSatisfy { $0.returnedAt <= completed.windowEndedAt })
                    XCTAssertTrue(completed.receipts.allSatisfy { $0.feedbackFrame != nil && $0.settledFrame != nil })
                    try await actions.verifySavedOutcome()
                    XCTAssertFalse(graphics.hasWindow)
                    if testRun?.failureCount != failureCount { failure = "The route result failed verification" }
                } catch { failure = error.localizedDescription }
            }
            let reportFailure = failure
            let device = graphics.session.device?.name ?? "unavailable"
            let physicalMemory = ProcessInfo.processInfo.physicalMemory
            let processID = ProcessInfo.processInfo.processIdentifier
            let osVersion = ProcessInfo.processInfo.operatingSystemVersionString
            try await Task.detached {
                try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
                let encoder = JSONEncoder()
                func object<T: Encodable>(_ value: T) throws -> Any { try JSONSerialization.jsonObject(with: encoder.encode(value)) }
                let ordered = frames.sorted { $0.index < $1.index }
                let measured = timeline.map { value in ordered.filter { $0.requestedAt >= value.startedAt && $0.requestedAt < value.windowEndedAt } } ?? ordered
                let gaps = zip(measured, measured.dropFirst()).map { ($1.requestedAt - $0.requestedAt) * 1000 }
                let report: [String: Any] = [
                    "schema": 1, "status": reportFailure == nil ? "complete" : "failed", "reason": reportFailure as Any? ?? NSNull(),
                    "scope": "600s headless/offscreen R512; completion handler observed; hardware input-to-present unavailable",
                    "process_id": processID, "source_sha256": environment["STRUCTURA_PERFORMANCE_SOURCE_SHA256"] as Any? ?? NSNull(),
                    "input": try object(input), "radius_blocks": TerrainRange.blocks, "viewport": [1280, 720], "frame_slots": RenderingResources.frameSlots,
                    "os": osVersion, "gpu": device, "physical_memory_bytes": physicalMemory, "thermal_before": thermalBefore, "thermal_after": thermalAfter,
                    "metal_flags": Dictionary(
                        uniqueKeysWithValues: ["MTL_DEBUG_LAYER", "MTL_SHADER_VALIDATION", "MTL_CAPTURE_ENABLED"].map { ($0, environment[$0] ?? "unavailable") }
                    ),
                    "cpu_milliseconds": cpuMilliseconds, "memory": memory.fields, "native_input_to_present_ms": NSNull(),
                    "save_memory": saveMemory?.fields as Any? ?? NSNull(),
                    "written_files": changedFiles.map { ["path": $0.file.path, "removed": $0.removed] as [String: Any] },
                    "action_cpu_scope": "whole process during the action, including concurrent frame work",
                    "trace_storage_lower_bound_bytes": frames.count * MemoryLayout<FullRouteFrameRecord>.stride,
                    "frame_gap_ms": FullRouteDistribution.fields(gaps),
                    "render_completion_ms": FullRouteDistribution.fields(measured.map { ($0.completedAt - $0.requestedAt) * 1000 }),
                    "gpu_ms": FullRouteDistribution.fields(measured.compactMap(\.gpuMilliseconds)),
                    "intervals_over_50_ms": gaps.filter { $0 > 50 }.count, "intervals_over_100_ms": gaps.filter { $0 > 100 }.count,
                    "frames": try object(ordered), "actions": try object(actionRecords), "timeline": try timeline.map(object) as Any? ?? NSNull(),
                    "map": try object(map), "renderer": try JSONSerialization.jsonObject(with: render),
                    "cartography": try JSONSerialization.jsonObject(with: cartography),
                    "terrain": terrain.map {
                        ["requested": $0.requested, "loaded": $0.loaded, "missing": $0.missing, "failed": $0.failed, "cpu_bytes": $0.cpuBytes]
                    } as Any? ?? NSNull(),
                ]
                try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(
                    to: output.appendingPathComponent("full-route-r512.json"), options: .atomic)
            }.value
            if let failure { throw WorldError.invalid(failure) }
            await graphics.close()
            releaseCopy()
            try await input.finish(manifestFile, outcome: "passed", output: acceptedOutput)
        } catch {
            await activeGraphics?.close()
            releaseCopy()
            do { try await input.finish(manifestFile, outcome: "failed", output: acceptedOutput) } catch {
                XCTFail("The owned route copy could not be finalized: " + error.localizedDescription)
            }
            throw error
        }
    }

    func testR512ReadinessStagesOnVerifiedTemporaryWorldCopy() async throws {
        try ScenarioBenchmark.requireReleaseProfile()
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["STRUCTURA_PERFORMANCE_ROUTE_MANIFEST"], let destination = environment["STRUCTURA_PERFORMANCE_OUTPUT"] else {
            throw XCTSkip("Prepare an owned world copy and supply the R512 route manifest and output directory")
        }
        for key in ["MTL_DEBUG_LAYER", "MTL_SHADER_VALIDATION", "MTL_CAPTURE_ENABLED"] {
            guard environment[key] == "0" else { throw WorldError.invalid("The readiness diagnostic requires " + key + "=0") }
        }
        guard !MTLCaptureManager.shared().isCapturing else { throw WorldError.invalid("The readiness diagnostic cannot run during a Metal capture") }
        let manifest = URL(fileURLWithPath: path)
        let input = try await Task.detached { try FullRouteWorldInput.load(manifest) }.value
        var lease: Int32? = try input.claim(manifest)
        func release() {
            if let descriptor = lease { Darwin.close(descriptor) }
            lease = nil
        }
        defer { release() }
        var active: FullRouteMeasurementDriver?
        var observing: Task<Void, Error>?
        var acceptedOutput: URL?
        do {
            let output = URL(fileURLWithPath: destination).standardizedFileURL.resolvingSymlinksInPath()
            guard !FullRouteWorldInput.contains(URL(fileURLWithPath: input.source), output),
                !FullRouteWorldInput.contains(URL(fileURLWithPath: input.world), output)
            else { throw WorldError.invalid("Diagnostic output must be outside world data") }
            acceptedOutput = output
            let materials = try await Task.detached { try TestResources.java1211Materials() }.value
            let graphics = try await FullRouteMeasurementDriver(world: URL(fileURLWithPath: input.world), materials: materials, output: output)
            active = graphics
            try await graphics.waitForInitialTerrain()
            let actions = FullRouteActionDriver(graphics: graphics, verifyDuringActions: false)
            try await actions.prepare()
            try await graphics.waitForInitialTerrain()
            let work = FullRouteWorkObserver()
            let mapsBefore = try await graphics.session.maps.diagnostics()
            let schedulerBefore = WorkScheduler.shared.report()
            guard schedulerBefore.mode == .normal else { throw WorldError.invalid("The readiness diagnostic requires normal-mode warmup") }
            WorkScheduler.shared.configure(.profile, profile: { category, operation in work.observe(category, operation) })
            defer { WorkScheduler.shared.configure(schedulerBefore.mode) }
            let observer = FullRouteReadinessObserver()
            observing = Task { try await observer.collect(graphics) }
            let timeline = try await FullRouteTimeline.run(graphics: graphics, actions: actions, duration: 12)
            observing?.cancel()
            try await observing?.value
            observing = nil
            XCTAssertEqual(actions.records.map(\.action), FullRouteAction.allCases)
            XCTAssertTrue(timeline.receipts.allSatisfy { $0.feedbackFrame != nil && $0.settledFrame != nil })
            try await actions.verifySavedOutcome()
            XCTAssertFalse(graphics.hasWindow)
            let jobs = work.snapshot
            let encoder = JSONEncoder()
            func object<T: Encodable>(_ value: T) throws -> Any { try JSONSerialization.jsonObject(with: encoder.encode(value)) }
            let report: [String: Any] = [
                "status": "complete", "process_id": ProcessInfo.processInfo.processIdentifier,
                "source_sha256": environment["STRUCTURA_PERFORMANCE_SOURCE_SHA256"] as Any? ?? NSNull(),
                "scope":
                    "12s diagnostic on a verified temporary A; real R512/1280x720 and bounded frames; not the 600s acceptance or evidence of the prior delay's cause",
                "sample_scope": "Coordinator and renderer are sampled sequentially between startedAt and observedAt; counters are not one atomic snapshot",
                "observer_interval_ms": 20, "observer_elapsed_ms": observer.elapsedMilliseconds,
                "observer_time_scope": "Total elapsed sampling time including awaited work; not isolated observer CPU",
                "work_scope": "Existing bounded scheduler profile; synchronous job elapsed and thread CPU exclude queue wait; limits and priorities unchanged",
                "work_jobs": try object(jobs.rows), "work_jobs_omitted": jobs.omitted,
                "scheduler_before": try object(schedulerBefore), "scheduler_after": try object(WorkScheduler.shared.report()),
                "map_snapshots": observer.maps,
                "map_snapshots_scope":
                    "At most32 snapshots on installed revision or terrain-idle transitions; existing cumulative counters, no forced refresh; included in observer elapsed time",
                "maps_before": try JSONSerialization.jsonObject(with: mapsBefore),
                "maps_after": try JSONSerialization.jsonObject(with: await graphics.session.maps.diagnostics()),
                "input": try object(input), "timeline": try object(timeline), "actions": try object(actions.records),
                "samples": try object(observer.samples),
            ]
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
                .write(to: output.appendingPathComponent("readiness-stages-r512.json"), options: .atomic)
            await graphics.close()
            release()
            try await input.finish(manifest, outcome: "passed", output: output)
        } catch {
            observing?.cancel()
            _ = try? await observing?.value
            await active?.close()
            release()
            do { try await input.finish(manifest, outcome: "failed", output: acceptedOutput) } catch {
                XCTFail("The diagnostic copy could not be finalized: " + error.localizedDescription)
            }
            throw error
        }
    }

    func testSyntheticRouteExercisesEveryActionWithoutAWindow() async throws {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("Metal device is unavailable") }
        let fixture = try await Task.detached { try FullRouteSmokeWorld() }.value
        defer { fixture.remove() }
        let materials = try await Task.detached { try TestResources.java1211Materials() }.value
        let graphics = try await FullRouteMeasurementDriver(world: fixture.world, materials: materials, output: fixture.output, width: 320, height: 180)
        do {
            XCTAssertFalse(graphics.hasWindow)
            try await graphics.waitForInitialTerrain()
            let actions = FullRouteActionDriver(graphics: graphics)
            try await actions.prepare()
            try await graphics.waitForInitialTerrain()
            for action in FullRouteAction.allCases {
                let progress = FullRouteProgress()
                let work = Task {
                    defer { progress.finished = true }
                    try await actions.perform(action)
                }
                let actionDeadline = ProcessInfo.processInfo.systemUptime + 60
                do {
                    while !progress.finished {
                        guard ProcessInfo.processInfo.systemUptime < actionDeadline else {
                            throw WorldError.invalid("The smoke route action timed out: " + action.rawValue)
                        }
                        try await graphics.draw(action: action.rawValue)
                        try await Task.sleep(for: .milliseconds(16))
                    }
                    try await work.value
                } catch {
                    work.cancel()
                    graphics.editing.cancel()
                    await graphics.close()
                    _ = try? await work.value
                    throw error
                }
                let deadline = ProcessInfo.processInfo.systemUptime + 30
                let status = await graphics.editing.document.status()
                while !(try await graphics.exactReady(revision: status.revision)) {
                    guard ProcessInfo.processInfo.systemUptime < deadline else { throw WorldError.invalid("The smoke route did not reach settled terrain") }
                    try await graphics.draw(action: action.rawValue + "-settling")
                    try await Task.sleep(for: .milliseconds(16))
                }
                try await graphics.draw(action: action.rawValue + "-settled")
            }
            XCTAssertEqual(actions.records.map(\.action), FullRouteAction.allCases)
            XCTAssertTrue(graphics.frames.contains { $0.view == "map" })
            XCTAssertTrue(graphics.frames.contains { $0.view == "scene" && $0.submittedAt != nil })
            let map = await graphics.mapReport()
            XCTAssertGreaterThan(map.uploads, 0)
            XCTAssertGreaterThan(map.outputTextureBytes, 0)
            XCTAssertFalse(graphics.hasWindow)
            await graphics.close()
        } catch {
            await graphics.close()
            throw error
        }
    }
}

private final class FullRouteWorkObserver: Sendable {
    struct Row: Codable, Sendable {
        let category: String
        let startedAt: Double
        let endedAt: Double
        let cpuMilliseconds: Double
        let outcome: String
    }

    struct Snapshot: Sendable {
        var rows: [Row] = []
        var omitted = 0
    }

    private let state = Mutex(Snapshot())
    var snapshot: Snapshot { state.withLock { $0 } }

    func observe(_ category: String, _ operation: @Sendable () -> WorkOutcome) -> WorkOutcome {
        let started = ProcessInfo.processInfo.systemUptime
        let cpu = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        let outcome = operation()
        let used = Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - cpu) / 1_000_000
        let ended = ProcessInfo.processInfo.systemUptime
        let row = Row(category: category, startedAt: started, endedAt: ended, cpuMilliseconds: used, outcome: String(describing: outcome))
        state.withLock {
            if $0.rows.count < 4096 { $0.rows.append(row) } else { $0.omitted += 1 }
        }
        return outcome
    }
}

private struct FullRouteReadinessSample: Codable, Sendable {
    let startedAt: Double
    let observedAt: Double
    let requested: Int
    let loaded: Int
    let active: Int
    let reads: Int
    let meshBuilds: Int
    let meshMilliseconds: Double
    let installedRevision: UInt64
    let pendingReplacements: Int
}

@MainActor private final class FullRouteReadinessObserver {
    private(set) var samples: [FullRouteReadinessSample] = []
    private(set) var maps: [[String: Any]] = []
    private(set) var elapsedMilliseconds = 0.0

    func collect(_ graphics: FullRouteMeasurementDriver) async throws {
        let coordinator = try XCTUnwrap(graphics.session.coordinator)
        while !Task.isCancelled {
            guard samples.count < 2048 else { throw WorldError.invalid("The readiness diagnostic exceeded its sample bound") }
            let started = ProcessInfo.processInfo.systemUptime
            let terrain = await coordinator.statistics()
            let report = await graphics.renderer.report()
            let values = try XCTUnwrap(JSONSerialization.jsonObject(with: report) as? [String: Any])
            let revision = try XCTUnwrap(values["document_revision"] as? NSNumber).uint64Value
            let pending = try XCTUnwrap(values["pending_replacements"] as? Int)
            if maps.count < 32,
                samples.last?.installedRevision != revision || terrain.active == 0 && samples.last?.active != 0
            {
                let diagnostics = try await graphics.session.maps.diagnostics()
                let frame = graphics.session.maps.surfaceFrame
                maps.append([
                    "started_at": started, "observed_at": ProcessInfo.processInfo.systemUptime,
                    "installed_revision": revision, "pending_replacements": pending,
                    "surface_document_revision": frame?.documentRevision as Any? ?? NSNull(),
                    "width": frame?.geometry?.width as Any? ?? NSNull(), "height": frame?.geometry?.height as Any? ?? NSNull(),
                    "step": frame?.geometry?.step as Any? ?? NSNull(),
                    "diagnostics": try JSONSerialization.jsonObject(with: diagnostics),
                ])
            }
            let observed = ProcessInfo.processInfo.systemUptime
            elapsedMilliseconds += (observed - started) * 1000
            samples.append(
                FullRouteReadinessSample(
                    startedAt: started, observedAt: observed, requested: terrain.requested, loaded: terrain.loaded, active: terrain.active,
                    reads: terrain.readCount, meshBuilds: terrain.products.meshBuilds, meshMilliseconds: terrain.meshMilliseconds,
                    installedRevision: revision, pendingReplacements: pending))
            do { try await Task.sleep(for: .milliseconds(20)) } catch is CancellationError { return }
        }
    }
}

private enum FullRouteDistribution {
    static func fields(_ values: [Double]) -> [String: Any] {
        let sorted = values.filter(\.isFinite).sorted()
        guard !sorted.isEmpty else { return ["samples": 0, "p95": NSNull(), "p99": NSNull(), "maximum": NSNull()] }
        return [
            "samples": sorted.count, "p95": sorted[min(sorted.count - 1, Int(Double(sorted.count - 1) * 0.95))],
            "p99": sorted[min(sorted.count - 1, Int(Double(sorted.count - 1) * 0.99))], "maximum": sorted.last!,
        ]
    }
}

private struct FullRouteWorldInput: Codable, Sendable {
    let schema: Int
    let status: String
    let purpose: String
    let nonce: String
    let source: String
    let temporaryRoot: String
    let world: String
    let inputSha256: String
    let inputBytes: Int64

    static func contains(_ parent: URL, _ child: URL) -> Bool {
        let a = parent.standardizedFileURL.resolvingSymlinksInPath().path
        let b = child.standardizedFileURL.resolvingSymlinksInPath().path
        return a == b || b.hasPrefix(a + "/")
    }

    func claim(_ file: URL) throws -> Int32 {
        guard try Self.load(file).nonce == nonce else { throw WorldError.invalid("The route copy changed before use") }
        let lock = URL(fileURLWithPath: temporaryRoot).appendingPathComponent("route.active")
        let descriptor = Darwin.open(lock.path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw WorldError.invalid("The temporary route world cannot be locked") }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
            Darwin.close(descriptor)
            throw WorldError.invalid("The temporary route world is already in use")
        }
        return descriptor
    }

    func finish(_ file: URL, outcome: String, output: URL?) async throws {
        try await Task.detached {
            let result = try Self.tool(["cleanup", "--manifest", file.path, "--outcome", outcome])
            if let output {
                try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
                try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys])
                    .write(to: output.appendingPathComponent("world-copy-cleanup.json"), options: .atomic)
            }
        }.value
    }

    static func tool(_ arguments: [String]) throws -> [String: Any] {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["python3", try TestResources.repositoryURL("tools/r512-route.py").path] + arguments
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationReason == .exit, process.terminationStatus == 0,
            let result = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            throw WorldError.invalid("Route copy lifecycle: " + String(decoding: data.prefix(16_384), as: UTF8.self))
        }
        return result
    }

    static func load(_ file: URL) throws -> Self {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let value = try decoder.decode(Self.self, from: Data(contentsOf: file))
        let root = URL(fileURLWithPath: value.temporaryRoot).standardizedFileURL.resolvingSymlinksInPath()
        let world = URL(fileURLWithPath: value.world).standardizedFileURL.resolvingSymlinksInPath()
        let source = URL(fileURLWithPath: value.source).standardizedFileURL.resolvingSymlinksInPath()
        guard value.schema == 1, value.status == "prepared", value.purpose == "Structura R512 route temporary world", UUID(uuidString: value.nonce) != nil,
            root.lastPathComponent.hasPrefix("structura-r512-"),
            root.deletingLastPathComponent().path == FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path,
            world.path == root.appendingPathComponent("world").path, !contains(source, root), !contains(root, source)
        else {
            throw WorldError.invalid("The route needs its own independently prepared temporary world")
        }
        var owner = try JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("r512-owner.json"))) as? [String: String]
        for key in ["source", "world"] {
            if let path = owner?[key], path.hasPrefix("/") {
                owner?[key] = URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().path
            }
        }
        guard owner == ["purpose": value.purpose, "nonce": value.nonce, "source": source.path, "world": world.path] else {
            throw WorldError.invalid("The route copy owner does not match its manifest")
        }
        return value
    }
}

@MainActor private final class FullRouteProgress {
    var finished = false
}

private struct FullRouteSmokeWorld: Sendable {
    let root: URL
    let world: URL
    let output: URL

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("structura-r512-smoke-" + UUID().uuidString)
        world = root.appendingPathComponent("world")
        output = root.appendingPathComponent("report")
        try FileManager.default.createDirectory(at: world.appendingPathComponent("region"), withIntermediateDirectories: true)
        var columns: [ColumnAddress: Data] = [:]
        for z in -4...8 {
            for x in -4...8 {
                let section: NBT = .compound([
                    "Y": .byte(0),
                    "block_states": .compound(["palette": .list(type: 10, [.compound(["Name": .string("minecraft:stone")])])]),
                    "biomes": .compound(["palette": .list(type: 8, [.string("minecraft:plains")])]),
                ])
                columns[ColumnAddress(x: x, z: z)] = try NBTWriter.encode(
                    .compound([
                        "DataVersion": .int(3955), "xPos": .int(Int32(x)), "zPos": .int(Int32(z)), "Status": .string("minecraft:full"),
                        "sections": .list(type: 10, [section]), "block_entities": .list(type: 10, []),
                    ]))
            }
        }
        try AnvilWriter.write(columns, to: world.appendingPathComponent("region"))
        let level: NBT = .compound([
            "Data": .compound([
                "DataVersion": .int(3955), "DayTime": .long(6000),
                "SpawnX": .int(8), "SpawnY": .int(32), "SpawnZ": .int(8),
            ])
        ])
        try Deflater.encode(NBTWriter.encode(level), gzip: true).write(to: world.appendingPathComponent("level.dat"))
    }

    func remove() { try? FileManager.default.removeItem(at: root) }
}
