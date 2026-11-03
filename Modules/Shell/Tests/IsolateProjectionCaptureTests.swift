import Analysis
import AppKit
import Assets
import CoreText
import Diagnostics
import Document
import Editing
import Formats
import Maps
import Meshing
import PixelUI
import SwiftUI
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class IsolateProjectionCaptureTests: XCTestCase {
    private var captures: URL {
        get throws {
            try TestResources.repositoryURL("build/investigations/2026-10-28-isolate-projections/captures-\(ProcessInfo.processInfo.processIdentifier)")
        }
    }

    func testPanelStatesLayersAndTrueProportionsAtBothSizesAndScales() async throws {
        let materials = try await Task.detached { try TestResources.materials() }.value
        let folder = try captures
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let font = PixelUI.bundle.url(forResource: "Monocraft", withExtension: "ttf") { CTFontManagerRegisterFontsForURL(font as CFURL, .process, nil) }
        for height in [CGFloat(480), 900] {
            let layered = try makeProjection(value: shape(SIMD3(5, 5, 5)), materials: materials)
            let host = panel(layered, height: height)
            for raw in 0..<16 {
                layered.layers = ProjectionLayers(rawValue: raw)
                layered.shown = true
                await layered.waitUntilIdle()
                XCTAssertNil(layered.failure, layered.status)
                try await settle(host, canvases: 6)
                try save(host, name: "layers-\(raw)-\(Int(height))", folder: folder)
                XCTAssertEqual(descendants(host).compactMap { $0 as? IsolateProjectionCanvas }.count, 6)
            }
            for (name, value) in [
                ("tall", shape(SIMD3(3, 24, 3))), ("flat", shape(SIMD3(24, 1, 12))),
                ("empty", BlockClipboard(dataVersion: 3955, size: SIMD3(3, 2, 4), palette: [.air], indices: Array(repeating: 0, count: 24), objects: [])),
                ("entity-long-name", entity()), ("unavailable-model", entity(id: "test:unmodelled")),
            ] {
                let projections = try makeProjection(value: value, materials: materials)
                await projections.waitUntilIdle()
                let preview = panel(projections, height: height)
                try await settle(preview, canvases: 6)
                XCTAssertNil(projections.failure, projections.status)
                try save(preview, name: "\(name)-\(Int(height))", folder: folder)
                if name == "empty" || name == "entity-long-name" {
                    let help = descendants(preview).compactMap { ($0 as? HoverHintTarget)?.accessibilityHelp() }
                    XCTAssertTrue(help.contains { $0.contains("has no blocks") })
                }
            }
            let refused = try makeProjection(value: shape(SIMD3(2, 2, 2)), materials: materials)
            refused.update(.init(selection: .init(.zero, .init(x: SelectionProjections.cellLimit, y: 0, z: 0))))
            await refused.waitUntilIdle()
            XCTAssertNotNil(refused.failure)
            let failedHost = panel(refused, height: height)
            try await settle(failedHost, canvases: 0)
            try save(failedHost, name: "limit-\(Int(height))", folder: folder)
        }
        let gate = ProjectionCaptureGate()
        let loading = try makeProjection(value: shape(SIMD3(5, 5, 5)), materials: materials, gate: gate)
        await gate.waitForRead()
        XCTAssertTrue(loading.running)
        let loadingHost = panel(loading, height: 480)
        try await settle(loadingHost, canvases: 0)
        try save(loadingHost, name: "loading-480", folder: folder)
        let loadingBounds = try XCTUnwrap(loading.requestedBounds)
        let cancelStarted = ProcessInfo.processInfo.systemUptime
        loading.cancel()
        let activeReadCancelMilliseconds = (ProcessInfo.processInfo.systemUptime - cancelStarted) * 1000
        loading.update(nil)
        await gate.open()
        loading.update(.init(selection: loadingBounds))
        await loading.waitUntilIdle()
        XCTAssertEqual(loading.images.count, 6)
        let measured = try makeProjection(value: shape(SIMD3(64, 24, 64)), materials: materials)
        await measured.waitUntilIdle()
        let (result, memory) = await ProcessMemory.observing(every: .milliseconds(10)) {
            let commandMilliseconds = await MainActor.run {
                let started = ProcessInfo.processInfo.systemUptime
                measured.layers = [.envelope, .cavern, .aura, .ground]
                return (ProcessInfo.processInfo.systemUptime - started) * 1000
            }
            await measured.waitUntilIdle()
            return await MainActor.run { (measured.images.count, commandMilliseconds) }
        }
        let ready = try result.get()
        XCTAssertEqual(ready.0, 6)
        XCTAssertNil(measured.failure, measured.status)
        var report = memory.fields
        report["command_return_ms"] = ready.1
        report["cached_sheet_bytes"] = measured.cachedSheetBytes
        report["cells"] = 64 * 24 * 64
        report["pid"] = ProcessInfo.processInfo.processIdentifier
        report["cancel_return_ms"] = activeReadCancelMilliseconds
        report["cancel_stage"] = "Active snapshot read held by a controlled gate"
        measured.cancel()
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: folder.appendingPathComponent("resources.json"))
    }

    func testWholeWorkspaceAndNativeImageControlsKeepTheDocumentUnchanged() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let source = try XCTUnwrap(fixture.session.editing)
        source.select(.init(.zero, .init(x: 15, y: 3, z: 7)))
        fixture.session.isolateSelection()
        await fixture.session.workshop.waitUntilReady()
        let child = try XCTUnwrap(fixture.session.workshop.activeEditor)
        let editing = try XCTUnwrap(child.editing)
        let projections = try XCTUnwrap(editing.roomProjectionSession())
        projections.shown = true
        await projections.waitUntilIdle()
        let revision = await editing.document.revision
        let history = await editing.document.history()
        let folder = try captures
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for size in [CGSize(width: 1040, height: 480), CGSize(width: 1440, height: 900)] {
            let host = NSHostingView(rootView: WorkspaceView(session: child).frame(width: size.width, height: size.height))
            host.frame = CGRect(origin: .zero, size: size)
            try await settle(host, canvases: 6)
            try save(host, name: "workspace-\(Int(size.width))", folder: folder)
            XCTAssertFalse(descendants(host).contains { $0 is MapScrollInput.Control || $0 is MapMetalView })
            let canvas = try XCTUnwrap(descendants(host).compactMap { $0 as? IsolateProjectionCanvas }.first)
            canvas.viewport.magnify(
                by: 4, image: SIMD2(canvas.image?.width ?? 1, canvas.image?.height ?? 1),
                in: SIMD2(Double(canvas.bounds.width), Double(canvas.bounds.height)))
            let reset = try XCTUnwrap(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: 1,
                    windowNumber: 0, context: nil, characters: "0", charactersIgnoringModifiers: "0", isARepeat: false, keyCode: 29))
            canvas.keyDown(with: reset)
            XCTAssertEqual(canvas.viewport, ProjectionViewport())
            try await settle(host, canvases: 6)
            XCTAssertFalse(descendants(host).compactMap { ($0 as? HoverHintTarget)?.accessibilityHelp() }.contains { $0.hasPrefix("Expand ") })
        }
        let afterRevision = await editing.document.revision
        let afterHistory = await editing.document.history()
        XCTAssertEqual(afterRevision, revision)
        XCTAssertEqual(afterHistory, history)
        await fixture.session.shutdown()
    }

    private func makeProjection(value: BlockClipboard, materials: MaterialLibrary, gate: ProjectionCaptureGate? = nil) throws -> ProjectionSession {
        let columns = try ClipboardColumns.build(value)
        let bounds = value.selection(at: .zero)
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/room-projection-capture"), bounds: bounds) { address in
            guard let column = columns[address] else { return nil }
            await gate?.read()
            return DocumentSource(column: column, digest: Data([1]))
        }
        let result = ProjectionSession(document: document, settings: PreviewSettings(shown: true, layers: [], coloring: .blocks), scope: .structure)
        result.mode = .sides
        result.preservesEntityPose = true
        result.materials = materials
        result.update(.init(selection: bounds))
        return result
    }

    private func panel(_ projections: ProjectionSession, height: CGFloat) -> NSHostingView<AnyView> {
        let root = IsolateProjectionPanel(projections: projections, height: height).font(Appearance.body).foregroundStyle(Appearance.ink)
            .buttonStyle(PixelButtonStyle()).toggleStyle(PixelToggleStyle()).hoverHints()
        let host = NSHostingView(rootView: AnyView(root))
        host.frame = CGRect(x: 0, y: 0, width: Appearance.panelWidth, height: height)
        host.appearance = NSAppearance(named: .aqua)
        return host
    }

    private func settle(_ host: NSView, canvases: Int) async throws {
        for _ in 0..<30 {
            host.layoutSubtreeIfNeeded()
            if descendants(host).compactMap({ $0 as? IsolateProjectionCanvas }).count == canvases { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(descendants(host).compactMap { $0 as? IsolateProjectionCanvas }.count, canvases)
        for canvas in descendants(host).compactMap({ $0 as? IsolateProjectionCanvas }) {
            XCTAssertGreaterThan(canvas.bounds.width, 0)
            XCTAssertGreaterThan(canvas.bounds.height, 0)
            XCTAssertTrue(host.bounds.insetBy(dx: -1, dy: -1).contains(canvas.convert(canvas.bounds, to: host)))
        }
    }

    private func save(_ host: NSView, name: String, folder: URL) throws {
        for scale in [1, 2] {
            let bitmap = try XCTUnwrap(
                NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: Int(host.bounds.width) * scale,
                    pixelsHigh: Int(host.bounds.height) * scale, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                    isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            bitmap.size = host.bounds.size
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            try data.write(to: folder.appendingPathComponent(name + "-\(scale)x.png"))
        }
    }

    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }

    private func shape(_ size: SIMD3<Int>) -> BlockClipboard {
        var cells = [UInt32](repeating: 0, count: size.x * size.y * size.z)
        for z in 0..<size.z { for x in 0..<size.x { cells[x + z * size.x] = 1 } }
        for y in 1..<size.y { cells[size.x / 2 + (size.z / 2) * size.x + y * size.x * size.z] = 2 }
        return BlockClipboard(
            dataVersion: 3955, size: size,
            palette: [
                .air, .init(name: "minecraft:grass_block", properties: [:]),
                .init(name: "minecraft:oak_log", properties: [:]),
            ], indices: cells, objects: [])
    }

    private func entity(id: String = "minecraft:pig") -> BlockClipboard {
        let name = String(repeating: "Long saved entity name ", count: 12)
        let value = NBT.compound([
            "id": .string(id), "UUID": .ints([1, 2, 3, 4]),
            "Pos": .list(type: 6, [.double(0.5), .double(0), .double(0.5)]),
            "Rotation": .list(type: 5, [.float(45), .float(0)]), "CustomName": .string("{\"text\":\"" + name + "\"}"),
        ])
        return BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.air], indices: [0], objects: [], entities: [value])
    }
}

private actor ProjectionCaptureGate {
    private var entered = false
    private var held = true
    private var readers: [CheckedContinuation<Void, Never>] = []
    private var observers: [CheckedContinuation<Void, Never>] = []

    func read() async {
        entered = true
        for observer in observers { observer.resume() }
        observers.removeAll()
        if held { await withCheckedContinuation { readers.append($0) } }
    }

    func waitForRead() async {
        if !entered { await withCheckedContinuation { observers.append($0) } }
    }

    func open() {
        held = false
        for reader in readers { reader.resume() }
        readers.removeAll()
    }
}
