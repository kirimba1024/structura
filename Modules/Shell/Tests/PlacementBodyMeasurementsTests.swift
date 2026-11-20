import Assets
import Diagnostics
import Document
import Editing
import Foundation
import Meshing
import Metal
import Rendering
import Synchronization
import Voxel
import WorldModel
import XCTest

@MainActor final class PlacementBodyMeasurementsTests: XCTestCase {
    func testTwoHundredPosesWhileDestinationReadIsHeld() async throws {
        try ScenarioBenchmark.requireReleaseProfile()
        let began = expectation(description: "Destination read held")
        let gate = PlacementBodyReadGate(began)
        defer { Task { await gate.release() } }
        let fixture = try PlacementBodyFixture(gate: gate)
        let editing = fixture.editing
        let cpu = ScenarioBenchmark.cpuTime()
        let coldAt = ProcessInfo.processInfo.systemUptime
        editing.retainClipboard(fixture.value)
        editing.paste(followCursor: true)
        await editing.previewWork.wait()
        let coldMilliseconds = (ProcessInfo.processInfo.systemUptime - coldAt) * 1000
        XCTAssertNotNil(fixture.renderer.resolvePreview(editing.presentedPreview?.render), editing.previewDetail)
        let before = ProcessMemory.read()
        let warm = fixture.probe.snapshot
        editing.movePreview(to: .init(x: 80, y: 16, z: 0))
        await fulfillment(of: [began], timeout: 5)
        var timings: [Double] = []
        var buffers = Set<ObjectIdentifier>()
        var current = 0
        let movingAt = ProcessInfo.processInfo.systemUptime
        for index in 0..<200 {
            let target = BlockPosition(x: 81 + index, y: 16, z: index % 4)
            let started = ProcessInfo.processInfo.systemUptime
            XCTAssertTrue(editing.movePreview(to: target))
            timings.append((ProcessInfo.processInfo.systemUptime - started) * 1000)
            if editing.presentedPreview?.proposal.placement?.origin == target { current += 1 }
            if let buffer = fixture.renderer.resolvePreview(editing.presentedPreview?.render)?.geometry?.buffer { buffers.insert(ObjectIdentifier(buffer)) }
        }
        let movingMilliseconds = (ProcessInfo.processInfo.systemUptime - movingAt) * 1000
        let blocked = fixture.probe.snapshot
        let queued = ProcessMemory.read()
        let releasedAt = ProcessInfo.processInfo.systemUptime
        await gate.release()
        await editing.previewWork.wait()
        let readyMilliseconds = (ProcessInfo.processInfo.systemUptime - releasedAt) * 1000
        let ready = fixture.probe.snapshot
        let after = ProcessMemory.read()
        XCTAssertEqual(editing.presentedPreview?.proposal.placement?.origin, .init(x: 280, y: 16, z: 3))
        XCTAssertNil(editing.previewFailure, editing.previewDetail)
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        let sorted = timings.sorted()
        func percentile(_ fraction: Double) -> Double { sorted[Int(Double(sorted.count - 1) * fraction)] }
        let report: [String: Any] = [
            "scenario": "placement-body-200-held-destination", "status": "complete", "process_id": ProcessInfo.processInfo.processIdentifier,
            "scope": "Headless pose publication and Metal buffer preparation; no drawn frame or hardware input-to-present measurement",
            "source_sha256": ProcessInfo.processInfo.environment["STRUCTURA_PERFORMANCE_SOURCE_SHA256"] as Any? ?? NSNull(),
            "configuration": "Release", "clipboard_size": [43, 22, 28], "clipboard_cells": fixture.value.indices.count, "pose_samples": 200,
            "current_pose_samples": current, "distinct_visible_geometry_buffers": buffers.count,
            "cold_exact_milliseconds": coldMilliseconds, "moving_milliseconds": movingMilliseconds, "released_to_exact_milliseconds": readyMilliseconds,
            "pose_handler_milliseconds": ["p50": percentile(0.5), "p95": percentile(0.95), "p99": percentile(0.99), "maximum": sorted.last!],
            "cpu_milliseconds": ScenarioBenchmark.cpuTime() - cpu, "warm_allocations": warm.fields, "blocked_allocations": blocked.fields,
            "ready_allocations": ready.fields,
            "memory_before": before?.fields as Any? ?? NSNull(), "memory_blocked": queued?.fields as Any? ?? NSNull(),
            "memory_ready": after?.fields as Any? ?? NSNull(),
            "memory_scope": "Three process boundary snapshots; not a phase peak or repeated-cycle retention measurement.",
            "thermal_state": ProcessInfo.processInfo.thermalState.rawValue,
        ]
        let directory = URL(fileURLWithPath: ProcessInfo.processInfo.environment["STRUCTURA_PERFORMANCE_OUTPUT"] ?? "/tmp/structura-placement-body")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
            .write(to: directory.appendingPathComponent("placement-body-200.json"), options: .atomic)
        editing.cancel()
        await editing.finish()
        await fixture.renderer.finish()
    }
}

