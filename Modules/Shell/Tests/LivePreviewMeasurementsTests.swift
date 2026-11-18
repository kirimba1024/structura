import AppKit
import Assets
import Concurrency
import Diagnostics
import Editing
import Formats
import Meshing
import Metal
import Rendering
import Streaming
import TestSupport
import WorldModel
import XCTest

@testable import Shell

@MainActor final class LivePreviewMeasurementsTests: XCTestCase {
    func testNativeStrokesAndLargePreviewReachTheirOwnPresentedFrames() async throws {
        guard ProcessInfo.processInfo.environment["STRUCTURA_LIVE_PREVIEW"] == "1" else {
            throw XCTSkip("Set STRUCTURA_LIVE_PREVIEW=1 with permission for a visible measurement window")
        }
        try ScenarioBenchmark.requireReleaseProfile()
        let output = URL(
            fileURLWithPath: ProcessInfo.processInfo.environment["STRUCTURA_LIVE_PREVIEW_OUTPUT"] ?? "/private/tmp/structura-live-preview-2026-11-18")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        defer { try? Data("finished\n".utf8).write(to: output.appendingPathComponent("finished"), options: .atomic) }
        let started = Date().timeIntervalSince1970
        let thermal = ProcessInfo.processInfo.thermalState.rawValue
        let (outcome, memory) = await ProcessMemory.observing(every: .milliseconds(10)) { @MainActor in
            let data = try await LivePreviewScenario.exercise(output: output)
            try await Task.sleep(for: .seconds(1))
            return data
        }
        var report: [String: Any]
        switch outcome {
        case .success(let data):
            report = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            report["status"] = "complete"
        case .failure(let error):
            report = ["status": "failed", "reason": error.localizedDescription]
        }
        report["memory"] = memory.fields
        report["started_unix_seconds"] = started
        report["ended_unix_seconds"] = Date().timeIntervalSince1970
        report["thermal_state_before"] = thermal
        report["thermal_state_after"] = ProcessInfo.processInfo.thermalState.rawValue
        report["pid"] = ProcessInfo.processInfo.processIdentifier
        report["configuration"] = "Release"
        report["scope"] = "Visible production MetalViewport and AppKit-dispatched NSEvents to matching drawable presentedTime; no physical mouse-device latency"
        report["energy_scope"] = "Process CPU energy only; externally collected system CPU/GPU power must be joined to phase timestamps separately"
        report["whole_system_energy_joules"] = NSNull()
        report["metal_diagnostics"] = MetalRuntimeDiagnostics.active
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
            .write(to: output.appendingPathComponent("live-preview.json"), options: .atomic)
        XCTAssertFalse(memory.samplingCancelled)
        XCTAssertEqual(memory.unavailableSamples, 0)
        _ = try outcome.get()
    }
}

private struct LivePreviewSample: Codable {
    let scenario: String
    let inputKind: String
    let width: Int
    let inputAt: Double
    let handlerReturnedAt: Double
    let readyObservedAt: Double
    let revision: UInt64
    let generation: UInt64?
    let feedback: RuntimeFrame
    let settled: RuntimeFrame?
    let processCPUMilliseconds: Double
    let processCPUEnergyJoules: Double?
    let memory: [String: UInt64]?

    var feedbackMilliseconds: Double { (feedback.timing!.presentedAt! - inputAt) * 1000 }
    var settledMilliseconds: Double? { settled?.timing?.presentedAt.map { ($0 - inputAt) * 1000 } }
}

@MainActor private final class LivePreviewScenario {
    let fixture: EditorFeedbackFixture
    let window: NSWindow
    let viewport: MetalViewport
    private var samples: [LivePreviewSample] = []
    private var phases: [[String: Any]] = []
    private var probeMilliseconds = 0.0