@MainActor final class PlacementBodyFixture {
    let value: BlockClipboard
    let editing: EditingSession
    let renderer: MetalRenderer
    let probe = PlacementBodyProbe()

    init(
        gate: PlacementBodyReadGate? = nil, size: SIMD3<Int> = SIMD3(43, 22, 28), uploadGate: PlacementBodyReadGate? = nil,
        heldUpload: Int = 1, changed: XCTestExpectation? = nil, light: [Int: SavedLightSection]? = nil
    ) throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let probe = probe
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: [UInt8](repeating: 255, count: 1024))], layers: ["stone": 0])
        value = BlockClipboard(
            dataVersion: 3955, size: size, palette: [.air, BlockState(name: "minecraft:stone", properties: [:])],
            indices: (0..<size.x * size.y * size.z).map { $0 % 11 == 0 ? 0 : 1 }, objects: [])
        let renderer = try MetalRenderer(
            device: device, materials: materials, openedAt: 0,
            geometryAllocator: { bytes in
                probe.allocate(bytes.count)
                return device.makeBuffer(bytes: bytes.baseAddress!, length: bytes.count, options: .storageModeShared)
            })
        self.renderer = renderer
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/placement-body/" + UUID().uuidString)) { address in
            if address.x >= 4, let gate { await gate.wait() }
            return DocumentSource(
                column: ChunkColumn(address: address, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, light: light), digest: Data([1]))
        }
        editing = EditingSession(
            document: document,
            showPreview: { geometry in
                if geometry != nil, probe.prepare() == heldUpload, let uploadGate { await uploadGate.wait() }
                return try await renderer.prepareEditorPreview(geometry)
            },
            acceptPreview: { render, change, _ in
                if let ready = renderer.resolvePreview(render) { probe.accept(ready, change: change) }
            }
        ) { change in
            let first = probe.snapshot.change == nil
            probe.change(change)
            if first { changed?.fulfill() }
        }
        editing.exportMaterials = materials
    }
}

final class PlacementBodyProbe: Sendable {
    struct Snapshot: Sendable {
        var count = 0
        var bytes = 0
        var preparations = 0
        var accepted: [UUID] = []
        var acceptedRender: RenderPreview?
        var change: DocumentChange?
        var fields: [String: Int] { ["count": count, "bytes": bytes, "preparations": preparations] }
    }
    private let state = Mutex(Snapshot())
    var snapshot: Snapshot { state.withLock { $0 } }
    func allocate(_ bytes: Int) {
        state.withLock {
            $0.count += 1
            $0.bytes += bytes
        }
    }
    func prepare() -> Int {
        state.withLock {
            $0.preparations += 1
            return $0.preparations
        }
    }
    func accept(_ render: RenderPreview, change: DocumentChange) {
        state.withLock { value in
            if let command = change.commandID { value.accepted.append(command) }
            value.acceptedRender = render
        }
    }
    func change(_ change: DocumentChange) { state.withLock { $0.change = change } }
}

actor PlacementBodyReadGate {
    private let began: XCTestExpectation
    private var entered = false
    private var released = false
    private var waiting: [CheckedContinuation<Void, Never>] = []
    init(_ began: XCTestExpectation) { self.began = began }
    func wait() async {
        if !entered {
            entered = true
            began.fulfill()
        }
        guard !released else { return }
        await withCheckedContinuation { waiting.append($0) }
    }
    func release() {
        released = true
        let continuations = waiting
        waiting = []
        for continuation in continuations { continuation.resume() }
    }
}