    private init(fixture: EditorFeedbackFixture) {
        self.fixture = fixture
        let frame = CGRect(x: 0, y: 0, width: 800, height: 600)
        window = NSWindow(contentRect: frame, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Structura — R7/S4 measurement"
        window.isReleasedWhenClosed = false
        viewport = MetalViewport(session: fixture.session)
        viewport.frame = frame
        window.contentView = viewport
        if let screen = NSScreen.main {
            let area = screen.visibleFrame
            window.setFrameOrigin(CGPoint(x: area.midX - window.frame.width / 2, y: area.midY - window.frame.height / 2))
        }
    }

    static func exercise(output: URL) async throws -> Data {
        let application = NSApplication.shared
        let activation = application.activationPolicy()
        _ = application.setActivationPolicy(.regular)
        if !application.isRunning { application.finishLaunching() }
        if application.isHidden { application.unhide(nil) }
        defer { _ = application.setActivationPolicy(activation) }
        let fixture = try EditorFeedbackFixture(mode: .profile, size: SIMD3(128, 32, 128), floorHeight: 16)
        defer { fixture.remove() }
        let original = try Data(contentsOf: fixture.file)
        let session = fixture.session
        let materials = try await Task.detached { try TestResources.java1211Materials() }.value
        session.open(fixture.file, preparedMaterials: materials)
        await session.waitForOpening()
        guard session.editing != nil, session.renderer != nil else { throw WorldError.invalid("Live fixture did not open: " + session.details) }
        let previousApplication = NSWorkspace.shared.frontmostApplication
        let scenario = LivePreviewScenario(fixture: fixture)
        defer {
            scenario.window.orderOut(nil)
            scenario.window.contentView = nil
            scenario.window.close()
            previousApplication?.activate()
        }
        do {
            try await scenario.prepare()
            let ready = try await scenario.waitFrame(since: 0) { $0.context.presentation == "Foreground" }
            let coordinator = try XCTUnwrap(session.coordinator)
            let terrain = await coordinator.statistics()
            guard terrain.loaded > 0, terrain.active == 0, terrain.errors.isEmpty else { throw WorldError.invalid("Live terrain did not become ready") }
            try JSONSerialization.data(withJSONObject: ["pid": ProcessInfo.processInfo.processIdentifier, "unix_seconds": Date().timeIntervalSince1970])
                .write(to: output.appendingPathComponent("ready.json"), options: .atomic)
            if let file = ProcessInfo.processInfo.environment["STRUCTURA_LIVE_PREVIEW_POWER_FILE"] {
                let deadline = ProcessInfo.processInfo.systemUptime + 12
                while ((try? FileManager.default.attributesOfItem(atPath: file)[.size] as? NSNumber)?.intValue ?? 0) == 0 {
                    guard ProcessInfo.processInfo.systemUptime < deadline else {
                        throw WorldError.invalid("The authorized CPU/GPU power sampler did not start")
                    }
                    try await Task.sleep(for: .milliseconds(50))
                }
            }
            let before = Date().timeIntervalSince1970
            try await Task.sleep(for: .seconds(2))
            scenario.phase("idle_before", began: before)
            let active = Date().timeIntervalSince1970
            for immediate in [false, true] {
                for width in [1, 17] {
                    for index in 0..<8 { try await scenario.stroke(immediate: immediate, width: width, accepting: index % 2 == 0) }
                }
            }
            try await scenario.largePlacements()
            scenario.phase("editing", began: active)
            session.choosePointerTool(.select)
            try await Task.sleep(for: .milliseconds(400))
            let idle = Date().timeIntervalSince1970
            try await Task.sleep(for: .seconds(2))
            scenario.phase("idle_after", began: idle)
            let unchanged = try Data(contentsOf: fixture.file) == original
            XCTAssertTrue(unchanged)
            let status = await session.editing?.document.status()
            XCTAssertEqual(status?.isDirty, false)
            let report = try scenario.report(initial: ready, loaded: terrain.loaded, sourceUnchanged: unchanged, dirty: status?.isDirty)
            try JSONSerialization.data(withJSONObject: scenario.phases, options: [.prettyPrinted, .sortedKeys])
                .write(to: output.appendingPathComponent("phases.json"), options: .atomic)
            await session.shutdown()
            return report
        } catch {
            if let partial = try? scenario.report(initial: nil, loaded: 0),
                var report = try? JSONSerialization.jsonObject(with: partial) as? [String: Any]
            {
                report["reason"] = error.localizedDescription
                report["session_details"] = session.details
                report["preview_detail"] = session.editing?.previewDetail as Any? ?? NSNull()
                if let renderer = session.renderer {
                    let frames = await renderer.recordedFrames(since: 0)
                    report["last_frames"] = try? JSONSerialization.jsonObject(with: JSONEncoder().encode(Array(frames.suffix(8))))
                }
                try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
                    .write(to: output.appendingPathComponent("live-preview-partial.json"), options: .atomic)
            }
            await session.shutdown()
            throw error
        }
    }

    private func prepare() async throws {
        let session = fixture.session
        session.startSelecting()
        session.viewOptions.animatedTextures = false
        session.viewOptions.clouds = false
        session.viewOptions.weatherMode = .clear
        session.viewOptions.effectPreviews = false
        session.modelPlayback.select(.still)
        session.camera.position = SIMD3(63.5, 64, 63.5)
        session.camera.yaw = 0
        session.camera.pitch = 90
        session.choosePointerTool(.erase)
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        NSApp.activate()
        window.makeFirstResponder(viewport)
        viewport.updateInput(modifiers: [])
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        while !window.isKeyWindow || !window.occlusionState.contains(.visible) || !NSApp.isActive {
            guard ProcessInfo.processInfo.systemUptime < deadline else {
                throw WorldError.invalid(
                    "Live window unavailable: key=\(window.isKeyWindow), visible=\(window.isVisible), occluded=\(!window.occlusionState.contains(.visible)), active=\(NSApp.isActive), hidden=\(NSApp.isHidden), policy=\(NSApp.activationPolicy().rawValue)"
                )
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        guard let coordinator = session.coordinator else { throw WorldError.invalid("Missing live terrain coordinator") }
        _ = try await waitForTerrain(coordinator)
    }

    private func stroke(immediate: Bool, width: Int, accepting: Bool) async throws {
        let editing = try XCTUnwrap(fixture.session.editing)
        editing.setApplyImmediately(immediate)
        editing.brushModel.brushWidth = width
        fixture.session.choosePointerTool(.erase)
        window.makeFirstResponder(viewport)
        viewport.updateInput(modifiers: [])
        let revision = editing.documentRevision
        let cpu = ScenarioBenchmark.cpuTime()
        let energy = previewAuditCPUEnergy()
        let input = ProcessInfo.processInfo.systemUptime
        try mouse(.leftMouseDown, at: input)
        try mouse(.leftMouseUp, at: input)
        let returned = ProcessInfo.processInfo.systemUptime
        await editing.waitForStroke()
        await editing.waitForAction()
        await editing.previewWork.wait()
        let prepared = ProcessInfo.processInfo.systemUptime
        let generation = editing.presentedPreview?.generation
        let feedback: RuntimeFrame
        var settled: RuntimeFrame?
        if immediate {
            guard editing.documentRevision > revision else { throw WorldError.invalid("The native Immediate stroke did not accept an edit") }
            let accepted = editing.documentRevision
            feedback = try await waitFrame(since: input) { Self.represents($0, revision: accepted) }
            settled = try await waitFrame(since: input) { Self.settled($0, revision: accepted) }
        } else {
            guard let generation, editing.presentedPreview?.edit?.hasChanges == true else {
                throw WorldError.invalid("The native stroke did not prepare its own Preview")
            }
            feedback = try await waitFrame(since: input) { $0.previewGeneration == generation && $0.previewHasPreparedEdit == true }
        }
        samples.append(
            LivePreviewSample(
                scenario: immediate ? "Immediate Erase" : "Preview Erase", inputKind: "AppKit mouseDown/mouseUp", width: width,
                inputAt: input, handlerReturnedAt: returned, readyObservedAt: prepared, revision: editing.documentRevision, generation: generation,
                feedback: feedback, settled: settled, processCPUMilliseconds: ScenarioBenchmark.cpuTime() - cpu,
                processCPUEnergyJoules: previewAuditEnergyDifference(energy), memory: ProcessMemory.read()?.fields))
        if !immediate {
            if accepting {
                let began = ProcessInfo.processInfo.systemUptime
                try key("\r", code: ViewportKey.enter, at: began)
                await editing.waitForAction()
                guard editing.documentRevision > revision else { throw WorldError.invalid("Return did not accept the native Preview") }
                let accepted = editing.documentRevision
                _ = try await waitFrame(since: began) { Self.settled($0, revision: accepted) }
            } else {
                editing.cancel()
                await editing.previewWork.wait()
                return
            }
        }
        editing.undo()
        await editing.waitForAction()
        let restored = editing.documentRevision
        _ = try await waitFrame(since: input) { Self.settled($0, revision: restored) }
        let column = try await editing.document.column(.init(x: 3, z: 3))
        XCTAssertEqual(column?.sections[0]?.state(15, 15, 15).name, "minecraft:stone")
    }

    private func largePlacements() async throws {
        let editing = try XCTUnwrap(fixture.session.editing)
        editing.setApplyImmediately(false)
        fixture.session.choosePointerTool(.select)
        let body = try await Task.detached {
            let size = SIMD3(32, 16, 32)
            let palette = try ["stone", "glass", "ice", "birch_leaves[persistent=true]"].map { try BlockCatalog.resolve("minecraft:" + $0) }
            let indices = (0..<size.x * size.y * size.z).map { UInt32(($0 / size.x % size.z) / 8) }
            return BlockClipboard(dataVersion: 3955, size: size, palette: palette, indices: indices, objects: [])
        }.value
        editing.retainClipboard(body)
        editing.choose(.init(x: 48, y: 16, z: 48), extending: false)
        await editing.waitForSelection()
        for index in 0..<6 {
            let cpu = ScenarioBenchmark.cpuTime()
            let energy = previewAuditCPUEnergy()
            let input = ProcessInfo.processInfo.systemUptime
            editing.paste(followCursor: false)
            XCTAssertTrue(editing.movePreview(to: .init(x: 47 + index, y: 16, z: 48)))
            let returned = ProcessInfo.processInfo.systemUptime
            await editing.previewWork.wait()
            let prepared = ProcessInfo.processInfo.systemUptime
            let generation = try XCTUnwrap(editing.presentedPreview?.generation)
            XCTAssertTrue(editing.presentedPreview?.edit?.hasChanges == true)
            let feedback = try await waitFrame(since: input) { $0.previewGeneration == generation && $0.previewHasPreparedEdit == true }
            samples.append(
                LivePreviewSample(
                    scenario: "Mixed Paste", inputKind: "Paste and move command", width: 32, inputAt: input, handlerReturnedAt: returned,
                    readyObservedAt: prepared, revision: editing.documentRevision, generation: generation, feedback: feedback, settled: nil,
                    processCPUMilliseconds: ScenarioBenchmark.cpuTime() - cpu, processCPUEnergyJoules: previewAuditEnergyDifference(energy),
                    memory: ProcessMemory.read()?.fields))
            if index % 2 == 0 {
                editing.apply()
                await editing.waitForAction()
                let revision = editing.documentRevision
                editing.cancel()
                await editing.previewWork.wait()
                _ = try await waitFrame(since: input) { Self.settled($0, revision: revision) }
                editing.undo()
                await editing.waitForAction()
                let restored = editing.documentRevision
                _ = try await waitFrame(since: input) { Self.settled($0, revision: restored) }
            } else {
                editing.cancel()
                await editing.previewWork.wait()
            }
        }
    }

    private static func settled(_ frame: RuntimeFrame, revision: UInt64) -> Bool {
        frame.requestedDocumentRevision == revision && (frame.installedDocumentRevision ?? 0) >= revision
            && frame.pendingTerrainColumns == 0 && frame.acceptedPreviewRevision == nil && frame.previewGeneration == nil
            && frame.previewHasPreparedEdit == nil
    }

    private static func represents(_ frame: RuntimeFrame, revision: UInt64) -> Bool {
        frame.acceptedPreviewRevision == revision || settled(frame, revision: revision)
    }

    private func waitFrame(since time: Double, matching: (RuntimeFrame) -> Bool) async throws -> RuntimeFrame {
        let renderer = try XCTUnwrap(fixture.session.renderer)
        let deadline = ProcessInfo.processInfo.systemUptime + 8
        while ProcessInfo.processInfo.systemUptime < deadline {
            let began = ProcessInfo.processInfo.systemUptime
            let frames = await renderer.recordedFrames(since: time)
            probeMilliseconds += (ProcessInfo.processInfo.systemUptime - began) * 1000
            if let frame = frames.filter({ ($0.timing?.presentedAt ?? 0) >= time && $0.timing?.gpuFinishedAt != nil && matching($0) })
                .min(by: { $0.timing!.presentedAt! < $1.timing!.presentedAt! })
            {
                guard frame.context.presentation == "Foreground", frame.context.primary != false, frame.context.width > 0
                else { throw WorldError.invalid("The matched live frame has incomplete presentation evidence") }
                return frame
            }
            try await Task.sleep(for: .milliseconds(5))
        }
        throw WorldError.invalid("No matching live frame was presented within eight seconds")
    }

    private func mouse(_ type: NSEvent.EventType, at time: Double) throws {
        let point = viewport.convert(CGPoint(x: viewport.bounds.midX, y: viewport.bounds.midY), to: nil)
        let event = try XCTUnwrap(
            NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: time, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0))
        NSApp.sendEvent(event)
    }

    private func key(_ characters: String, code: UInt16, at time: Double) throws {
        let event = try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: time, windowNumber: window.windowNumber, context: nil,
                characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
        NSApp.sendEvent(event)
    }

    private func phase(_ name: String, began: Double) {
        phases.append(["name": name, "began_unix_seconds": began, "ended_unix_seconds": Date().timeIntervalSince1970])
    }

    private func report(initial: RuntimeFrame?, loaded: Int, sourceUnchanged: Bool? = nil, dirty: Bool? = nil) throws -> Data {
        let rows = try JSONSerialization.jsonObject(with: JSONEncoder().encode(samples))
        let names = Set(samples.map { $0.scenario + " / " + String($0.width) }).sorted()
        let summaries = names.map { name -> [String: Any] in
            let selected = samples.filter { $0.scenario + " / " + String($0.width) == name }
            return [
                "scenario": name, "samples": selected.count, "input_to_present_ms": previewAuditDistribution(selected.map(\.feedbackMilliseconds)),
                "input_to_settled_terrain_ms": previewAuditDistribution(selected.compactMap(\.settledMilliseconds)),
            ]
        }
        return try JSONSerialization.data(
            withJSONObject: [
                "samples": rows, "summaries": summaries, "phases": phases, "loaded_columns": loaded,
                "viewport_pixels": initial.map { [$0.context.width, $0.context.height] } as Any? ?? NSNull(), "window_points": [800, 600],
                "maximum_screen_fps": window.screen?.maximumFramesPerSecond as Any? ?? NSNull(),
                "probe_interval_ms": 5, "probe_wall_ms": probeMilliseconds, "runtime_frame_capacity": RuntimeMetrics.capacity,
                "source_unchanged": sourceUnchanged as Any? ?? NSNull(), "final_document_dirty": dirty as Any? ?? NSNull(),
                "limits": [
                    "One process; descriptive Release measurements", "No physical mouse-device latency or pressure injected into the operating system",
                    "Paste Apply clears the next-placement preview before checking terrain and Undo",
                    "CPU-ready observation includes preparation and GPU upload; per-frame stages retain CPU encode and GPU timestamps",
                ],
            ], options: [.prettyPrinted, .sortedKeys])
    }
}
